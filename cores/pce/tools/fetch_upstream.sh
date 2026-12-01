#!/bin/sh
# fetch_upstream.sh [--verify]
# upstream/ holds unchanged copies. --verify checks them against
# upstream/upstream.sha256. Without it, upstream/pcehero is fetched again from
# GitHub (the other files come from this repository's refs/ and porting/).
set -eu
cd "$(dirname "$0")/../upstream"
if [ "${1:-}" != --verify ]; then
    commit=ac9872436a795dc20c84cc8b15bdc27450543e31
    tmp=$(mktemp -d)
    git clone -q https://github.com/terracide303/PCEHeroTN-Beta.git "$tmp/repo"
    git -C "$tmp/repo" checkout -q $commit
    rm -rf pcehero pcehero-release
    mkdir -p pcehero pcehero-release
    unzip -q "$tmp/repo/PCEHeroTN_RC3_source.zip" -d pcehero
    cp "$tmp/repo/README.md" "$tmp/repo/CHANGES.md" "$tmp/repo/CREDITS.md" pcehero-release/
    cp -R "$tmp/repo/licenses" pcehero-release/
    rm -rf "$tmp"
fi
shasum -a 256 -c upstream.sha256 --quiet
echo "upstream/ matches upstream.sha256"
