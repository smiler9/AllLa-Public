#!/bin/zsh
set -euo pipefail
cd "${0:A:h}"
./prepare.sh
swift build -c release
app="$PWD/.build/All La Public.app"
stage="$(mktemp -d "$PWD/.build/all-la-public.XXXXXX")/All La Public.app"
mkdir -p "$stage/Contents/MacOS" "$stage/Contents/Resources"
cp "$PWD/.build/release/AllLaPublic" "$stage/Contents/MacOS/All La Public"
cp "$PWD/THIRD_PARTY/SwiftTerm-LICENSE.txt" "$stage/Contents/Resources/SwiftTerm-LICENSE.txt"
cat > "$stage/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>CFBundleExecutable</key><string>All La Public</string><key>CFBundleIdentifier</key><string>org.allla.publicbeta</string><key>CFBundleName</key><string>All La Public</string><key>CFBundlePackageType</key><string>APPL</string><key>CFBundleShortVersionString</key><string>0.1.0</string><key>CFBundleVersion</key><string>1</string><key>LSMinimumSystemVersion</key><string>14.0</string></dict></plist>
PLIST
codesign --force --sign - "$stage"
codesign --verify --strict --verbose=2 "$stage"
if [[ -e "$app" ]]; then mv "$app" "$(dirname "$stage")/previous.app"; fi
mv "$stage" "$app"
echo "Built: $app"
