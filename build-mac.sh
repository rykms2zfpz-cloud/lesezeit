#!/bin/zsh
# Builds Lesezeit for this Mac and installs it into /Applications.
#   ./build-mac.sh          build + install
#   ./build-mac.sh --no-install   build only (result: build/Release/Lesezeit.app)
set -e
cd "$(dirname "$0")"
xcodebuild -project Lesezeit.xcodeproj -scheme Lesezeit -configuration Release \
  -destination 'generic/platform=macOS' -derivedDataPath build/dd-release \
  CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= PROVISIONING_PROFILE_SPECIFIER= \
  build | grep -E "error:|BUILD" || true
APP=build/dd-release/Build/Products/Release/Lesezeit.app
[[ -d "$APP" ]] || { echo "Build failed"; exit 1; }
mkdir -p build/Release && rm -rf build/Release/Lesezeit.app && cp -R "$APP" build/Release/
if [[ "$1" != "--no-install" ]]; then
  rm -rf /Applications/Lesezeit.app
  cp -R "$APP" /Applications/
  echo "Installed /Applications/Lesezeit.app"
fi
