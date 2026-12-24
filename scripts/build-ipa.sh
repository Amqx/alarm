#!/bin/bash
# Build an unsigned Release .ipa at build/ChallengeAlarm-unsigned.ipa.
# It must be re-signed (Sideloadly, AltStore, codesign, ...) before it will install on a device.
set -euo pipefail

cd "$(dirname "$0")/.."

if ! command -v xcbeautify >/dev/null; then
  echo "xcbeautify not found; install it with: brew install xcbeautify" >&2
  exit 1
fi

name=ChallengeAlarm
out="$PWD/build/$name-unsigned.ipa"
work="$PWD/build/ipa"

/bin/rm -rf "$work" "$out"
mkdir -p "$work/Payload"

xcodebuild archive \
  -project "$name.xcodeproj" \
  -scheme "$name" \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  -archivePath "$work/$name.xcarchive" \
  CODE_SIGNING_ALLOWED=NO 2>&1 | xcbeautify

ditto "$work/$name.xcarchive/Products/Applications/$name.app" "$work/Payload/$name.app"
(cd "$work" && zip -qry "$out" Payload)
/bin/rm -rf "$work"

echo "Created $out"
