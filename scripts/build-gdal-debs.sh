#!/usr/bin/env bash
# Build the GDAL packages from GitHub sources. Run as root, after add-ubuntugis.sh.
# Usage: build-gdal-debs.sh [REF]
. "$(dirname "$(readlink -f "$0")")/common.sh"

SRC=$WORK/gdal BUILD=$WORK/gdal-build ROOT=$WORK/gdal-root PKGS=$WORK/gdal-pkgs
HOMEPAGE=https://gdal.org/ LICENSE=$SRC/LICENSE.TXT

# Also the dependencies of libgdal-dev, as in the UbuntuGIS package.
DEV_LIBS=(
  default-libmysqlclient-dev libarchive-dev libarmadillo-dev libavif-dev libblosc-dev
  libcfitsio-dev libcurl4-openssl-dev libdeflate-dev libexpat1-dev libexprtk-dev libfreexl-dev
  libfyba-dev libgeos-dev libgeotiff-dev libgif-dev libhdf4-alt-dev libhdf5-dev libheif-dev
  libjpeg-dev libjson-c-dev libjxl-dev libkml-dev liblz4-dev liblzma-dev libmuparser-dev
  libnetcdf-dev libopenexr-dev libopenjp2-7-dev libpcre2-dev libpng-dev libpoppler-private-dev
  libpq-dev libproj-dev libqhull-dev librasterlite2-dev libspatialite-dev libsqlite3-dev libssl-dev
  libtiff-dev liburiparser-dev libwebp-dev libxerces-c-dev libxml2-dev libzstd-dev unixodbc-dev
  zlib1g-dev
)
apt-get install -y --no-install-recommends \
  build-essential ccache cmake dpkg-dev git ninja-build pkgconf swig \
  python3-dev python3-numpy python3-pip python3-setuptools python3-wheel "${DEV_LIBS[@]}"
LIB=usr/lib/$MULTIARCH
use_distro_python

fetch_source https://github.com/OSGeo/gdal.git "${1:-}" "$SRC"
VERSION=$(deb_version "$SRC" "$(tr -d '[:space:]' <"$SRC/VERSION")")
echo "Building GDAL $VERSION"

rm -rf "$BUILD" "$ROOT" "$PKGS"
cmake -S "$SRC" -B "$BUILD" -G Ninja \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_INSTALL_PREFIX=/usr \
  -DCMAKE_INSTALL_LIBDIR="lib/$MULTIARCH" \
  -DCMAKE_INSTALL_INCLUDEDIR=include/gdal \
  -DCMAKE_C_COMPILER_LAUNCHER=ccache \
  -DCMAKE_CXX_COMPILER_LAUNCHER=ccache \
  -DBUILD_TESTING=OFF \
  -DBUILD_JAVA_BINDINGS=OFF \
  -DBUILD_CSHARP_BINDINGS=OFF \
  -DBUILD_PYTHON_BINDINGS=ON \
  -DPython_EXECUTABLE="$PYTHON" \
  -DGDAL_PYTHON_INSTALL_PREFIX=/usr \
  -DGDAL_USE_GEOTIFF_INTERNAL=OFF \
  -DGDAL_USE_TIFF_INTERNAL=OFF
cmake --build "$BUILD" -j "$JOBS"
DESTDIR=$ROOT cmake --install "$BUILD"

# Ubuntu's pip installs to /usr/local. Move that to where Debian packages keep Python modules.
PYDIR=usr/lib/python3/dist-packages
mkdir -p "$ROOT/$PYDIR"
mv "$ROOT/usr/local/lib/python$PYVER/dist-packages/"* "$ROOT/$PYDIR/"
mv "$ROOT/usr/local/bin/"* "$ROOT/usr/bin/"
rm -rf "${ROOT:?}/usr/local"
find "$ROOT" -name direct_url.json -delete # only records the build directory
sed -i "1s|^#!.*python.*|#!/usr/bin/python3|" "$ROOT"/usr/bin/*.py

strip_elf
ABI=$(objdump -p "$ROOT/$LIB/libgdal.so" | sed -n 's/.*SONAME.*\.so\.//p')

# Keep the bindings on the new libgdal inside programs that load the PPA's older one, such as QGIS.
sed "s/@ABI@/$ABI/" "$(dirname "$(readlink -f "$0")")/osgeo_own_libgdal.py" >"$ROOT/$PYDIR/osgeo/_own_libgdal.py"
sed -i '1i from . import _own_libgdal  # added by the package build' "$ROOT/$PYDIR/osgeo/__init__.py"

take "libgdal$ABI" "$LIB/libgdal.so.*"
take gdal-plugins "$LIB/gdalplugins"
take gdal-data usr/share/gdal
take libgdal-dev usr/include usr/bin/gdal-config "$LIB/libgdal.so" "$LIB/cmake" "$LIB/pkgconfig"
take python3-gdal "$PYDIR"
take_rest gdal-bin

declare_shlib "libgdal$ABI" libgdal "$ABI"
cat >"$PKGS/python3-gdal/DEBIAN.postinst" <<'POST'
#!/bin/sh
set -e
if [ "$1" = configure ]; then py3compile -p python3-gdal; fi
POST
mkdir -p "$PKGS/python3-gdal/DEBIAN"
mv "$PKGS/python3-gdal/DEBIAN.postinst" "$PKGS/python3-gdal/DEBIAN/postinst"
printf '#!/bin/sh\nset -e\npy3clean -p python3-gdal\n' >"$PKGS/python3-gdal/DEBIAN/prerm"
chmod 755 "$PKGS"/python3-gdal/DEBIAN/{postinst,prerm}

DEV_DEPENDS=$(printf '%s, ' "${DEV_LIBS[@]}" |
  sed 's/libcurl4-openssl-dev/& | libcurl-dev/; s/libhdf4-alt-dev/& | libhdf4-dev/')
finish "libgdal$ABI" any "gdal-data (= $VERSION), gdal-plugins (= $VERSION), proj-data" "GDAL library" \
  "Breaks: libgdal-grass (<< 2:0), libgdal-plugin-grass (<< 2.0.0+)"
finish gdal-plugins any "" "GDAL plugin configuration"
finish gdal-data all "" "GDAL data files"
finish libgdal-dev any "libgdal$ABI (= $VERSION), $DEV_DEPENDS" "GDAL development files"
finish python3-gdal any "$(python_depends), python3-numpy" "GDAL Python bindings"
finish gdal-bin any "python3-gdal (= $VERSION)" "GDAL command line tools"
