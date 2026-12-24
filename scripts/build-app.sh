#!/bin/zsh
# Builds Sweep.app (release, Intel + Apple Silicon) into ./dist.
#   --install  also copies it to /Applications
#   --dmg      also makes dist/Sweep.dmg to share, and sends its debug symbols to Sentry
#              (sign in once with: npx -y sentry@4 auth login)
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

# Crash reports show function names only when Sentry has the symbols of that exact build.
# A failed upload never stops the build: the symbols stay in dist/symbols to send later.
upload_symbols() {
  local version symbols target=reveurs-professionnels/sweep-mac
  version=$(plutil -extract CFBundleShortVersionString raw "$APP/Contents/Info.plist")
  symbols=dist/symbols/$version
  if [[ ! -d "${BIN:h}/Sweep.dSYM" ]]; then
    echo "WARNING: no debug symbols found, nothing sent to Sentry" >&2
    return 0
  fi
  rm -rf "$symbols/Sweep.dSYM"
  mkdir -p "$symbols"
  cp -R "${BIN:h}/Sweep.dSYM" "$symbols/"
  if [[ "$(dwarfdump --uuid "$symbols/Sweep.dSYM" | awk '{print $2}' | sort)" != "$(dwarfdump --uuid "$APP/Contents/MacOS/Sweep" | awk '{print $2}' | sort)" ]]; then
    echo "WARNING: the debug symbols do not match this build, nothing sent to Sentry" >&2
    return 0
  fi
  if npx -y sentry@4 debug-file upload "$target" "$symbols" --type dsym --wait=120 </dev/null; then
    echo "Sent the debug symbols of $version to Sentry"
  else
    echo "WARNING: debug symbols not sent to Sentry. To send them later:" >&2
    echo "  npx -y sentry@4 debug-file upload $target $symbols --type dsym" >&2
  fi
}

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
      upload_symbols
      ;;
  esac
done
