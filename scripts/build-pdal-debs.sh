#!/usr/bin/env bash
# Build the PDAL packages from GitHub sources. Run as root, after installing the new libgdal-dev.
# Usage: build-pdal-debs.sh [REF]
. "$(dirname "$(readlink -f "$0")")/common.sh"

SRC=$WORK/pdal BUILD=$WORK/pdal-build ROOT=$WORK/pdal-root PKGS=$WORK/pdal-pkgs
HOMEPAGE=https://pdal.org/ LICENSE=$SRC/LICENSE.txt

apt-get install -y --no-install-recommends \
  build-essential ccache cmake dpkg-dev git ninja-build pkgconf \
  libcurl4-openssl-dev libdraco-dev libgeotiff-dev libhdf5-dev liblzma-dev libpq-dev libproj-dev \
  libssl-dev libxerces-c-dev libxml2-dev libzstd-dev zlib1g-dev
LIB=usr/lib/$MULTIARCH

fetch_source https://github.com/PDAL/PDAL.git "${1:-}" "$SRC"
VERSION=$(deb_version "$SRC" "$(sed -nE 's/^project\(PDAL VERSION ([0-9.]+).*/\1/p' "$SRC/CMakeLists.txt")")
echo "Building PDAL $VERSION"

rm -rf "$BUILD" "$ROOT" "$PKGS"
cmake -S "$SRC" -B "$BUILD" -G Ninja \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_INSTALL_PREFIX=/usr \
  -DCMAKE_INSTALL_LIBDIR="lib/$MULTIARCH" \
  -DPDAL_PLUGIN_INSTALL_PATH="/usr/lib/$MULTIARCH" \
  -DCMAKE_SKIP_INSTALL_RPATH=ON \
  -DCMAKE_C_COMPILER_LAUNCHER=ccache \
  -DCMAKE_CXX_COMPILER_LAUNCHER=ccache \
  -DBUILD_PLUGIN_DRACO=ON \
  -DBUILD_PLUGIN_E57=ON \
  -DBUILD_PLUGIN_HDF=ON \
  -DBUILD_PLUGIN_ICEBRIDGE=ON \
  -DBUILD_PLUGIN_PGPOINTCLOUD=ON \
  -DBUILD_PGPOINTCLOUD_TESTS=OFF \
  -DWITH_TESTS=OFF
cmake --build "$BUILD" -j "$JOBS"
DESTDIR=$ROOT cmake --install "$BUILD"

strip_elf
ABI=$(objdump -p "$ROOT/$LIB/libpdalcpp.so" | sed -n 's/.*SONAME.*\.so\.//p')
take "libpdal$ABI" "$LIB/libpdalcpp.so.*"
take libpdal-plugins "$LIB/libpdal_plugin_*"
# The E57 plugins use a bundled library that is not packaged in Ubuntu.
rm -r "${ROOT:?}/usr/include/E57Format" "$ROOT/$LIB/cmake/E57Format" "$ROOT/$LIB/libE57Format.so" || true
if compgen -G "$ROOT/$LIB/libE57Format.so.*" >/dev/null; then
  take libpdal-plugins "$LIB/libE57Format.so.*"
fi
take libpdal-dev usr/include usr/bin/pdal-config "$LIB/libpdalcpp.so" "$LIB/cmake" "$LIB/pkgconfig"
take_rest pdal

declare_shlib "libpdal$ABI" libpdalcpp "$ABI"
# All plugins are in one package here. The PPA has one package for each.
OLD_PLUGINS=$(printf ', libpdal-plugin-%s' e57 faux hdf icebridge pgpointcloud)
finish "libpdal$ABI" any "" "PDAL library" "Recommends: libpdal-plugins"
finish libpdal-plugins any "" "PDAL plugins" "Conflicts: ${OLD_PLUGINS#, }" "Replaces: ${OLD_PLUGINS#, }"
finish libpdal-dev any "libpdal$ABI (= $VERSION), libgdal-dev, libgeotiff-dev, libproj-dev, libxml2-dev" \
  "PDAL development files"
finish pdal any "" "PDAL command line tool"
