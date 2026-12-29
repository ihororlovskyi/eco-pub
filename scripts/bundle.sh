#!/bin/sh
# Builds a release binary and wraps it into EcoPub.app (menu bar only).
#
#   scripts/bundle.sh           build/EcoPub.app, ad-hoc signed
#   scripts/bundle.sh --rc N    build/rc/EcoPub.app, a release candidate from a clean commit
#   scripts/bundle.sh --release build/release/EcoPub-v<version>.zip, ad-hoc signed, from a clean commit
#
# Candidates are signed with one certificate. ECOPUB_SIGN_IDENTITY takes another one, or - for an
# ad-hoc signature.
set -e

PROJECT_ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
VERSION=$(sed -n 's/^## \[\([0-9][0-9.]*\)\].*/\1/p' "$PROJECT_ROOT/CHANGELOG.md" | head -n 1)

usage() {
  echo "Usage: scripts/bundle.sh [--rc N | --release]" >&2
  exit 1
}

RC=""
PUBLISHED=""
OUTPUT="$PROJECT_ROOT/build"
case "${1:-}" in
  "") [ $# -eq 0 ] || usage ;;
  --rc)
    [ $# -eq 2 ] || usage
    case "$2" in "" | 0* | *[!0-9]*) usage ;; esac
    RC="rc$2"
    OUTPUT="$PROJECT_ROOT/build/rc"
    ;;
  --release)
    [ $# -eq 1 ] || usage
    PUBLISHED=yes
    OUTPUT="$PROJECT_ROOT/build/release"
    ;;
  *) usage ;;
esac

# The commit is stamped only when the build really is that commit.
COMMIT=""
# Grows with every build, also between candidates of one commit: the time in seconds, or
# one more than the last build of any worktree. The kernel drops the lock when a build dies.
NUMBERS="$(git -C "$PROJECT_ROOT" rev-parse --path-format=absolute --git-common-dir)/bundle-number"
BUILD_NUMBER=$(perl -MFcntl=:flock -e '
  open(my $file, "+>>", $ARGV[0]) or die "$ARGV[0]: $!\n";
  flock($file, LOCK_EX) or die "lock: $!\n";
  seek($file, 0, 0);
  my $last = <$file> || 0;
  my $next = time;
  $next = $last + 1 if $next <= $last;
  truncate($file, 0) or die "truncate: $!\n";
  print $file "$next\n";
  print "$next\n";
' "$NUMBERS")
if git -C "$PROJECT_ROOT" rev-parse --verify -q HEAD >/dev/null 2>&1; then
  if [ -z "$(git -C "$PROJECT_ROOT" status --porcelain)" ]; then
    COMMIT=$(git -C "$PROJECT_ROOT" rev-parse --short=7 HEAD)
  fi
fi
if [ -n "$RC$PUBLISHED" ] && [ -z "$COMMIT" ]; then
  echo "A release or a candidate needs a clean working tree." >&2
  exit 1
fi

IDENTITY=-
if [ -n "$RC" ]; then
  # Ihor Orlovskyi Apps, self-signed: only its owner has the key.
  IDENTITY=${ECOPUB_SIGN_IDENTITY:-6F1E8FF369386FA1119416700E2D41F0DDA487DF}
fi
if [ "$IDENTITY" != - ]; then
  case "$(security find-identity -p codesigning)" in
    *"$IDENTITY"*) ;;
    *)
      echo "No certificate $IDENTITY in the keychain. Set ECOPUB_SIGN_IDENTITY to yours, or to - for an ad-hoc signature." >&2
      exit 1
      ;;
  esac
fi

APP="$OUTPUT/EcoPub.app"
PLIST="$APP/Contents/Info.plist"

swift build -c release --arch arm64 --package-path "$PROJECT_ROOT"
BIN=$(swift build -c release --arch arm64 --package-path "$PROJECT_ROOT" --show-bin-path)/efbr

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/efbr"
if [ -n "$PUBLISHED" ]; then
  # The debug map names every source file by its full path on this Mac.
  strip -S -x "$APP/Contents/MacOS/efbr"
  if grep -aqF "$PROJECT_ROOT" "$APP/Contents/MacOS/efbr"; then
    echo "The binary still names $PROJECT_ROOT." >&2
    exit 1
  fi
fi
cp "$PROJECT_ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/"
cat > "$PLIST" <<XML
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>efbr</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleIdentifier</key><string>com.ihororlovskyi.efbr</string>
  <key>CFBundleName</key><string>EcoPub</string>
  <key>CFBundleDisplayName</key><string>EcoPub</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD_NUMBER</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSAppleEventsUsageDescription</key><string>EcoPub puts the update command at the prompt of your terminal. You run it yourself.</string>
  <key>NSHumanReadableCopyright</key><string>Copyright 2026 Ihor Orlovskyi. MIT License.</string>
</dict>
</plist>
XML

stamp() {
  plutil -insert "$1" -string "$2" "$PLIST"
}
stamp AppBuildDate "$(date +%Y-%m-%d)"
if [ -n "$PUBLISHED" ]; then
  # A published build names no folder of this Mac.
  stamp AppPublished yes
else
  stamp AppSourceDirectory "$PROJECT_ROOT"
  stamp AppInstallerHash "$(shasum -a 256 "$PROJECT_ROOT/install.sh" | cut -d ' ' -f 1)"
fi
if [ -n "$COMMIT" ]; then stamp AppCommit "$COMMIT"; fi
if [ -n "$RC" ]; then stamp AppPrerelease "$RC"; fi

codesign --force --sign "$IDENTITY" "$APP"
if [ -n "$PUBLISHED" ]; then
  codesign --verify --strict "$APP"
  ZIP="$OUTPUT/EcoPub-v$VERSION.zip"
  rm -f "$ZIP"
  ditto -c -k --keepParent "$APP" "$ZIP"
  shasum -a 256 "$ZIP"
else
  echo "$APP"
fi
