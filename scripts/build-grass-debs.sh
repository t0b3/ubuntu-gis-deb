#!/usr/bin/env bash
# Build the GRASS packages from GitHub sources.
# Run as root, after installing the new libgdal-dev and libpdal-dev.
# Usage: build-grass-debs.sh [REF]
. "$(dirname "$(readlink -f "$0")")/common.sh"

SRC=$WORK/grass ROOT=$WORK/grass-root PKGS=$WORK/grass-pkgs
HOMEPAGE=https://grass.osgeo.org/ LICENSE=$SRC/COPYING

apt-get install -y --no-install-recommends \
  bison build-essential ccache dpkg-dev flex gettext git pkgconf proj-bin \
  python3-dateutil python3-dev python3-numpy python3-pil python3-ply python3-setuptools \
  libblas-dev libbz2-dev libcairo2-dev libfftw3-dev libfreetype-dev libgeos-dev libgl-dev \
  libglu1-mesa-dev libjpeg-dev liblapacke-dev libncurses-dev libnetcdf-dev libpng-dev \
  libpq-dev libproj-dev libreadline-dev libsqlite3-dev libsvm-dev libtiff-dev libx11-dev \
  libzstd-dev default-libmysqlclient-dev unixodbc-dev zlib1g-dev
use_distro_python

fetch_source https://github.com/OSGeo/grass.git "${1:-}" "$SRC"
mapfile -t V <"$SRC/include/VERSION"
VERSION=$(deb_version "$SRC" "${V[0]}.${V[1]}.${V[2]%dev}")
echo "Building GRASS $VERSION"

rm -rf "$ROOT" "$PKGS"
# The ccache compiler links come first in PATH, so that ccache does not end up in the installed Makefiles.
export PATH="/usr/lib/ccache:$PATH"
cd "$SRC"
CFLAGS="-O2 -g0" CXXFLAGS="-O2 -g0" ./configure \
  --prefix=/usr/lib --bindir=/usr/bin \
  --enable-largefile \
  --with-blas --with-lapack \
  --with-bzlib \
  --with-cxx \
  --with-fftw \
  --with-freetype --with-freetype-includes=/usr/include/freetype2 \
  --with-gdal=/usr/bin/gdal-config \
  --with-geos \
  --with-libsvm \
  --with-mysql --with-mysql-includes=/usr/include/mysql \
  --with-netcdf \
  --with-nls \
  --with-odbc \
  --with-openmp \
  --with-postgres --with-postgres-includes=/usr/include/postgresql \
  --with-proj-share=/usr/share/proj \
  --with-pthread \
  --with-readline \
  --with-sqlite \
  --with-tiff \
  --with-zstd \
  --without-docs-site \
  --with-pdal
make -j "$JOBS" || { cat dist.*/error.log error.log 2>/dev/null; exit 1; }
make install DESTDIR="$ROOT"

GISBASE=usr/lib/grass${V[0]}${V[1]}
test -x "$ROOT/$GISBASE/bin/r.in.gdal"
test -x "$ROOT/$GISBASE/bin/r.in.pdal"
# The generated ctypes modules quote their build command in the docstring.
sed -i -E "s#$SRC/dist\.[^/ ]*#/$GISBASE#g" "$ROOT/$GISBASE"/etc/python/grass/lib/*.py
if grep -rIl --exclude-dir=docs "$ROOT\|$SRC/dist" "$ROOT"; then
  echo "Files above still contain build paths" >&2
  exit 1
fi
sed -i '1s|.*|#!/usr/bin/python3|' "$ROOT/usr/bin/grass"
mkdir -p "$ROOT/usr/share"
mv "$ROOT/$GISBASE/share/"* "$ROOT/usr/share/"
rmdir "$ROOT/$GISBASE/share"
# Man pages also go where man finds them, with the suffix that Debian uses.
mkdir -p "$ROOT/usr/share/man/man1"
for f in "$ROOT/$GISBASE"/docs/man/man1/*.1; do
  gzip -9nc "$f" >"$ROOT/usr/share/man/man1/$(basename "$f")grass.gz"
done

# make install leaves out the pkg-config file, which QGIS's build uses.
GRASS_ABI=grass${V[0]}${V[1]}${V[2]%dev}
mkdir -p "$ROOT/usr/share/pkgconfig"
cat >"$ROOT/usr/share/pkgconfig/grass${V[0]}${V[1]}.pc" <<PC
prefix=/$GISBASE
libdir=\${prefix}/lib
includedir=\${prefix}/include

Name: GRASS
Description: GRASS geospatial processing engine
Version: ${V[0]}.${V[1]}.${V[2]%dev}
Libs: -L\${libdir} -lgrass_gmath -lgrass_gis -lgrass_datetime -lgrass_gproj -lgrass_raster -lgrass_vector -lgrass_dbmibase -lgrass_dbmiclient -lm -lz
Cflags: -I\${includedir}
PC
ln -s "grass${V[0]}${V[1]}.pc" "$ROOT/usr/share/pkgconfig/grass.pc"

strip_elf
take grass-doc "$GISBASE/docs" usr/share/man
take grass-dev "$GISBASE/include" usr/share/pkgconfig
take grass-gui "$GISBASE/gui"
take_rest grass-core
mkdir -p "$PKGS/grass"

clean_bytecode grass-core "/$GISBASE"
clean_bytecode grass-gui "/$GISBASE/gui"

finish grass-core any "grass-doc (= $VERSION), proj-data, $(python_depends), python3-dateutil, python3-numpy, python3-pil, python3-ply" \
  "GRASS geospatial processing engine" "Provides: $GRASS_ABI" "Recommends: gdal-bin, git, proj-bin"
finish grass-gui any "grass-core (= $VERSION), python3-wxgtk4.0, xterm | x-terminal-emulator" \
  "GRASS graphical user interface" "Recommends: ghostscript, python3-matplotlib"
finish grass-dev any "grass-core (= $VERSION), libgdal-dev, libpdal-dev, libpq-dev, libproj-dev" \
  "GRASS development files"
finish grass-doc all "" "GRASS manual"
finish grass all "grass-core (= $VERSION), grass-gui (= $VERSION)" "GRASS metapackage" "Recommends: grass-doc"
