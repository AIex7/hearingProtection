#!/bin/bash
set -euo pipefail

APP_NAME="HearingProtection"
BUILD_DIR="build"
APP_BUNDLE="${BUILD_DIR}/${APP_NAME}.app"
CONTENTS_DIR="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"

rm -rf "${APP_BUNDLE}"
mkdir -p "${MACOS_DIR}"

swiftc -O \
    -module-cache-path /tmp/hearingprotection-module-cache \
    -framework AppKit \
    -framework AudioToolbox \
    -framework CoreAudio \
    Sources/main.swift \
    -o "${MACOS_DIR}/${APP_NAME}"

cp Info.plist "${CONTENTS_DIR}/Info.plist"
codesign --force --sign - "${APP_BUNDLE}" >/dev/null 2>&1 || true

echo "Built ${APP_BUNDLE}"
