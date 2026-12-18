#!/bin/bash
# Optional, per-user Aqua login item. Only the display owner starts at login.
set -euo pipefail
umask 077
label=io.github.blushgo.macweave.display
domain="gui/$(id -u)"
app="$HOME/Applications/MacWeave Display.app"
program="$app/Contents/MacOS/MacWeaveDisplay"
folder="$HOME/Library/LaunchAgents"
job="$folder/$label.plist"

die() { echo "$*" >&2; exit 1; }
[[ "$(id -u)" != 0 ]] || die "Run as the signed-in user without sudo."
[[ ! -L "$folder" && ! -L "$job" ]] || die "Refusing a symlinked login item."
case "${1:-}" in
  enable)
    [[ -x "$program" && ! -L "$app" && ! -L "$program" ]] || die "Install $app first."
    codesign --verify --strict "$app"
    [[ "$(plutil -extract CFBundleIdentifier raw -o - "$app/Contents/Info.plist")" == "$label" ]] ||
      die "Unexpected display application."
    [[ ! -e "$job" ]] || die "Login item exists. Use status to check it."
    if launchctl print "$domain/$label" >/dev/null 2>&1; then die "Service is already loaded."; fi
    mkdir -p "$folder"
    tmp=$(mktemp "$folder/.macweave.XXXXXX")
    trap 'rm -f "$tmp"' EXIT
    plutil -create xml1 "$tmp"
    plutil -insert Label -string "$label" "$tmp"
    plutil -insert ProgramArguments -array "$tmp"
    plutil -insert ProgramArguments.0 -string "$program" "$tmp"
    plutil -insert LimitLoadToSessionType -string Aqua "$tmp"
    plutil -insert RunAtLoad -bool YES "$tmp"
    plutil -lint "$tmp"
    ln "$tmp" "$job"
    if ! launchctl bootstrap "$domain" "$job"; then
      if [[ "$tmp" -ef "$job" ]]; then rm "$job"; fi
      die "Could not load the display login item."
    fi
    echo "Enabled MacWeave Display for this login and future GUI logins."
    ;;
  disable)
    [[ -f "$job" && "$(plutil -extract Label raw -o - "$job")" == "$label" &&
       "$(plutil -extract ProgramArguments.0 raw -o - "$job")" == "$program" ]] ||
      die "Expected MacWeave Display login item not found."
    if launchctl print "$domain/$label" >/dev/null 2>&1; then
      launchctl bootout "$domain" "$job"
    fi
    rm "$job"
    echo "Disabled MacWeave Display."
    ;;
  status)
    launchctl print "$domain/$label" | grep -E '^[[:space:]]*(state|pid|last exit code) = '
    ;;
  *) echo "Usage: bash Tools/display-login.sh enable|status|disable" >&2; exit 2 ;;
esac
