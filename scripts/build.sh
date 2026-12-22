#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
identity_file="$HOME/Library/Application Support/Yobo/signing-identity"
identity="-"
if [[ -f "$identity_file" ]]; then
    identity="$(<"$identity_file")"
    if [[ ! "$identity" =~ ^[[:xdigit:]]{40}$ ]] || ! security find-identity -v -p codesigning | grep -F " $identity " >/dev/null; then
        print -u2 "Yobo signing identity unavailable. Check $identity_file and Keychain Access."
        exit 1
    fi
fi
swift build -c release
mkdir -p build/Yobo.app/Contents/MacOS build/Yobo.app/Contents/Resources
cp .build/release/Yobo build/Yobo.app/Contents/MacOS/Yobo
cp Resources/Info.plist build/Yobo.app/Contents/Info.plist
cp LICENSE build/Yobo.app/Contents/Resources/LICENSE
cp NOTICE build/Yobo.app/Contents/Resources/NOTICE
if [[ -f Resources/AppIcon.icns ]]; then
    cp Resources/AppIcon.icns build/Yobo.app/Contents/Resources/AppIcon.icns
fi
codesign --force --sign "$identity" --identifier dev.aodjo.Yobo build/Yobo.app
codesign --verify --strict build/Yobo.app
print "Built: ${PWD}/build/Yobo.app"
