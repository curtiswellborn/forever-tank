#!/bin/sh
# Development only: fetches ForeverTank's embedded libraries into ./Libs using git (no svn).
# Players don't need this; release zips already include the libraries.
# Usage (from the repo root):  sh scripts/fetch-libs.sh
set -e

root="$(cd "$(dirname "$0")/.." && pwd)"
libs="$root/Libs"
mkdir -p "$libs"

# Same sources as the externals in .pkgmeta.
fetch() {
	rm -rf "$libs/$1"
	git clone --quiet --depth 1 "$2" "$libs/$1"
	rm -rf "$libs/$1/.git"
	echo "  $1"
}

fetch Ace3 https://github.com/WoWUIDev/Ace3.git
echo "Libraries fetched into $libs"
