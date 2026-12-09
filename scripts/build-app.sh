#!/bin/zsh
# Builds Findit with SwiftPM, assembles build/Findit.app, signs it ad hoc, installs it in
# /Applications (replacing the copy there) and launches it.
#   scripts/build-app.sh               build, sign, install
#   NO_INSTALL=1 scripts/build-app.sh  only build/Findit.app
#   UNIVERSAL=1 ...                    Apple Silicon + Intel binary (scripts/make-dmg.sh uses it)
#
# The bundle id stays local.scova.Scova, so settings, history and window frame carry over.
#
# Icon: Selfmade Utilities/IconKit/Reeder/make-icon.swift -> scripts/make-icns.sh -> Resources/AppIcon.icns.
set -euo pipefail
cd "$(dirname "$0")/.."

if [[ "${UNIVERSAL:-0}" == "1" ]]; then
    swift build -c release --product ScovaApp --triple arm64-apple-macosx15.0
    swift build -c release --product ScovaApp --triple x86_64-apple-macosx15.0
    mkdir -p build
    lipo -create -output build/Findit-bin \
        .build/arm64-apple-macosx/release/ScovaApp \
        .build/x86_64-apple-macosx/release/ScovaApp
    BIN="build/Findit-bin"
else
    swift build -c release --product ScovaApp
    BIN=".build/release/ScovaApp"
fi
APP="build/Findit.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Findit"
cp Resources/Info.plist "$APP/Contents/Info.plist"
[[ -f Resources/AppIcon.icns ]] && cp Resources/AppIcon.icns "$APP/Contents/Resources/"
[[ -f Resources/PrivacyInfo.xcprivacy ]] && cp Resources/PrivacyInfo.xcprivacy "$APP/Contents/Resources/"
codesign --force --sign - --identifier "local.scova.Scova" "$APP"
codesign --verify --strict "$APP"

if [[ "${NO_INSTALL:-0}" != "1" ]]; then
    osascript -e 'tell application id "local.scova.Scova" to quit' 2>/dev/null || true
    for _ in {1..50}; do pgrep -qf "/Applications/(Scova|Findit).app/Contents/MacOS/" || break; sleep 0.1; done
    # The old name goes: one copy only.
    rm -rf "/Applications/Scova.app" "/Applications/Findit.app"
    ditto "$APP" "/Applications/Findit.app"
    open "/Applications/Findit.app"
    echo "Installed and launched /Applications/Findit.app"
else
    echo "Built $PWD/$APP"
fi
