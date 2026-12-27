#!/bin/sh
# Sources for the REPL and editor. Keep downloaded archives for rebuilds.
set -eu
mkdir -p build/deps
cd build/deps
if command -v shasum >/dev/null 2>&1; then
    checksum() { shasum -a 256 -c -; }
else
    checksum() { sha256sum -c -; }
fi
fetch() {
    file=$1.tgz
    if [ ! -f "$file" ]; then
        curl -fLsS --retry 2 "$2" -o "$file.tmp"
        mv "$file.tmp" "$file"
    fi
    printf '%s  %s\n' "$3" "$file" | checksum
    tar xzf "$file"
}
fetch_git() {
    dir=$1
    url=$2
    if [ -d "$dir/.git" ]; then
        git -C "$dir" fetch --depth 1 origin HEAD
        git -C "$dir" checkout --detach FETCH_HEAD
        git -C "$dir" reset --hard FETCH_HEAD
    else
        git clone --depth 1 "$url" "$dir"
    fi
    git -C "$dir" clean -fd
}
ql() {
    name=$1-$(echo "$2" | tr -d -)-git
    fetch "$name" "https://beta.quicklisp.org/archive/$1/$2/$name.tgz" "$3"
}
ql acclimation 2024-10-12 d6a78badf0e7b0f5305cd12c04a9a8b48785f0a315973b44d7cf9e65fa9b4943
ql alexandria 2024-10-12 dcdfc5bac229a952358dfe661f0860e8a02480e406d0d95dee4300cdc3d45b31
ql clump 2016-08-25 342f197960fff1aa3c38d15d9d8011c39fd8fe54e44e186d14255e3a79edcfd6
ql utilities.print-items 2022-11-06 4af137e2cd34a48e203502c3b7c95552e54788a6bc7fe118d4674a52f0cfdbdb
ql utilities.print-tree 2022-11-06 770fc0d48fa0b38355ad8e7b81adf8b7057f91aad3d8beb955d16b513ceffc5a
ql concrete-syntax-tree 2025-06-22 8777c13396c3ea24154909b6424beb3043e6a9483f39e4d32b6e161393e5d969
ql flexichain 2020-12-20 4fff2a2235da5361a3c272edab1f7207922d32bc706b8da78eaca1489e0c3b1e
ql spell 2019-03-07 1cda897ca4fae1b8a3ecb8da086b87d2e71e53ab2cceb0fb9444ebeb3a7b4576
fetch trivial-gray-streams https://codeload.github.com/trivial-gray-streams/trivial-gray-streams/tar.gz/257d73ec36958beb7d49eba5567d5409827197b7 b0c05448010e9411b913b8cfca44072ffd6a8b0f05427239e8f0bf4459c7a4b7
fetch trivial-garbage https://codeload.github.com/trivial-garbage/trivial-garbage/tar.gz/f0663f7b0c900ed78ac19f6db306e7c6cac999fd 1aacfca8bb82a6e50f8de03b1fb8c98f4caad1f89af000d4ce8618f90c8253b6

# The editor and its direct dependencies are fetched at their current default-branch revisions.
fetch_git Second-Climacs https://github.com/li-yiyang/Second-Climacs.git
fetch_git text.editing https://codeberg.org/scymtym/text.editing.git
fetch_git text.editor-buffer https://codeberg.org/scymtym/text.editor-buffer.git
fetch_git incrementalist https://github.com/s-expressionists/incrementalist
fetch_git Eclector https://github.com/s-expressionists/Eclector

patch -d trivial-gray-streams-*/ -p1 < ../../tools/trivial-gray-streams.patch
# Miser requires congruent CLOS method lambda lists.
patch -d text.editing -p1 < ../../tools/text.editing.patch

