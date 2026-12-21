<div align="center">
    <img src="Docs/Images/icon.png" width="220" alt="Urtext">
    <h1>Urtext</h1>
    Local analytics for your Messages conversations!
</div>

## Highlights

- See who you text most and how that changes over time.
- Find your busiest days, peak hours, and longest streaks.
- Compare reply times and see who texts first.
- See who sends the most messages in each group chat.
- Count words, emoji, and reactions.

## Screenshots

screenshots here

## Installation

Urtext requires **macOS Tahoe 26 or later**. Download the latest version from Releases. [change later]

## Privacy

Your messages are processed locally. Urtext opens the Messages database read-only and never saves message text. [Privacy details](Docs/Privacy.md)

## Developer Documentation

<details>
<summary>View build instructions</summary>

Working on Urtext requires macOS 26+ and Xcode 27+.

```bash
git clone https://github.com/colinvkim/Urtext.git
cd Urtext
open Urtext.xcodeproj
```

Select the Urtext scheme, choose your signing team under Signing & Capabilities, and press ⌘R to build and run.

Run the test suite with swift test or ⌘U in Xcode.
</details>

## Acknowledgements

Special thanks to the [imessage-exporter](https://github.com/ReagentX/imessage-exporter) project for its research into how Apple stores messages!

## License

Urtext is available under the [MIT License](LICENSE).
