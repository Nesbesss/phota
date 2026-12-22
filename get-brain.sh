#!/bin/zsh
# The frog's brain: the models that look at photos and read questions. They're too big for git, so they come from a
# release of this project, once. Nothing happens if they're already here.
set -e
cd "${0:A:h}"
url=https://github.com/Nesbesss/phota/releases/download/brain-1/brain.zip
sum=03ec81b325bc7167d734827787ba5f7b057a58f07c9d122ea8abb3cbcc6da5d5
[[ -f Phota/Brain/Words.bin && -d Phota/Brain/Eye.mlpackage && -d Phota/Brain/Ear.mlpackage ]] && exit 0
work=$(mktemp -d); trap "rm -rf $work" EXIT
echo "Getting the frog's brain (about 200 MB)"
curl -fL --progress-bar -o $work/brain.zip $url
[[ $(shasum -a 256 $work/brain.zip | cut -d' ' -f1) == $sum ]] || { echo "The download isn't what it should be. Try again." >&2; exit 1 }
ditto -xk $work/brain.zip Phota/Brain
echo "The brain is in"
