#!/bin/bash
# Captures a Finder window layout for a DMG as a .DS_Store fixture.
# Usage: capture_dmg_layout.sh <app path> <volume name> <output .DS_Store> [background .tiff]
#
# The volume is HFS+ on purpose: Finder only keeps a background picture on HFS+ (on APFS it
# accepts the setting and never shows it). The .DS_Store points at
# /.background/background.tiff, so make_dmg.sh must ship the picture at that path, on an
# HFS+ volume with the same name.
set -euo pipefail
APP="$1"; VOL="$2"; OUT="$3"; BG="${4:-}"
NAME="$(basename "$APP")"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

mkdir "$WORK/stage"
ditto "$APP" "$WORK/stage/$NAME"
ln -s /Applications "$WORK/stage/Applications"
if [ -n "$BG" ]; then
  mkdir "$WORK/stage/.background"
  cp "$BG" "$WORK/stage/.background/background.tiff"
fi
hdiutil create -quiet -srcfolder "$WORK/stage" -volname "$VOL" -fs HFS+ -format UDRW -size 200m "$WORK/rw.dmg"
hdiutil attach -quiet -noautoopen "$WORK/rw.dmg"
sleep 2
BGLINE=""
[ -n "$BG" ] && BGLINE='set background picture of opts to file ".background:background.tiff"'

osascript >/dev/null <<EOF
tell application "Finder"
  tell disk "$VOL"
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    set opts to the icon view options of container window
    set arrangement of opts to not arranged
    set icon size of opts to 128
    set text size of opts to 13
    $BGLINE
    set position of item "$NAME" of container window to {150, 185}
    set position of item "Applications" of container window to {450, 185}
    set the bounds of container window to {120, 120, 720, 548}
    update without registering applications
    delay 2
    close
  end tell
end tell
EOF
sleep 2
cp "/Volumes/$VOL/.DS_Store" "$OUT"
diskutil image detach "/Volumes/$VOL" >/dev/null 2>&1 || hdiutil detach "/Volumes/$VOL" -force >/dev/null 2>&1
echo "captured $(basename "$OUT") ($(stat -f %z "$OUT") bytes) for $VOL"
