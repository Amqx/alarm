# Alarm

An iOS alarm app that makes you solve a challenge then checks if you're awake a few minutes later.

Requires Xcode 27 and iOS 26.1+ for development and building. No prebuilt binaries are available; build one yourself or use Github Actions to build one.

## System ringtones

To add the ringtones that come with macOS, run this once before building:

    scripts/copy-system-ringtones.py

They belong to Apple, so git ignores them. Don't distribute a build that contains them.

## Tests

    xcodebuild test -project ChallengeAlarm.xcodeproj -scheme ChallengeAlarm \
      -destination 'platform=iOS Simulator,name=iPhone 18 Pro'
