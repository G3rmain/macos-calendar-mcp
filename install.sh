#!/bin/zsh
# Builds calendar-mcp (universal binary), packages it as "Calendar MCP.app", signs it,
# and asks macOS for Calendar access.
#
#   ./install.sh                 build, install to ~/Applications and request access
#   ./install.sh --no-authorize  skip the permission request (e.g. in CI)
#
# Environment overrides:
#   CALENDAR_MCP_APP            install path        (default: ~/Applications/Calendar MCP.app)
#   CALENDAR_MCP_SIGN_IDENTITY  codesign identity   (default: first valid identity, else ad hoc)
#   CALENDAR_MCP_BUNDLE_ID      bundle identifier   (default: from Info.plist)
set -euo pipefail
cd "${0:A:h}"

APP="${CALENDAR_MCP_APP:-$HOME/Applications/Calendar MCP.app}"
BIN=calendar-mcp
AUTHORIZE=1
for arg in "$@"; do
  case "$arg" in
    --no-authorize) AUTHORIZE=0 ;;
    -h|--help) sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) print -u2 "Unknown option: $arg"; exit 2 ;;
  esac
done

print "==> Building $BIN (arm64 + x86_64)"
mkdir -p build
for arch in arm64 x86_64; do
  swiftc -O -swift-version 5 -target "$arch-apple-macos14.0" \
    -framework EventKit Sources/*.swift -o "build/$BIN-$arch"
done
lipo -create -output "build/$BIN" "build/$BIN-arm64" "build/$BIN-x86_64"

# The Calendar permission is tied to the code signature. A real identity (Apple Development,
# Developer ID or a self-signed code-signing certificate) keeps it across rebuilds; ad hoc does not.
IDENTITY="${CALENDAR_MCP_SIGN_IDENTITY:-}"
if [[ -z "$IDENTITY" ]]; then
  IDENTITY=$(security find-identity -v -p codesigning 2>/dev/null | awk '/^ *[0-9]+\)/ {print $2; exit}')
fi
if [[ -z "$IDENTITY" || "$IDENTITY" == "-" ]]; then
  IDENTITY="-"
  print "==> Signing ad hoc (no code-signing identity found or selected)."
  print "    The Calendar permission will be tied to this exact build (see README → Signing)."
else
  NAME=$(security find-identity -v -p codesigning 2>/dev/null | awk -v id="$IDENTITY" '$2 == id { sub(/^[^"]*"/, ""); sub(/"$/, ""); print; exit }')
  print "==> Signing with: ${NAME:-$IDENTITY}"
fi

STAGE="$APP.tmp"
rm -rf "$STAGE"
mkdir -p "$STAGE/Contents/MacOS"
cp Info.plist "$STAGE/Contents/Info.plist"
if [[ -n "${CALENDAR_MCP_BUNDLE_ID:-}" ]]; then
  /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $CALENDAR_MCP_BUNDLE_ID" "$STAGE/Contents/Info.plist"
fi
cp "build/$BIN" "$STAGE/Contents/MacOS/$BIN"
# No hardened runtime: with it, EventKit would also require the personal-information.calendars entitlement.
codesign --force --timestamp=none --sign "$IDENTITY" "$STAGE"

mkdir -p "${APP:h}"
rm -rf "$APP"
mv "$STAGE" "$APP"
codesign --verify --strict "$APP"
EXEC="$APP/Contents/MacOS/$BIN"
BUNDLE_ID=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$APP/Contents/Info.plist")
print "==> Installed: $APP ($BUNDLE_ID)"

if [[ $AUTHORIZE == 1 ]]; then
  if "$EXEC" --status >/dev/null 2>&1; then
    print "==> Calendar access: already granted"
  else
    print "==> Requesting Calendar access: click “Allow” in the macOS dialog…"
    open -W -n "$APP" --args --authorize || true
    if ! "$EXEC" --status; then
      print -u2 "    Access not granted. If it says “denied”, reset it and run this script again:"
      print -u2 "      tccutil reset Calendar $BUNDLE_ID"
    fi
  fi
fi

print
print "Register it with your MCP client, for example Claude Code:"
print "  claude mcp add --scope user calendar -- \"$EXEC\""
