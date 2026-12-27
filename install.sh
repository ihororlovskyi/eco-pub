#!/usr/bin/env sh
# Builds EcoPub.app from this clone and installs, updates, or removes it in /Applications.
#
#   ./install.sh [install]    build the current checkout and install it
#   ./install.sh update       pull the current branch, then install
#   ./install.sh uninstall    remove the app; stored keys stay in the Keychain
set -e

PROJECT_ROOT=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
PROCESS="efbr"
APP="/Applications/EcoPub.app"
# The file name before the rename; two copies would share one bundle id.
OLD_APP="/Applications/efbr.app"
BUILD="$PROJECT_ROOT/build/EcoPub.app"

# What a build was made from. The build number and date differ on every build, so the
# signature cannot tell. Empty without a commit (changed files): then always reinstall.
build_id() {
  commit=$(plutil -extract AppCommit raw -o - "$1/Contents/Info.plist" 2>/dev/null) || return 0
  for key in AppPrerelease AppSourceDirectory; do
    # plutil reports a missing key on stdout, so keep its output only on success.
    value=$(plutil -extract "$key" raw -o - "$1/Contents/Info.plist" 2>/dev/null) || value=""
    commit="$commit|$value"
  done
  echo "$commit"
}

install_app() {
  "$PROJECT_ROOT/scripts/bundle.sh"

  id=$(build_id "$BUILD")
  if [ -n "$id" ] && [ ! -e "$OLD_APP" ] && [ -d "$APP" ] && [ "$(build_id "$APP")" = "$id" ]; then
    echo "EcoPub is up to date."
    return
  fi

  pkill -x "$PROCESS" 2>/dev/null || true
  rm -rf "$APP" "$OLD_APP"
  ditto "$BUILD" "$APP"
  open "$APP"
  echo "Installed EcoPub. Look for the EF icon in the menu bar."
}

case "${1:-install}" in
  install)
    install_app
    ;;
  update)
    git -C "$PROJECT_ROOT" pull --ff-only
    # The pull may have changed this script.
    exec "$PROJECT_ROOT/install.sh" install
    ;;
  uninstall)
    pkill -x "$PROCESS" 2>/dev/null || true
    rm -rf "$APP" "$OLD_APP"
    echo "Removed EcoPub. EcoFlow keys, if you added them, stay in the login Keychain. To delete them:"
    echo "  security delete-generic-password -s com.ihororlovskyi.efbr"
    ;;
  *)
    echo "Usage: install.sh [install | update | uninstall]" >&2
    exit 1
    ;;
esac
