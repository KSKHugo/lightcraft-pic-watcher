#!/bin/bash
# Adds a release to appcast.xml, the feed Sparkle reads (SUFeedURL points to this file on the
# main branch). Called by build_release.sh after notarization; signs the disk image with the
# EdDSA key in the keychain (account "lightcraft-pic-watcher", made once with Sparkle's
# generate_keys). The release notes come from ReleaseNotes/<version>.md (Markdown).
#
#   Scripts/update_appcast.sh <dmg> <version> <build>
#
# Order when publishing: first the GitHub release with the disk image, then push appcast.xml.
# The other way round, apps would find an update whose download does not exist yet.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DMG="$1"
VERSION="$2"
BUILD="$3"
APPCAST="$ROOT/appcast.xml"
NOTES="$ROOT/ReleaseNotes/$VERSION.md"
REPO_URL="https://github.com/KSKHugo/lightcraft-pic-watcher"
SIGN_UPDATE="$HOME/Library/Caches/LightCraftPicWatcher-build/artifacts/sparkle/Sparkle/bin/sign_update"
MIN_SYSTEM="$(/usr/libexec/PlistBuddy -c "Print :LSMinimumSystemVersion" "$ROOT/AppPackaging/Info.plist")"

[ -f "$NOTES" ] || { echo "Missing release notes: $NOTES" >&2; exit 1; }
[ -x "$SIGN_UPDATE" ] || { echo "Sparkle's sign_update not found (swift package resolve first)." >&2; exit 1; }
if grep -q "<sparkle:version>$BUILD</sparkle:version>" "$APPCAST" 2>/dev/null; then
  echo "Build $BUILD is already in appcast.xml." >&2; exit 1
fi

# `sparkle:edSignature="…" length="…"`
SIGNATURE="$("$SIGN_UPDATE" --account lightcraft-pic-watcher "$DMG")"
PUBDATE="$(LC_ALL=C date -u "+%a, %d %b %Y %H:%M:%S +0000")"
FILE="$(basename "$DMG")"

ITEM="$(mktemp)"
trap 'rm -f "$ITEM"' EXIT
{
  echo "    <item>"
  echo "      <title>Version $VERSION</title>"
  echo "      <pubDate>$PUBDATE</pubDate>"
  echo "      <sparkle:version>$BUILD</sparkle:version>"
  echo "      <sparkle:shortVersionString>$VERSION</sparkle:shortVersionString>"
  echo "      <sparkle:minimumSystemVersion>$MIN_SYSTEM</sparkle:minimumSystemVersion>"
  echo "      <sparkle:fullReleaseNotesLink>$REPO_URL/releases/tag/v$VERSION</sparkle:fullReleaseNotesLink>"
  echo "      <description sparkle:format=\"markdown\"><![CDATA["
  cat "$NOTES"
  echo "]]></description>"
  echo "      <enclosure url=\"$REPO_URL/releases/download/v$VERSION/$FILE\" type=\"application/x-apple-diskimage\" $SIGNATURE/>"
  echo "    </item>"
} > "$ITEM"

if [ ! -f "$APPCAST" ]; then
  cat > "$APPCAST" <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>LightCraft Pic Watcher</title>
    <link>$REPO_URL</link>
    <language>de</language>
  </channel>
</rss>
XML
fi

# The newest release goes first: before the first <item>, or before </channel> if there is none.
awk -v itemfile="$ITEM" '
  !done && (/^[[:space:]]*<item>/ || /^[[:space:]]*<\/channel>/) {
    while ((getline line < itemfile) > 0) print line
    done = 1
  }
  { print }
' "$APPCAST" > "$APPCAST.new" && mv "$APPCAST.new" "$APPCAST"
xmllint --noout "$APPCAST"
echo "appcast.xml: added $VERSION (build $BUILD)"
