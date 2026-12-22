#!/bin/zsh
# Puts the frog's hands together in a folder: Nassimdive as it is, with the frog's own overlay in place of the original one.
#   build.sh <folder>
set -e
here=${0:A:h}; out=$1; made=$out/scripts/nassimdive-mac
[[ -n "$out" ]] || { echo "usage: build.sh <folder>" >&2; exit 1 }
stamp=$(cat $here/FrogOverlay.swift $here/build.sh $here/nassimdive/scripts/mac/*.swift $here/nassimdive/scripts/*.mjs | shasum | cut -d' ' -f1)
[[ -x $made && "$(cat $out/stamp 2>/dev/null)" == $stamp ]] && exit 0
mkdir -p $out/scripts
work=$(mktemp -d); trap "rm -rf $work" EXIT
cp $here/nassimdive/scripts/mac/*.swift $work/
cp $here/FrogOverlay.swift $work/Overlay.swift
# Three places where the engine has to wait for the frog, or has to know that Phota's windows are its own. If the engine
# changes there, this stops instead of making hands that don't ask.
swap() {
  local file=$work/$1 want=$2 old=$3 new=$4 n
  n=$(grep -cF -- "$old" $file || true)
  [[ $n == $want ]] || { echo "error: Hands: expected $want times \"$old\" in $1, and found $n. Look at it before you update." >&2; exit 1 }
  OLD=$old NEW=$new perl -0pi -e 's/\Q$ENV{OLD}\E/$ENV{NEW}/g' $file
}
swap main.swift 1 'Overlay.begin(op, a)' 'try Overlay.begin(op, a)'
swap Actions.swift 6 'Overlay.target(n.frame, item.name)' 'try Overlay.target(item, n, a, w)'
swap Capture.swift 1 '$0.processID == getpid()' '$0.processID == getpid() || $0.processID == Overlay.phota'
xcrun swiftc -O -wmo -num-threads 8 -swift-version 5 -target arm64-apple-macos15.0 -o $work/nassimdive-mac $work/*.swift
cp $here/nassimdive/scripts/*.mjs $out/scripts/
cp $here/nassimdive/LICENSE $here/nassimdive/VERSION $here/nassimdive/package.json $out/
mv -f $work/nassimdive-mac $made
codesign --force --sign - --identifier app.phota.hands $made 2>/dev/null
echo $stamp > $out/stamp
