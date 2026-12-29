#!/bin/sh
# build/Scanner.app を作る。Xcode は不要(Command Line Tools のみ)。
set -eu
cd "$(dirname "$0")/.."
# Command Line Tools だけの環境では既定の swiftbuild が動かないため native を使う。
swift build -c release --build-system native --product Scanner
BIN=$(swift build -c release --build-system native --show-bin-path)
APP=build/Scanner.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/Scanner" "$APP/Contents/MacOS/Scanner"
cp scripts/Info.plist "$APP/Contents/Info.plist"
cp -R scripts/en.lproj scripts/ja.lproj "$APP/Contents/Resources/"
[ -f build/AppIcon.icns ] && [ build/AppIcon.icns -nt scripts/make-icon.swift ] || {
    swift scripts/make-icon.swift build/AppIcon.iconset
    iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns
}
cp build/AppIcon.icns "$APP/Contents/Resources/"
codesign --force --sign - "$APP"
echo "作成しました: $APP"
