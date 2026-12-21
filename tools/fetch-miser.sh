#!/bin/sh
# Clone or refresh the Miser checkout used to build the Wasm REPL and ED.
set -eu
dir=${1:-build/miser}
repo=${MISER_REPO:-https://github.com/li-yiyang/miser.git}
branch=${MISER_BRANCH:-jffi}

if [ -d "$dir/.git" ]; then
    git -C "$dir" fetch --depth 1 origin "$branch"
    git -C "$dir" checkout --detach FETCH_HEAD
else
    mkdir -p "$(dirname "$dir")"
    git clone --depth 1 --branch "$branch" "$repo" "$dir"
fi
