#!/usr/bin/env bash
# Build the QGIS packages from GitHub sources, with the Debian packaging in the QGIS repository.
# Run as root, after installing the new GDAL, PDAL and GRASS packages.
# Usage: build-qgis-debs.sh [REF]
#   Without REF this builds release-3_44, the newest branch that supports Ubuntu 24.04: QGIS 4 needs
#   Qt 6.6 or newer, and Ubuntu 24.04 has 6.4.
. "$(dirname "$(readlink -f "$0")")/common.sh"

TOP=$WORK/qgis SRC=$WORK/qgis/src

apt-get install -y --no-install-recommends build-essential ccache dpkg-dev git pkgconf python3-dev
rm -rf "$TOP"
mkdir -p "$TOP"
# shellcheck disable=SC2034
RELEASE_TAGS='^final-3_[0-9]+_[0-9]+$'
fetch_source https://github.com/qgis/QGIS.git "${1:-release-3_44}" "$SRC"
cd "$SRC"
VERSION=$(deb_version "$SRC" "$(sed -nE 's/^set\(CPACK_PACKAGE_VERSION_(MAJOR|MINOR|PATCH) "([0-9]+)"\)/\2/ip' \
  CMakeLists.txt | paste -sd.)")
echo "Building QGIS $VERSION"

printf 'qgis (%s) %s; urgency=medium\n\n  * Build from GitHub commit %s.\n\n -- %s  %s\n\n' \
  "$VERSION" "$CODENAME" "$(git rev-parse HEAD)" "$MAINTAINER" "$(git log -1 --format=%cD)" |
  cat - debian/changelog >"$TOP/changelog"
mv "$TOP/changelog" debian/changelog
# The PPA has some of these files in packages that QGIS's packaging does not have.
sed -i -e '/^Package: libqgis-dev$/a Conflicts: qgis-sip\nReplaces: qgis-sip' \
  -e 's/^Provides: qgis-dev$/Provides: qgis-dev, qgis-sip/' \
  -e '/^Package: qgis-server-common$/a Conflicts: qgis-server-bin\nReplaces: qgis-server-bin' \
  -e 's/^\(Breaks\|Replaces\): python-qgis-common (<< ${source:Version})$/&, python3-qgis (<< ${source:Version})/' \
  debian/control.in

# This build name makes QGIS's packaging turn on PDAL support, for the PDAL in this build.
export DEB_BUILD_NAME=gis-$CODENAME-ubuntugis-$ARCH
export DEB_BUILD_OPTIONS="nocheck noautodbgsym terse parallel=$JOBS"
# Debug information would multiply the build's size and slow it down.
export DEB_CFLAGS_STRIP=-g DEB_CXXFLAGS_STRIP=-g
debian/rules templates
apt-get build-dep -y --no-install-recommends "$SRC"
dpkg-buildpackage -b -uc -us

mkdir -p "$DIST"
rm -f "$TOP"/qgis-dbg_*.deb "$TOP"/python-qgis*_*.deb # empty debug and transitional packages
cp "$TOP"/*.deb "$DIST/"
