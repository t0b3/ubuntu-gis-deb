# shellcheck shell=bash disable=SC2034
# Shared helpers, sourced by the other scripts.
set -euo pipefail

export DEBIAN_FRONTEND=noninteractive
. /etc/os-release
CODENAME=$VERSION_CODENAME
ARCH=$(dpkg --print-architecture)
case $ARCH in
  amd64) MULTIARCH=x86_64-linux-gnu ;;
  arm64) MULTIARCH=aarch64-linux-gnu ;;
  *) echo "Unsupported architecture $ARCH" >&2; exit 1 ;;
esac
# Raise the default when the packaging changes, so that apt replaces packages of the same commit.
REVISION=${DEB_REVISION:-2}
MAINTAINER=${DEB_MAINTAINER:-"GIS debs CI <noreply@example.com>"}
JOBS=${JOBS:-$(nproc)}
WORK=${WORK:-$PWD/work}
DIST=${DIST:-$PWD/dist}

# Always build with the distribution's Python, whatever "python3" resolves to on this machine,
# because python3-numpy and python3-wxgtk4.0 only support that version.
use_distro_python() {
  PYVER=$(dpkg-query -W -f '${Version}' python3-minimal | cut -d. -f1,2)
  PYTHON=/usr/bin/python$PYVER
  mkdir -p "$WORK/bin"
  ln -sfn "$PYTHON" "$WORK/bin/python3"
  export PATH="$WORK/bin:$PATH"
}

# Dependency on exactly that Python version, for compiled modules.
python_depends() {
  echo "python3 (>= $PYVER), python3 (<< ${PYVER%.*}.$((${PYVER#*.} + 1)))"
}

# version_from_tag TAG: v3.14.0beta2 -> 3.14.0~beta2, final-3_44_17 -> 3.44.17
version_from_tag() { sed -E 's/^(v|final-)//; s/_/./g; s/(alpha|beta|rc|RC)/~\L\1/' <<<"$1"; }

# fetch_source URL REF DIR
#   REF: empty or HEAD (default branch), "latest-release", a branch, a tag or a full commit SHA.
#   RELEASE_TAGS may hold a pattern for the tags that "latest-release" considers.
#   Sets SRC_TAG when REF is a tag, otherwise leaves it empty. Sets RELEASED to all released versions.
fetch_source() {
  local url=$1 ref=${2:-HEAD} dir=$3 tags tag
  tags=$(git ls-remote --tags --refs "$url" | sed 's#.*refs/tags/##')
  if [ "$ref" = latest-release ]; then
    ref=$(grep -E "${RELEASE_TAGS:-^v?[0-9]+\.[0-9]+\.[0-9]+$}" <<<"$tags" | sort -V | tail -n1)
  fi
  SRC_TAG=
  if grep -qxF -- "$ref" <<<"$tags"; then SRC_TAG=$ref; fi
  RELEASED=$(grep -E '^(v|final-)?[0-9]+[._][0-9]+[._][0-9]+$' <<<"$tags" |
    while read -r tag; do version_from_tag "$tag"; done)
  rm -rf "$dir"
  git init -q "$dir"
  git -C "$dir" fetch -q --depth 1 "$url" "$ref"
  git -C "$dir" -c advice.detachedHead=false checkout -q FETCH_HEAD
  echo "Fetched $url ref=$ref commit=$(git -C "$dir" rev-parse HEAD)"
}

# deb_version DIR BASE_VERSION: version for the packages, for example
#   3.13.4-1~noble1                               a release tag
#   3.14.0~git202612261530.87e38c78a3-1~noble1    before BASE_VERSION is released: sorts below it
#   3.44.17+git202612190139.8518d23830-1~noble1   after BASE_VERSION was released: sorts above it
deb_version() {
  local v sep='~'
  if [ -n "$SRC_TAG" ]; then
    v=$(version_from_tag "$SRC_TAG")
  else
    if grep -qxF -- "$2" <<<"$RELEASED"; then sep=+; fi
    v="$2${sep}git$(TZ=UTC git -C "$1" log -1 --format=%cd --date=format-local:%Y%m%d%H%M).$(git -C "$1" rev-parse --short=10 HEAD)"
  fi
  echo "$v-$REVISION~${CODENAME}1"
}

is_elf() { [ "$(head -c4 "$1" | tr -d '\0')" = $'\x7fELF' ]; }

# The functions below split the staged install tree $ROOT into packages under $PKGS, with the same
# names and file layout as the UbuntuGIS packages, so that apt upgrades those in place.
# They use ROOT, PKGS, SRC, VERSION and HOMEPAGE.

strip_elf() {
  local f
  find "$ROOT" -type f -print0 | while IFS= read -r -d '' f; do
    if is_elf "$f"; then strip --strip-unneeded "$f"; fi
  done
}

# take PACKAGE PATTERN...: move matching paths, relative to $ROOT, into PACKAGE. Every pattern must match.
take() {
  local pkg=$1 pat path
  shift
  for pat in "$@"; do
    compgen -G "$ROOT/$pat" >/dev/null || { echo "$pkg: nothing matches $pat" >&2; return 1; }
    while IFS= read -r path; do
      path=${path#"$ROOT"/}
      mkdir -p "$PKGS/$pkg/$(dirname "$path")"
      mv "$ROOT/$path" "$PKGS/$pkg/$path"
    done < <(compgen -G "$ROOT/$pat")
  done
}

# take_rest PACKAGE: move everything that is left, so that files added upstream are never lost.
take_rest() {
  mkdir -p "$PKGS/$1"
  cp -a "$ROOT/." "$PKGS/$1/"
  rm -rf "$ROOT"
}

# shlib_depends DIR [LIBDIR...]: Debian dependencies of the ELF files under DIR. LIBDIRs hold libraries
# from this build; their package is looked up in $PKGS/shlibs.local.
shlib_depends() {
  local dir=$1 tmp args=() f d found=
  shift
  for d in "$@"; do args+=("-l$d"); done
  while IFS= read -r -d '' f; do
    if is_elf "$f"; then args+=("-e$f"); found=1; fi
  done < <(find "$dir" -type f -print0)
  [ -n "$found" ] || return 0
  tmp=$(mktemp -d)
  mkdir "$tmp/debian"
  printf 'Source: x\n\nPackage: x\nArchitecture: any\n' >"$tmp/debian/control"
  if [ -f "$PKGS/shlibs.local" ]; then cp "$PKGS/shlibs.local" "$tmp/debian/"; fi
  (cd "$tmp" && dpkg-shlibdeps -O --ignore-missing-info "${args[@]}" 2>log >out) ||
    { cat "$tmp/log" >&2; return 1; }
  sed -n 's/^shlibs:Depends=//p' "$tmp/out"
  rm -rf "$tmp"
}

# declare_shlib PACKAGE LIBNAME ABI: packages linked to this library depend on exactly this build.
declare_shlib() {
  mkdir -p "$PKGS/$1/DEBIAN"
  echo "$2 $3 $1 (= $VERSION)" | tee -a "$PKGS/shlibs.local" >"$PKGS/$1/DEBIAN/shlibs"
  echo 'activate-noawait ldconfig' >"$PKGS/$1/DEBIAN/triggers"
}

# finish PACKAGE any|all DEPENDS DESCRIPTION [CONTROL_LINE...]
finish() {
  local pkg=$1 arch=$2 depends=$3 desc=$4 dir=$PKGS/$1 doc shlibs
  shift 4
  if [ "$arch" = any ]; then
    arch=$ARCH
    shlibs=$(shlib_depends "$dir" "$PKGS"/lib*/usr/lib/"$MULTIARCH" "$PKGS"/*/usr/lib/grass*/lib)
    depends=$(sed 's/^, //; s/, $//' <<<"$shlibs, $depends")
  fi
  doc=$dir/usr/share/doc/$pkg
  mkdir -p "$dir/DEBIAN" "$doc"
  cp "$LICENSE" "$doc/copyright"
  git -C "$SRC" rev-parse HEAD >"$doc/commit"
  {
    printf 'Package: %s\nVersion: %s\nArchitecture: %s\nMaintainer: %s\n' "$pkg" "$VERSION" "$arch" "$MAINTAINER"
    printf 'Section: science\nPriority: optional\nHomepage: %s\n' "$HOMEPAGE"
    printf 'Installed-Size: %s\n' "$(du -sk --exclude=DEBIAN "$dir" | cut -f1)"
    if [ -n "$depends" ]; then printf 'Depends: %s\n' "$depends"; fi
    if [ $# -gt 0 ]; then printf '%s\n' "$@"; fi
    printf 'Description: %s\n Built from GitHub sources. Replaces the UbuntuGIS package.\n' "$desc"
  } >"$dir/DEBIAN/control"
  mkdir -p "$DIST"
  dpkg-deb --root-owner-group -Zxz --build "$dir" "$DIST/${pkg}_${VERSION}_$arch.deb"
}

# clean_bytecode PACKAGE DIR: on removal, delete the bytecode that Python wrote below DIR.
clean_bytecode() {
  mkdir -p "$PKGS/$1/DEBIAN"
  cat >"$PKGS/$1/DEBIAN/prerm" <<PRERM
#!/bin/sh
set -e
if [ -d $2 ]; then
  find $2 -type d -name __pycache__ -prune -exec rm -rf {} +
fi
PRERM
  chmod 755 "$PKGS/$1/DEBIAN/prerm"
}
