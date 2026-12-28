#!/bin/zsh
set -eu
cd -- "$(dirname -- "$0")"
bundle="JM6 PEQ.app"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
clang -O2 -Wall -Wextra -framework CoreFoundation -framework IOKit jm6-peq.c -o jm6-peq
cp jm6-peq "$bundle/Contents/MacOS/jm6-peq"
swiftc -swift-version 5 -O -target "$(uname -m)-apple-macos14.0" \
    -import-objc-header jm6-peq-math.h JM6AudioInfo.swift JM6PEQApp.swift \
    -framework SwiftUI -framework AppKit -framework CoreAudio \
    -o "$bundle/Contents/MacOS/JM6 PEQ"
cat > "$bundle/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>JM6 PEQ</string>
    <key>CFBundleIdentifier</key><string>local.jm6.peq</string>
    <key>CFBundleName</key><string>JM6 PEQ</string>
    <key>CFBundleDisplayName</key><string>JM6 PEQ</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>1.0</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST
codesign --force --sign - "$bundle/Contents/MacOS/jm6-peq"
codesign --force --sign - "$bundle"
codesign --verify --deep --strict "$bundle"
