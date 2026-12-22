#!/bin/zsh
# Gets the newest Nassimdive. After this, build Phota again with make-app.sh. If the engine changed in a place where the
# frog has to hold on, the build says so.
set -e
here=${0:A:h}; new=$(mktemp -d); trap "rm -rf $new" EXIT
git clone --quiet --depth 1 https://github.com/Nesbesss/nassimdive.git $new/repo
rm -rf $here/nassimdive; mkdir -p $here/nassimdive
cp -R $new/repo/scripts $new/repo/LICENSE $new/repo/package.json $here/nassimdive/
rm -rf $here/nassimdive/scripts/src $here/nassimdive/scripts/*.ps1(N)
git -C $new/repo rev-parse HEAD > $here/nassimdive/VERSION
echo "The hands are at $(cut -c1-7 $here/nassimdive/VERSION) now."
