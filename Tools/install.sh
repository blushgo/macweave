#!/bin/bash
# Install one verified role on this Mac. Does not launch, enroll or change permissions.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
case "${1:-}" in
  host) name="MacWeave Host"; binary=MacWeaveHost ;;
  client) name=MacWeave; binary=MacWeave ;;
  display) name="MacWeave Display"; binary=MacWeaveDisplay ;;
  *) echo 'Usage: bash Tools/install.sh client|host|display [absolute Applications directory]' >&2; exit 2 ;;
esac
role="$1"
dir="${2:-$HOME/Applications}"
[[ "$dir" == /* && "$dir" != / && ! -L "$dir" && $# -le 2 ]] || exit 2
mkdir -p "$dir"
[[ -O "$dir" && -d "$dir" ]] || exit 2
target="$dir/$name.app"
source_app="build/$name.app"
verify() {
  local info="$1/Contents/Info.plist"
  [[ ! -L "$1" && -d "$1" && ! -L "$info" && -x "$1/Contents/MacOS/$binary" ]] || return 1
  [[ "$(plutil -extract CFBundleIdentifier raw "$info")" == "io.github.blushgo.macweave.$role" ]] || return 1
  [[ "$(plutil -extract CFBundleExecutable raw "$info")" == "$binary" ]] || return 1
  codesign --verify --strict --deep "$1"
}
verify "$source_app"
[[ ! -L "$target" ]] || exit 2
if [[ -e "$target" ]]; then
  verify "$target"
  if pgrep -u "$(id -u)" -x "$binary" >/dev/null; then
    echo "Quit $name before updating." >&2
    exit 3
  elif [[ $? != 1 ]]; then
    echo "Could not confirm that $name is stopped." >&2
    exit 4
  fi
fi
# Stage on the same volume. The previous bundle stays outside application discovery.
stage="$(mktemp -d "$dir/.macweave-$role.XXXXXXXX")"
ditto "$source_app" "$stage/$name.app"
verify "$stage/$name.app"
rollback() {
  if [[ -d "$stage/previous.bundle-backup" && ! -e "$target" && ! -L "$target" ]]; then
    mv "$stage/previous.bundle-backup" "$target"
  fi
}
trap rollback EXIT
if [[ -e "$target" ]]; then
  mv "$target" "$stage/previous.bundle-backup"
  echo "Backup: $stage/previous.bundle-backup"
fi
mv "$stage/$name.app" "$target"
if ! verify "$target"; then
  mv "$target" "$stage/failed.bundle-backup"
  exit 1
fi
trap - EXIT
if [[ ! -e "$stage/previous.bundle-backup" ]]; then rmdir "$stage"; fi
echo "Verified: $target"
