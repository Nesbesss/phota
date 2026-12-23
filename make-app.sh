#!/bin/zsh
# Builds Phota.app and puts it in this folder, or in another one:  ./make-app.sh [folder]
# It's signed with your own Apple Development certificate if you have one. PHOTA_SIGN=- leaves your name out of it.
set -e
cd "${0:A:h}"
out=${1:-.}
./get-brain.sh
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
build=${PHOTA_BUILD:-${TMPDIR:-/tmp}/phota-build}
command -v xcodegen >/dev/null && xcodegen generate --quiet
xcodebuild -project Phota.xcodeproj -scheme Phota -configuration Release -derivedDataPath "$build" -quiet build CODE_SIGNING_ALLOWED=NO
who=${PHOTA_SIGN:-$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')}
app="$build/Build/Products/Release/Phota.app"
chain=(${PHOTA_CHAIN:+--keychain} $PHOTA_CHAIN)
seal() { local said; said=$(codesign --force --options runtime --timestamp=none $chain --sign "${who:--}" "$@" 2>&1) || { echo "$said"; return 1 } }
# From the inside out: first the frog's hands, then the app around them.
seal --identifier app.phota.hands "$app/Contents/Resources/Hands/scripts/nassimdive-mac"
seal --entitlements Phota/App/Phota.entitlements "$app"
mkdir -p "$out"
rm -rf "$out/Phota.app"
cp -R "$app" "$out/Phota.app"
codesign --verify --strict "$out/Phota.app" && echo "Phota.app is ready"
