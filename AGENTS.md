# AGENTS.md

Run all tests:

    swift test

Build the complete app (required to run it, and after changes to `Resources` or the Xcode project; `swift test` already compiles the UI code):

    xcodebuild -project Recount.xcodeproj -scheme Recount \
      -configuration Debug -destination 'platform=macOS' \
      -derivedDataPath build/DerivedData build

For manual UI testing, stop other instances and launch `build/DerivedData/Build/Products/Debug/Recount.app` directly (never target `Recount` or `com.colinkim.Recount`).

Launching the app reads the real Messages database. Don't put its contents in logs, screenshots, or commits.
