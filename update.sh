#!/bin/sh
# Pull the latest 5etools data, rebuild 5eTools and install it everywhere.
# Run while online:  ./update.sh
# (The app can also update its own data from Settings, with no rebuild.)
set -e
cd "$(dirname "$0")"
git -C 5etools-src pull --depth 1 --ff-only
cd Native
xcodegen generate >/dev/null

echo "Building Mac app..."
xcodebuild -project 5etoolsNative.xcodeproj -scheme 5etoolsNative -configuration Release \
  -destination 'platform=macOS' -derivedDataPath build/dd -allowProvisioningUpdates build -quiet
rm -rf ../5eTools.app && cp -R build/dd/Build/Products/Release/5eTools.app ../

echo "Building iOS app..."
xcodebuild -project 5etoolsNative.xcodeproj -scheme 5etoolsNative -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath build/dd -allowProvisioningUpdates build -quiet

# Install on every paired, connected iPhone/iPad (unlock them first).
xcrun devicectl list devices 2>/dev/null | awk '/physical/ && /available/ {for(i=1;i<=NF;i++) if ($i ~ /^0000/) print $i}' |
while read -r udid; do
  echo "Installing on $udid..."
  xcrun devicectl device install app --device "$udid" build/dd/Build/Products/Release-iphoneos/5eTools.app || echo "  failed (is it unlocked?)"
done
echo "Done."
