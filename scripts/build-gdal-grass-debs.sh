#!/usr/bin/env bash
# Build libgdal-plugin-grass, the GDAL driver that reads GRASS data, from GitHub sources.
# Run as root, after installing the new libgdal-dev, grass-core and grass-dev.
# Usage: build-gdal-grass-debs.sh [REF]
. "$(dirname "$(readlink -f "$0")")/common.sh"

SRC=$WORK/gdal-grass BUILD=$WORK/gdal-grass-build ROOT=$WORK/gdal-grass-root PKGS=$WORK/gdal-grass-pkgs
HOMEPAGE=https://github.com/OSGeo/gdal-grass LICENSE=$SRC/LICENSE

apt-get install -y --no-install-recommends \
  build-essential ccache cmake dpkg-dev git libpq-dev libproj-dev ninja-build pkgconf
PLUGINS=usr/lib/$MULTIARCH/gdalplugins

fetch_source https://github.com/OSGeo/gdal-grass.git "${1:-}" "$SRC"
VERSION=$(deb_version "$SRC" "$(sed -nE 's/^set\(CPACK_PACKAGE_VERSION_(MAJOR|MINOR|PATCH) "([0-9]+)"\)/\2/p' \
  "$SRC/CMakeLists.txt" | paste -sd.)")
echo "Building gdal-grass $VERSION"

# GDAL first looks for plugins in a folder named after its version. Using that keeps this plugin away
# from the PPA's older libgdal, which other programs may still load. drivers.ini has to be there too.
GDAL_MM=$(gdal-config --version | grep -oE '^[0-9]+\.[0-9]+')

rm -rf "$BUILD" "$ROOT" "$PKGS"
# The headers of current GDAL need C++17.
sed -i 's/^set(CMAKE_CXX_STANDARD 11)/set(CMAKE_CXX_STANDARD 17)/' "$SRC/CMakeLists.txt"
# GDAL 3.14 changed the return type of TestCapability() from int to bool.
if grep -q 'virtual bool TestCapability' /usr/include/gdal/gdal_dataset.h; then
  sed -i -E '/TestCapability\(/s/-> int/-> bool/' "$SRC"/source/*.cpp "$SRC"/source/*.h
fi
cmake -S "$SRC" -B "$BUILD" -G Ninja \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_INSTALL_PREFIX=/usr \
  -DAUTOLOAD_DIR="/$PLUGINS/$GDAL_MM" \
  -DCMAKE_CXX_COMPILER_LAUNCHER=ccache \
  -DBUILD_TESTING=OFF
cmake --build "$BUILD" -j "$JOBS"
DESTDIR=$ROOT cmake --install "$BUILD"
ln -s ../drivers.ini "$ROOT/$PLUGINS/$GDAL_MM/drivers.ini"

strip_elf
take_rest libgdal-plugin-grass
GRASS_VERSION=$(dpkg-query -W -f '${Version}' grass-core)
finish libgdal-plugin-grass any "grass-core (= $GRASS_VERSION), gdal-plugins" "GDAL driver for GRASS data" \
  "Conflicts: libgdal-grass" "Replaces: libgdal-grass" "Provides: libgdal-grass"
