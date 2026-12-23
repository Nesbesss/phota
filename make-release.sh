#!/bin/zsh
# Builds the Phota that goes on GitHub:  ./make-release.sh [folder]
# It's signed with a key that only exists on the Mac of the one who makes Phota. The app only updates itself to something
# signed with that same key, and macOS keeps the permissions you gave it. Lose the key, and nobody's Phota can update anymore.
set -e
cd "${0:A:h}"
out=${1:-.}
box=${PHOTA_KEY:-$HOME/.phota-release}

if [[ ! -f $box/phota.p12 ]]; then
  echo "There's no key in $box. Making one."
  mkdir -p "$box"; chmod 700 "$box"
  ( umask 077
    work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
    printf '[req]\ndistinguished_name=dn\nx509_extensions=v3\nprompt=no\n[dn]\nCN=Phota\n[v3]\nbasicConstraints=critical,CA:false\nkeyUsage=critical,digitalSignature\nextendedKeyUsage=critical,codeSigning\n' > "$work/c"
    /usr/bin/openssl rand -hex 24 > "$box/password"
    /usr/bin/openssl req -x509 -newkey rsa:3072 -nodes -days 10950 -config "$work/c" -keyout "$work/key" -out "$box/phota.pem" 2>/dev/null
    /usr/bin/openssl pkcs12 -export -inkey "$work/key" -in "$box/phota.pem" -out "$box/phota.p12" -passout file:"$box/password"
  )
fi
key=$(/usr/bin/openssl x509 -in "$box/phota.pem" -noout -fingerprint -sha1 | sed 's/.*=//; s/://g')
grep -q "\"$key\"" Phota/Update/Updater.swift || { echo "Updater.swift has another key in it. This one is $key"; exit 1 }

# The key goes in a keychain of its own, only for as long as this takes.
work=$(mktemp -d); chain="$work/phota.keychain-db"; pass=$(uuidgen)
trap 'security delete-keychain "$chain" 2>/dev/null; rm -rf "$work"' EXIT
security create-keychain -p "$pass" "$chain"; security set-keychain-settings "$chain"; security unlock-keychain -p "$pass" "$chain"
security import "$box/phota.p12" -k "$chain" -P "$(<"$box/password")" -T /usr/bin/codesign >/dev/null
security set-key-partition-list -S apple-tool:,apple: -s -k "$pass" "$chain" >/dev/null

PHOTA_SIGN=$key PHOTA_CHAIN=$chain ./make-app.sh "$work/app"
codesign --verify --strict --deep -R="identifier \"app.phota.mac\" and certificate leaf = H\"$key\"" "$work/app/Phota.app"
mkdir -p "$out"
rm -f "$out/Phota.zip"
ditto -c -k --keepParent "$work/app/Phota.app" "$out/Phota.zip"
version=$(defaults read "$work/app/Phota.app/Contents/Info.plist" CFBundleShortVersionString)
echo "Phota.zip is ready: version $version"
