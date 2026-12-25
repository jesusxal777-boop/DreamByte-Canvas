# DreamByte Canvas

**A professional digital illustration studio for iPadOS.**  
Part of DreamByte Studios.

DreamByte Canvas is an original creative application concept. It is not affiliated with or a reproduction of Procreate.

## MVP status

This repository starts the native SwiftUI MVP for iOS/iPadOS 18+.

### Included in the first demo
- Interactive vector-style drawing surface using touch and Apple Pencil-compatible SwiftUI gestures.
- Brush and eraser tools.
- Adjustable brush size and color palette.
- Undo and redo history.
- PNG export through the system share sheet.
- Three appearance preferences: Classic, Hybrid and Liquid.
- Adaptive iPad layout and a dark DreamByte visual identity.

### Planned next
- Real document/project persistence.
- Multi-layer compositing and layer controls.
- Custom brush engine, pressure curves and brush library.
- Apple Pencil-specific tuning.
- Native Liquid Glass refinement on supported OS releases.
- DreamByte Motion project interoperability.

## Build

Open `DreamByteCanvas.xcodeproj` in Xcode after generating it with XcodeGen:

```sh
brew install xcodegen
xcodegen generate
open DreamByteCanvas.xcodeproj
```

Or build from command line:

```sh
xcodebuild -project DreamByteCanvas.xcodeproj -scheme DreamByteCanvas -sdk iphonesimulator -configuration Debug -destination 'generic/platform=iOS Simulator' build
```

The GitHub Actions workflow generates the Xcode project and builds the iOS Simulator target.

## Compatibility

- Deployment target: iOS/iPadOS 18.0.
- Newer visual treatments are capability-gated.
- The Liquid appearance preference falls back to system materials on older OS versions.
- GitHub Actions builds the baseline target; this does not imply testing on every iOS release through 27.

## License

The source is currently marked as a DreamByte Studios project. A formal open-source license can be selected before external contributions are accepted.
