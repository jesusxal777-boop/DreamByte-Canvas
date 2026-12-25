# DreamByte Canvas

A native digital art studio concept from **DreamByte Studios** for iPadOS and iOS.

DreamByte Canvas is an original application. It is not affiliated with Procreate; the references are used to understand familiar creative-app workflows while building a distinct DreamByte identity.

## MVP 0.1

### Gallery
- Responsive artwork grid with project names and pixel dimensions.
- Select projects and perform Stack, Preview, Share, Duplicate and Delete actions.
- Import images from Files.
- New canvas presets: Screen Size, Square, 4K, A4, Photo, Paper and custom canvas sizes.
- Configurable Classic, Hybrid and Liquid Glass-inspired appearance.

### Drawing editor
- Canvas drawing with touch and Apple Pencil-compatible pointer input.
- Brush, smudge (UI placeholder) and eraser tools.
- Brush size and opacity controls.
- Color picker, undo and redo.
- Layers panel (initial UI scaffold).
- PNG, JPEG and PDF export. TIFF currently uses a PNG data fallback and will be replaced with a proper TIFF encoder.

## Build

The Xcode project is generated with XcodeGen:

```sh
brew install xcodegen
xcodegen generate
open DreamByteCanvas.xcodeproj
```

GitHub Actions builds the iOS Simulator target.

## Compatibility

- Minimum deployment target: iOS/iPadOS 18.0.
- UI is adaptive for iPad; the first MVP is optimized for landscape canvas editing.
- Liquid Glass is an appearance option using system materials, with a safe fallback on earlier releases.
- The workflow verifies a simulator build, not installation or runtime behavior on every OS version.

## Roadmap

1. Persistent native project format and thumbnail rendering.
2. Real layer compositing and blend modes.
3. Pressure-aware PencilKit/Metal brush engine.
4. Brush library, stabilization and custom brush settings.
5. Proper PSD/TIFF and animated export pipelines.
6. DreamByte Motion interoperability.

## License

No open-source license has been selected yet. All rights remain with DreamByte Studios until a license is added.
