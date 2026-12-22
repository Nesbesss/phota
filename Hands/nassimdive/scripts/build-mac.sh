#!/bin/sh
# Builds the native macOS helper. Needs Apple's Command Line Tools (xcode-select --install).
set -eu
cd "$(dirname "$0")"
command -v swiftc >/dev/null || { echo "swiftc not found. Run: xcode-select --install" >&2; exit 1; }
# The installer passes --if-changed to keep a build that is newer than its sources.
if [ "${1:-}" = "--if-changed" ] && [ -x nassimdive-mac ] && [ -z "$(find mac build-mac.sh -newer nassimdive-mac)" ]; then echo "$PWD/nassimdive-mac"; exit 0; fi
swiftc -O -wmo -num-threads "$(sysctl -n hw.ncpu)" -swift-version 5 -target "$(uname -m)-apple-macos14.0" -o nassimdive-mac.tmp mac/*.swift
codesign --force --sign - --identifier dev.nassimdive.helper nassimdive-mac.tmp 2>/dev/null
mv -f nassimdive-mac.tmp nassimdive-mac
echo "$PWD/nassimdive-mac"
