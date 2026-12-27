#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
app=build/EncoBar.app
keychain="$HOME/Library/Keychains/login.keychain-db"
identity="$(/usr/bin/security find-certificate -c 'EncoBar Local Code Signing' -Z "$keychain" 2>/dev/null | awk '/^SHA-1 hash:/ {print $3}' || true)"
if [[ ! "$identity" =~ ^[0-9A-Fa-f]{40}$ ]]; then
    echo "Missing EncoBar signing identity. Restore the original identity, or run ./setup-signing.sh for a new Mac." >&2
    exit 1
fi
installed="$HOME/Applications/EncoBar.app"
requirement="identifier \"local.encobar.x3\" and certificate leaf = H\"$identity\""
if [[ -d "$installed" ]] && ! codesign -dv "$installed" 2>&1 | grep '^Signature=adhoc' >/dev/null; then
    codesign --verify --strict -R="$requirement" "$installed" || {
        echo "Installed identity differs. Update stopped to preserve authorization." >&2
        exit 1
    }
fi
mkdir -p "$app/Contents/"{MacOS,Resources}
cp Assets/white.png Assets/black.png Assets/Sources.txt BudsDeck-LICENSE.txt "$app/Contents/Resources/"
if [[ Assets/white.png -nt build/AppIcon.icns || Assets/black.png -nt build/AppIcon.icns || ! -e build/AppIcon.icns || Settings.swift -nt build/AppIcon.icns || Icon.swift -nt build/AppIcon.icns ]]; then
    mkdir -p build/AppIcon.iconset
    swiftc -parse-as-library Link.swift Panel.swift Settings.swift Icon.swift -o build/make-icon
    build/make-icon
    for size in 16 32 128 256 512; do
        sips -z "$size" "$size" build/icon.png --out "build/AppIcon.iconset/icon_${size}x${size}.png" >/dev/null
        sips -z "$((size*2))" "$((size*2))" build/icon.png --out "build/AppIcon.iconset/icon_${size}x${size}@2x.png" >/dev/null
    done
    iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns
fi
cp build/AppIcon.icns "$app/Contents/Resources/"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.encobar.x3</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundleName</key><string>EncoBar</string>
<key>CFBundleExecutable</key><string>EncoBar</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.5.1</string>
<key>CFBundleVersion</key><string>9</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>LSUIElement</key><true/>
<key>NSBluetoothAlwaysUsageDescription</key><string>通过蓝牙读取 OPPO Enco X3 电量和状态，并按你的操作切换听音模式。</string>
</dict></plist>
PLIST
swiftc -swift-version 5 -target arm64-apple-macos26.0 Link.swift Panel.swift Settings.swift main.swift -o "$app/Contents/MacOS/EncoBar"
codesign --force --sign "$identity" --timestamp=none -r="designated => $requirement" "$app"
codesign --verify --strict -R="$requirement" "$app"
"$app/Contents/MacOS/EncoBar" --test
