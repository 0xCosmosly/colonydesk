#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")"

PRIVATE_FLAG=0
for arg in "$@"; do
    case "${arg}" in
        --private) PRIVATE_FLAG=1 ;;
        -h|--help)
            echo "Usage: ./build_app.sh [--private]"
            echo "  (no flags)  Build the standard build/ColonyDesk.app"
            echo "  --private   Build the separate ad-blocked build-private/ColonyDesk Private.app"
            exit 0
            ;;
        *)
            echo "Unknown option: ${arg}" >&2
            exit 2
            ;;
    esac
done

TARGET_NAME="ColonyDesk"
if [[ "${PRIVATE_FLAG}" == "1" || "${PRIVATE_BUILD:-0}" == "1" ]]; then
    APP_NAME="ColonyDesk Private"
    EXECUTABLE_NAME="ColonyDeskPrivate"
    BUNDLE_ID="local.colonydesk.app.private"
    BUILD_DIR="build-private"
    IS_PRIVATE_BUILD=1
else
    APP_NAME="ColonyDesk"
    EXECUTABLE_NAME="ColonyDesk"
    BUNDLE_ID="local.colonydesk.app"
    BUILD_DIR="build"
    IS_PRIVATE_BUILD=0
fi

APP_BUNDLE="${BUILD_DIR}/${APP_NAME}.app"
CONTENTS="${APP_BUNDLE}/Contents"
MACOS="${CONTENTS}/MacOS"
RESOURCES="${CONTENTS}/Resources"
ENTITLEMENTS="ColonyDesk.entitlements"

echo "Building ${APP_NAME} (release)..."
swift build -c release

BIN_PATH="$(swift build -c release --show-bin-path)/${TARGET_NAME}"

rm -rf "${APP_BUNDLE}"
mkdir -p "${MACOS}" "${RESOURCES}"

cp "${BIN_PATH}" "${MACOS}/${EXECUTABLE_NAME}"

if [[ -f "Resources/AppIcon.icns" ]]; then
    cp "Resources/AppIcon.icns" "${RESOURCES}/AppIcon.icns"
fi

cat > "${CONTENTS}/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>${EXECUTABLE_NAME}</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleDisplayName</key>
    <string>${APP_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>NSMicrophoneUsageDescription</key>
    <string>ColonyDesk uses the microphone for colonist.io voice chat when you enable it.</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSSupportsAutomaticTermination</key>
    <false/>
    <key>NSSupportsSuddenTermination</key>
    <false/>
</dict>
</plist>
EOF

if [[ "${IS_PRIVATE_BUILD}" == "1" ]]; then
    # Read by AdBlocker.isEnabled at runtime; only present in the private build.
    /usr/libexec/PlistBuddy -c "Add :ColonyDeskPrivateBuild bool true" "${CONTENTS}/Info.plist"
fi

echo "Ad-hoc signing ${APP_BUNDLE} with sandbox entitlements..."
codesign --force --deep --entitlements "${ENTITLEMENTS}" --sign - "${APP_BUNDLE}"

# Refresh icon cache metadata so Finder/Dock pick up the new icon
touch "${APP_BUNDLE}"

echo "Built: $(pwd)/${APP_BUNDLE}"
