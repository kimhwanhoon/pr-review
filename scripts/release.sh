#!/bin/bash
# Publish the version in config.sh as a release: installed apps offer it as an update within a day.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/config.sh
version="${VERSION:-$version}"
[ -n "$updates" ] || { echo "set updates=owner/repo in scripts/config.sh first"; exit 1; }
out="$(mktemp -d)"
scripts/build.sh "$out"
ditto -c -k --keepParent "$out/PR Review.app" "$out/PR-Review.zip"
gh release create "v$version" "$out/PR-Review.zip" -R "$updates" --title "PR Review $version" --notes "${1:-}"
