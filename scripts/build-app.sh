#!/bin/zsh
# Builds dist/Matchday.app
set -e
cd "$(dirname "$0")/.."
swift build -c release --product Matchday
# Assemble and sign outside the project: macOS tags files in synced folders with
# extra attributes that codesign rejects.
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
app="$work/Matchday.app"
mkdir -p "$app/Contents/MacOS"
cp "$(swift build -c release --show-bin-path)/Matchday" "$app/Contents/MacOS/Matchday"
cat > "$app/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Matchday</string>
<key>CFBundleDisplayName</key><string>Matchday</string>
<key>CFBundleIdentifier</key><string>local.matchday</string>
<key>CFBundleExecutable</key><string>Matchday</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSApplicationCategoryType</key><string>public.app-category.sports</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
P
xattr -cr "$app"
codesign --force --sign - "$app"
rm -rf "dist/Matchday.app"
mkdir -p dist
ditto "$app" "dist/Matchday.app"
echo "Built $PWD/dist/Matchday.app"
