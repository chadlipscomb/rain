#!/bin/zsh
# Build Rainscreen.saver without Xcode (Command Line Tools only).
# Shaders are compiled at runtime from Shaders.metal, since the CLT have no `metal` compiler.
#   ./build.sh            -> build/Rainscreen.saver
#   ./build.sh install    -> also copy to ~/Library/Screen Savers
set -euo pipefail
cd "${0:A:h}"


# Version, bundle ID and deployment target come from the Xcode project so the two builds stay in sync.
setting() { sed -nE "s/.*\"$1\": \"([^\"]*)\".*/\1/p" rain.xcodeproj/project.xcproj | head -1; }
VERSION=$(setting MARKETING_VERSION)
BUILD=$(setting CURRENT_PROJECT_VERSION)
BUNDLE_ID=$(setting PRODUCT_BUNDLE_IDENTIFIER)
MIN_OS=$(setting MACOSX_DEPLOYMENT_TARGET)
COPYRIGHT=$(setting INFOPLIST_KEY_NSHumanReadableCopyright)
# The name is also the Swift module name: it must differ from the original Rain, or the two
# bundles' classes collide when legacyScreenSaver loads both.
NAME=$(setting PRODUCT_NAME)
PRINCIPAL=$(setting INFOPLIST_KEY_NSPrincipalClass)

OUT=build/$NAME.saver/Contents
rm -rf build
mkdir -p "$OUT/MacOS" "$OUT/Resources"

for arch in arm64 x86_64; do
  swiftc -O -swift-version 5 -target $arch-apple-macos$MIN_OS -module-name $NAME \
    -emit-library -Xlinker -bundle -o build/$NAME-$arch rain/*.swift \
    -framework ScreenSaver -framework Metal -framework QuartzCore -framework AppKit
done
lipo -create build/$NAME-arm64 build/$NAME-x86_64 -output "$OUT/MacOS/$NAME"
rm build/$NAME-arm64 build/$NAME-x86_64

cp rain/Shaders.metal rain/thumbnail.png rain/thumbnail@2x.png "$OUT/Resources/"
# Optional custom street photos (see "Your own street" in README.md).
for f in rain/background*.{jpg,jpeg,heic,png}(N); do cp "$f" "$OUT/Resources/"; done

cat > "$OUT/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleDisplayName</key><string>$NAME</string>
  <key>CFBundleExecutable</key><string>$NAME</string>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleName</key><string>$NAME</string>
  <key>CFBundlePackageType</key><string>BNDL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD</string>
  <key>LSMinimumSystemVersion</key><string>$MIN_OS</string>
  <key>NSHumanReadableCopyright</key><string>$COPYRIGHT</string>
  <key>NSPrincipalClass</key><string>$PRINCIPAL</string>
</dict>
</plist>
PLIST

codesign --force --sign - build/$NAME.saver
echo "Built build/$NAME.saver"

# The same view as a live wallpaper: a small menu bar app (see wallpaper/main.swift).
APP_NAME="$NAME Wallpaper"
APP="build/$APP_NAME.app/Contents"
mkdir -p "$APP/MacOS" "$APP/Resources"
for arch in arm64 x86_64; do
  swiftc -O -swift-version 5 -target $arch-apple-macos$MIN_OS -module-name ${NAME}Wallpaper \
    -o build/wallpaper-$arch rain/*.swift wallpaper/main.swift \
    -framework ScreenSaver -framework Metal -framework QuartzCore -framework AppKit -framework ServiceManagement
done
lipo -create build/wallpaper-arm64 build/wallpaper-x86_64 -output "$APP/MacOS/$APP_NAME"
rm build/wallpaper-arm64 build/wallpaper-x86_64
cp rain/Shaders.metal "$APP/Resources/"
for f in rain/background*.{jpg,jpeg,heic,png}(N); do cp "$f" "$APP/Resources/"; done
cat > "$APP/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleDisplayName</key><string>$APP_NAME</string>
  <key>CFBundleExecutable</key><string>$APP_NAME</string>
  <key>CFBundleIdentifier</key><string>${BUNDLE_ID%.screensaver}.wallpaper</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleName</key><string>$APP_NAME</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD</string>
  <key>LSMinimumSystemVersion</key><string>$MIN_OS</string>
  <key>LSUIElement</key><true/>
  <key>CFBundleURLTypes</key>
  <array><dict>
    <key>CFBundleURLName</key><string>${BUNDLE_ID%.screensaver}.wallpaper</string>
    <key>CFBundleURLSchemes</key><array><string>rainscreen</string></array>
  </dict></array>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSHumanReadableCopyright</key><string>$COPYRIGHT</string>
</dict>
</plist>
PLIST
codesign --force --sign - "build/$APP_NAME.app"
echo "Built build/$APP_NAME.app"

if [[ "${1:-}" == install ]]; then
  rm -rf "$HOME/Library/Screen Savers/$NAME.saver"
  cp -R build/$NAME.saver "$HOME/Library/Screen Savers/"
  echo "Installed to ~/Library/Screen Savers/$NAME.saver"
  # macOS keeps the previous build loaded in its screen saver engine; restart it (it comes back on demand)
  killall legacyScreenSaver 2>/dev/null && echo "Restarted legacyScreenSaver" || true
  echo "Quit and reopen System Settings if it is open."
  mkdir -p "$HOME/Applications"
  rm -rf "$HOME/Applications/$APP_NAME.app"
  cp -R "build/$APP_NAME.app" "$HOME/Applications/"
  # so that rainscreen://options (the screen saver's way to reach the app) finds it before its first launch
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$HOME/Applications/$APP_NAME.app"
  echo "Installed $HOME/Applications/$APP_NAME.app"
fi
