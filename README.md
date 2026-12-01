# PortraitFlow

**Make passport and visa photos at home, without your photos ever leaving your device.**

Pick a document type or common size, import or take a portrait, and frame it for a digital file or an exact-size print sheet. Background replacement is optional; use the original photo when the issuing authority requires it.

**Try it now in your browser:** https://alchemist-aloha.github.io/PortraitFlow/

It runs on Android, iOS, macOS, Windows, Linux and the web.

## What it does

- **Ready-made sizes.** Passport presets for the United States, Canada, the United Kingdom, France, Australia, China, Japan and South Korea, plus a U.S. printed visa preset, common photo sizes and custom formats. See the [official sources and preset dimensions](docs/spec.md#built-in-document-presets).
- **Automatic framing.** Finds the face, turns sideways or upside-down photos the right way up, and lines up the eyes, crown and chin with the guides. You can always fine-tune the crop and rotation yourself.
- **Framing checks.** Estimates head size, crown clearance or eye line where the preset specifies them. Size-only templates don't impose document rules.
- **Background replacement.** Removes the background and replaces it with white, light gray, light blue or a color you pick. Brush tools let you restore or erase areas (around hair, for example), and you can soften hair edges.
- **Brightness adjustment.** Hold to compare with the original at any time.
- **Camera RAW support.** Imports DNG, CR2, CR3, NEF, ARW, RAF and other camera RAW files (not in the web version).
- **Digital photo export.** JPEG or PNG at 300 or 600 DPI, with a JPEG quality slider and a live file-size readout for portals with size limits.
- **Print sheets.** Fit as many copies as possible on 4 × 6 in, 5 × 7 in, 3R, A4, A5, US Letter or a custom paper size, with optional cut marks. Save as PDF or image, or print directly.

## How to use it

1. **Choose the document format** on the home screen.
2. **Import a photo** (or drop one onto the window on desktop), or **take one** with the camera.
3. **Edit:** check the framing guides, adjust the crop, and choose a background.
4. **Export:** save a digital photo, or make a print sheet and print it.

**Printing tip:** always print at **100% / Actual size**. Do not use "Fit to page", or the photo will come out the wrong size.

## Your privacy

Everything happens on your device: face detection, background removal and export. No photo is uploaded anywhere. Your projects stay in the app's local storage until you delete them. In the web version, clearing the site's data also deletes them.

The web version works offline after the first visit. Camera access needs HTTPS, which the hosted version provides.

## Before you submit

PortraitFlow checks framing, not acceptance. Printed, online and child applications can have different rules. Check the issuing authority’s current requirements before editing or submitting; some require an authorized photographer, professional prints, or an unaltered photo. PortraitFlow never alters facial features.

---

## For developers

### Run from source

Requires Flutter 3.44+ and Dart 3.12+.

```sh
cd apps/portrait_flow
flutter pub get
flutter run -d linux   # or android, ios, macos, windows, chrome
```

Platform notes:

- **Linux:** install the GTK, GStreamer (core, app and video) and CUPS development libraries, plus the GStreamer camera plugins.
- **Apple:** macOS 14+ and iOS 16+. Flutter sets up plugin dependencies through Swift Package Manager.
- **Desktop:** saving and printing use the system dialogs. Linux offers Save to Disk instead of a share sheet.

### Web build

CI builds the web version on every push to `main` and deploys it to GitHub Pages. To build and serve it yourself:

```sh
cd apps/portrait_flow
sh tool/build_web.sh
python3 -m http.server 8080 --directory build/web
```

Then open http://localhost:8080, or deploy `build/web` to any HTTPS host. The script compiles the Dart image worker and bundles CanvasKit, ONNX Runtime and all model weights on the same origin.

### Packages

PortraitFlow is built on four packages published alongside it:

- [`print_sheet_composer`](https://pub.dev/packages/print_sheet_composer): millimeter layouts, trim guides, exact-scale PDF and DPI-tagged image output.
- [`biometric_crop_overlay`](https://pub.dev/packages/biometric_crop_overlay): crop controller, gesture viewport, and eye, crown and chin framing guides.
- [`portrait_matte_onnx`](https://pub.dev/packages/portrait_matte_onnx): on-device background removal, compositing and face detection (BlazeFace).
- [`flashraw_dart`](https://pub.dev/packages/flashraw_dart): camera RAW decoding.

Model and runtime licenses and origins are listed in [SOURCES.md](apps/portrait_flow/assets/models/SOURCES.md). The full design is in the [technical specification](docs/spec.md).

### Testing

```sh
cd apps/portrait_flow
flutter analyze
flutter test
```

Set `FLASHRAW_SAMPLE=/path/to/photo.cr3` to also test importing a real RAW file.

**Release check:** print an A4 PDF and a 4 × 6 in JPEG containing a 35 × 45 mm portrait, at Actual Size. Measure each crop with a millimeter ruler: both dimensions must be within ±0.3 mm. Also check the camera and printing on real hardware for each release platform.
