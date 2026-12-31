#!/bin/bash
# Permanent local-only build. The upstream installer manages the official app and cannot be used here.
set -euo pipefail
cd "$(dirname "$0")/.."
export SAYALL_PRIVATE_PLATFORM_MODE=public
work="$PWD/.build/xiaomai-icon"
mkdir -p "$work"
swift build --disable-keychain --product RemoteMic -c release -j 5
bin=$(swift build --disable-keychain -c release --show-bin-path)
mkdir -p "$work/Xiaomai.iconset"
swift scripts/XiaomaiIcon.swift "$work/Xiaomai.iconset"
iconutil -c icns "$work/Xiaomai.iconset" -o "$work/Xiaomai.icns"
app="$PWD/Output/小麦.app"
mkdir -p Output
if [[ -e "$app" ]]; then
    app="$PWD/Output/$(date +%Y%m%d-%H%M%S)/小麦.app"
    mkdir "$(dirname "$app")"
fi
mkdir "$app"
c="$app/Contents"
r="$c/Resources"
mkdir -p "$c/MacOS" "$r"
cp "$bin/RemoteMic" "$c/MacOS/Xiaomai"
cp "$work/Xiaomai.icns" "$r"
for language in zh-Hans en; do
    mkdir "$r/$language.lproj"
    cp "Resources/$language.lproj/Localizable.strings" "$r/$language.lproj/"
done
cp LICENSE.md COPYRIGHT{,.en}.md THIRD_PARTY_NOTICES.md LOGO-LICENSE{,.en}.md Resources/Fonts/OFL.txt "$r/"
sha=unversioned
dirty=true
if [[ -e .git ]] && sha=$(git rev-parse --verify HEAD); then
    if [[ -z "$(git status --porcelain)" ]]; then dirty=false; fi
fi
cat > "$r/Source.txt" <<SOURCE
Xiaomai, modified 2026-12-31 by bugplays (GPL-3.0-only)
https://github.com/bugplays/xiaomai
Commit $sha (dirty=$dirty)
Based on SayAll v2.0.22
https://github.com/HD838A/remote-mic-app/tree/cc567f01ad4f50051e61ae55b81c18e847bbf806
SOURCE
cat > "$c/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.bug.Xiaomai</string>
<key>CFBundleExecutable</key><string>Xiaomai</string>
<key>CFBundleName</key><string>小麦</string>
<key>CFBundleDisplayName</key><string>小麦</string>
<key>CFBundleIconFile</key><string>Xiaomai.icns</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1.0</string>
<key>CFBundleVersion</key><string>$(date +%s)</string>
<key>CFBundleDevelopmentRegion</key><string>zh-Hans</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSPrincipalClass</key><string>NSApplication</string>
<key>NSBluetoothAlwaysUsageDescription</key><string>小麦需要蓝牙连接遥控器并访问已指定的屋内空调。</string>
<key>NSMicrophoneUsageDescription</key><string>小麦使用现有音频设备传递语音输入。</string>
<key>NSHumanReadableCopyright</key><string>基于 SayAll © 2026 SayAll contributors · GPL-3.0-only · 本机修改版</string>
<key>SayAllBuildChannel</key><string>public</string>
<key>source_commit</key><string>$sha</string>
<key>source_dirty</key><$dirty/>
</dict></plist>
PLIST
plutil -lint "$c/Info.plist"
codesign --force --sign - --timestamp=none "$app"
codesign --verify --strict --deep --verbose=2 "$app"
printf '%s\n' "$app"
