#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
swift build -c release
mkdir -p build/Yobo.app/Contents/MacOS build/Yobo.app/Contents/Resources
cp .build/release/Yobo build/Yobo.app/Contents/MacOS/Yobo
cp Resources/Info.plist build/Yobo.app/Contents/Info.plist
if [[ -f Resources/AppIcon.icns ]]; then
    cp Resources/AppIcon.icns build/Yobo.app/Contents/Resources/AppIcon.icns
fi
codesign --force --sign - --identifier dev.aodjo.Yobo build/Yobo.app
print "Built: ${PWD}/build/Yobo.app"
