#!/bin/zsh
# Builds Sweep.app (release, Intel + Apple Silicon) into ./dist.
#   --install  also copies it to /Applications
#   --dmg      also makes dist/Sweep.dmg to share
set -euo pipefail
cd "$(dirname "$0")/.."

ARCHS=(--arch arm64 --arch x86_64)
swift build -c release "${ARCHS[@]}"
BIN=$(swift build -c release "${ARCHS[@]}" --show-bin-path)/Sweep
APP=dist/Sweep.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Sweep"
cp -R Resources/*.lproj "$APP/Contents/Resources/"

# Icon
ICONSET=$(mktemp -d)/AppIcon.iconset
mkdir -p "$ICONSET"
swift scripts/make-icon.swift "$ICONSET/icon_512x512@2x.png"
for s in 16 32 128 256 512; do
  sips -z $s $s "$ICONSET/icon_512x512@2x.png" --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
  sips -z $((s*2)) $((s*2)) "$ICONSET/icon_512x512@2x.png" --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Sweep</string>
  <key>CFBundleDisplayName</key><string>Sweep</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleLocalizations</key><array><string>en</string><string>fr</string></array>
  <key>CFBundleIdentifier</key><string>com.sweep.app</string>
  <key>NSLocationWhenInUseUsageDescription</key><string>macOS shares the name of your Wi-Fi network only with apps allowed to use Location. Sweep never reads where you are.</string>
  <key>NSLocationUsageDescription</key><string>macOS shares the name of your Wi-Fi network only with apps allowed to use Location. Sweep never reads where you are.</string>
  <key>NSAppleEventsUsageDescription</key><string>Without Full Disk Access, Sweep asks Finder to empty the Trash when you click Empty Trash.</string>
  <key>NSBluetoothAlwaysUsageDescription</key><string>Sweep reads the battery level of your connected Bluetooth devices to show it in the menu bar panel.</string>
  <key>CFBundleExecutable</key><string>Sweep</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.3.2</string>
  <key>CFBundleVersion</key><string>7</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

codesign --force --deep --sign - "$APP"
echo "Built $APP"

for arg in "$@"; do
  case "$arg" in
    --install)
      rm -rf /Applications/Sweep.app
      cp -R "$APP" /Applications/
      echo "Installed to /Applications/Sweep.app"
      ;;
    --dmg)
      STAGE=$(mktemp -d)
      cp -R "$APP" "$STAGE/"
      ln -s /Applications "$STAGE/Applications"
      rm -f dist/Sweep.dmg
      hdiutil create -volname "Sweep" -srcfolder "$STAGE" -ov -format UDZO dist/Sweep.dmg >/dev/null
      rm -rf "$STAGE"
      echo "Built dist/Sweep.dmg"
      ;;
  esac
done
