# EPUB Reader (macOS + iOS)

One SwiftUI codebase (`Sources/`), no third-party dependencies. Needs Xcode 15+ (macOS 14 / iOS 17).

## Run it

**macOS, fastest (no Xcode project):**
```
./build.sh run
```

**Universal macOS download (Intel + Apple silicon):**
```
./build-dmg.sh
```
Creates `dist/EPUBReader-1.0-universal.dmg`. Open the disk image and drag EPUB Reader to Applications. The app supports macOS 14 and later. This build is not Developer ID signed or notarized, so macOS may require confirmation the first time it is opened.

**macOS + iOS in Xcode:**
```
brew install xcodegen
xcodegen            # creates EPUBReader.xcodeproj with EPUBReader-iOS and EPUBReader-macOS
open EPUBReader.xcodeproj
```
Pick a scheme, set your Team under Signing & Capabilities for a real iPhone/Mac build (the simulator works without), and Run.

*Manual alternative:* File ▸ New ▸ Project ▸ Multiplatform App, delete the template Swift files, drag in everything in `Sources/`.

## Features
- Library grid with covers, reading progress, remove via right-click / long-press
- Add books via the + button, drag & drop (macOS), or "Open With" / share from Files
- Chapter contents list, previous/next (← → keys on Mac), tappable internal links
- Font size, Light / Sepia / Dark themes
- Remembers your place in every book

## How it works
`ZipArchive` (Compression framework) reads the EPUB → `EPUBBook` parses `container.xml`, the OPF spine and nav/NCX table of contents → chapters are extracted to the Caches folder and rendered in a `WKWebView` with injected theme CSS.

Not supported yet: DRM-protected books, ZIP64 archives, in-book search, highlights.
