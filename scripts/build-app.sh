#!/usr/bin/env bash
# Builds a release Reqlet.app into ./build. Pass --install to copy it to /Applications.
# Env: CODESIGN_IDENTITY, ARCH=arm64|x86_64 (single architecture), UNIVERSAL=1 (both),
#      REQLET_VERSION / REQLET_BUILD (see below).
set -euo pipefail
cd "$(dirname "$0")/.."

# 只依赖 Swift 6.1+ 工具链：完整 Xcode 和 Command Line Tools 都可以构建。
# 项目没有使用 #Preview 等 SwiftUIMacros；@Observable / Swift Testing 的宏插件 CLT 已自带。
if ! command -v swift >/dev/null 2>&1; then
  echo "error: swift not found. Install the Command Line Tools: xcode-select --install" >&2
  exit 1
fi
SWIFT_VERSION="$(swift --version 2>&1 | sed -nE 's/.*Swift version ([0-9]+\.[0-9]+).*/\1/p' | head -1)"
case "$SWIFT_VERSION" in
  6.[1-9]*|[7-9].*) ;;
  *)
    echo "error: Reqlet needs Swift 6.1 or later; found ${SWIFT_VERSION:-unknown}." >&2
    echo "Install Command Line Tools for Xcode 16.3+ with: xcode-select --install" >&2
    exit 1
    ;;
esac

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
# SwiftPM 资源包（品牌 logo）：Bundle.module 会在 .app/Contents/Resources 下查找。
if [ -d "$BIN_DIR/Reqlet_Reqlet.bundle" ]; then
  cp -R "$BIN_DIR/Reqlet_Reqlet.bundle" "$APP/Contents/Resources/"
fi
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
