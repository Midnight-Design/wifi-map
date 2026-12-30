#!/bin/sh
# Prints the newest installed Xcode, because a phone on a new iOS needs a matching one.
for x in /Applications/Xcode*.app; do
  [ -d "$x/Contents/Developer" ] && echo "$(defaults read "$x/Contents/Info" CFBundleShortVersionString) $x"
done | sort -t. -k1,1n -k2,2n | tail -1 | cut -d' ' -f2-
