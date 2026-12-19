#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
EXEC_NAME="StockPill"
APP_DISPLAY_NAME="StockPill Liquid"
DMG_NAME="StockPill-Liquid"
BUILD_DIR="${ROOT_DIR}/build"
APP_BUNDLE="${BUILD_DIR}/${APP_DISPLAY_NAME}.app"
CONTENTS_DIR="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"
ICON_SRC="${ROOT_DIR}/Resources/AppIcon.icns"
DMG_PATH="${BUILD_DIR}/${DMG_NAME}.dmg"
DMG_STAGE="${BUILD_DIR}/dmg_stage_liquid"

echo "Building ${APP_DISPLAY_NAME} (release)..."
cd "${ROOT_DIR}"
CLANG_MODULE_CACHE_PATH=/tmp/clang-cache SWIFT_MODULE_CACHE_PATH=/tmp/swift-cache swift build --disable-sandbox -c release

BIN_DIR="$(CLANG_MODULE_CACHE_PATH=/tmp/clang-cache SWIFT_MODULE_CACHE_PATH=/tmp/swift-cache swift build --disable-sandbox -c release --show-bin-path)"
BIN_PATH="${BIN_DIR}/${EXEC_NAME}"
RESOURCE_BUNDLE="${BIN_DIR}/StockPill_StockPillCore.bundle"
if [[ ! -f "${BIN_PATH}" ]]; then
    echo "Error: Binary not found at ${BIN_PATH}" >&2
    exit 1
fi

echo "Assembling ${APP_BUNDLE} (preserving existing StockPill.app)..."
rm -rf "${APP_BUNDLE}"
mkdir -p "${MACOS_DIR}" "${RESOURCES_DIR}"

cp "${BIN_PATH}" "${MACOS_DIR}/${EXEC_NAME}"

if [[ -d "${RESOURCE_BUNDLE}" ]]; then
    cp -R "${RESOURCE_BUNDLE}" "${RESOURCES_DIR}/"
fi

if [[ -f "${ICON_SRC}" ]]; then
    cp "${ICON_SRC}" "${RESOURCES_DIR}/AppIcon.icns"
fi

cat > "${CONTENTS_DIR}/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleDisplayName</key>
    <string>StockPill Liquid</string>
    <key>CFBundleExecutable</key>
    <string>StockPill</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.stockpill.liquid</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>StockPill Liquid</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>0.2.0</string>
    <key>CFBundleVersion</key>
    <string>2</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
EOF

SIGN_IDENTITY="${STOCKPILL_SIGN_IDENTITY:-}"
if [[ -z "${SIGN_IDENTITY}" ]]; then
    if security find-identity -v -p codesigning 2>/dev/null | grep -q '"StockPill Local Sign"'; then
        SIGN_IDENTITY="StockPill Local Sign"
    else
        SIGN_IDENTITY="-"
    fi
fi

echo "Signing ${APP_BUNDLE} with identity: ${SIGN_IDENTITY}..."
codesign --force --deep --sign "${SIGN_IDENTITY}" "${APP_BUNDLE}"
echo "Done: ${APP_BUNDLE}"

echo "Creating ${DMG_PATH}..."
rm -rf "${DMG_STAGE}" "${DMG_PATH}"
mkdir -p "${DMG_STAGE}"
cp -R "${APP_BUNDLE}" "${DMG_STAGE}/${APP_DISPLAY_NAME}.app"
ln -s /Applications "${DMG_STAGE}/Applications"

hdiutil create \
    -volname "${APP_DISPLAY_NAME}" \
    -srcfolder "${DMG_STAGE}" \
    -ov \
    -format UDZO \
    "${DMG_PATH}" >/dev/null

rm -rf "${DMG_STAGE}"
echo "Done: ${DMG_PATH}"
