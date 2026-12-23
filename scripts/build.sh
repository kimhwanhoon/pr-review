#!/bin/bash
# Test, build and install "PR Review.app" into /Applications (or into $1).
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/config.sh
into="${1:-/Applications}"
mkdir -p "$into"
into="$(cd "$into" && pwd)"
(cd engine && /usr/bin/python3 -B -m unittest -q test_review)
/usr/bin/python3 -B scripts/strings.py
app="$(mktemp -d)/PR Review.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/ko.lproj"
swiftc ${OPTIMIZE--O} -parse-as-library -target arm64-apple-macosx26.0 app/*.swift -o "$app/Contents/MacOS/PRReview"
cp engine/{review.py,texts.json} app/AppIcon.icns "$app/Contents/Resources/"
for texts in app/*.strings; do
  mkdir "$app/Contents/Resources/$(basename "$texts" .strings).lproj"
  cp "$texts" "$app/Contents/Resources/$(basename "$texts" .strings).lproj/Localizable.strings"
done
# The source is Korean, so Korean is every key itself. Written out, or a Korean Mac would get the development language: English.
sed -E 's/^("([^"\\]|\\.)*") = .*/\1 = \1;/' app/en.strings > "$app/Contents/Resources/ko.lproj/Localizable.strings"
cat > "$app/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>CFBundleExecutable</key><string>PRReview</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundleIdentifier</key><string>${BUNDLE_ID:-io.github.kimhwanhoon.pr-review}</string>
<key>CFBundleName</key><string>PR Review</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>${VERSION:-$version}</string>
<key>PRReviewUpdates</key><string>$updates</string>
<key>LSApplicationCategoryType</key><string>public.app-category.developer-tools</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
P
codesign --force -s - "$app" 2>/dev/null  # no Apple Developer ID: opens where it was built or fetched with gh, not from a browser download
rm -rf "$into/PR Review.app"
mv "$app" "$into/"
echo "installed: $into/PR Review.app"
