#!/usr/bin/env bash
# Builds a release Reqlet.app into ./build. Pass --install to copy it to /Applications.
# Env: CODESIGN_IDENTITY, ARCH=arm64|x86_64 (single architecture), UNIVERSAL=1 (both),
#      REQLET_VERSION / REQLET_BUILD (see below).
set -euo pipefail
cd "$(dirname "$0")/.."

# SwiftUI's macros (@State etc.) ship only with Xcode, not with the Command Line Tools.
DEV_DIR="${DEVELOPER_DIR:-$(xcode-select -p 2>/dev/null || true)}"
if [[ "$DEV_DIR" != *.app/Contents/Developer ]]; then
  cat >&2 <<MSG
error: Reqlet needs Xcode to build, but the active developer directory is:
  ${DEV_DIR:-<none>}
The Command Line Tools don't include SwiftUI's macro plugin, so the build fails with
"plugin for module 'SwiftUIMacros' not found". Install Xcode, then either:
  sudo xcode-select -s /Applications/Xcode.app/Contents/Developer
or run once with:
  DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer $0
MSG
  exit 1
fi

# Regenerate the icon when the master PNG is newer than the .icns.
if [ ! -f Resources/AppIcon.icns ] || [ Resources/AppIcon.png -nt Resources/AppIcon.icns ]; then scripts/make-icon.sh; fi

# 发布版按架构分别构建（每个 DMG 只含一种架构）；UNIVERSAL=1 仍可构建合并版。
ARCH_FLAGS=()
if [[ "${UNIVERSAL:-}" == "1" ]]; then
  ARCH_FLAGS=(--arch arm64 --arch x86_64)
elif [[ -n "${ARCH:-}" ]]; then
  case "$ARCH" in
    arm64|x86_64) ARCH_FLAGS=(--arch "$ARCH") ;;
    *) echo "error: ARCH must be arm64 or x86_64" >&2; exit 1 ;;
  esac
fi
swift build -c release --product Reqlet ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"}
BIN_DIR="$(swift build -c release ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"} --show-bin-path)"

APP="build/Reqlet.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/Reqlet" "$APP/Contents/MacOS/Reqlet"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# REQLET_VERSION=1.2.0 stamps the version shown in About Reqlet (releases set it from the tag).
if [[ -n "${REQLET_VERSION:-}" ]]; then
  /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $REQLET_VERSION" "$APP/Contents/Info.plist"
  /usr/libexec/PlistBuddy -c "Set :CFBundleVersion ${REQLET_BUILD:-$REQLET_VERSION}" "$APP/Contents/Info.plist"
fi
# Releases are ad-hoc signed (CODESIGN_IDENTITY="-"), so no certificate is needed in CI.
# Pass CODESIGN_IDENTITY to sign with your own identity locally.
IDENTITY="${CODESIGN_IDENTITY:--}"
# Hardened runtime keeps the app compatible with future signing; Developer ID builds get a timestamp.
SIGN_FLAGS=(--force --options runtime)
if [[ "$IDENTITY" == Developer\ ID\ Application* ]]; then SIGN_FLAGS+=(--timestamp); fi
codesign "${SIGN_FLAGS[@]}" --sign "${IDENTITY:--}" "$APP" >/dev/null
echo "Signed with: ${IDENTITY:-ad-hoc}"

echo "Built $APP"

if [[ "${1:-}" == "--install" ]]; then
  rm -rf /Applications/Reqlet.app
  cp -R "$APP" /Applications/
  echo "Installed to /Applications/Reqlet.app"
fi
