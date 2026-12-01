# PortraitFlow

An offline Flutter studio for passport and visa photos. Choose a document format, import or capture a portrait (camera RAW files such as DNG, CR3, NEF and ARW are supported outside the web build), adjust framing and background, then export a digital JPEG/PNG or an exact-size print sheet. Photos and edits remain in local project storage until you delete the project. Check the issuing authority’s current rules before submission; some do not accept replaced backgrounds.

On import, PortraitFlow checks whether the face is sideways or upside down before auto-cropping. If it cannot identify an upright face, it leaves the crop for you to adjust. In **Crop**, use **Rotation** for any angle from −180° to +180°. The editor preview and exports use the same rotation.

## Run

Use Flutter 3.44+ and Dart 3.12+.

```sh
cd apps/portrait_flow
flutter pub get
flutter run -d linux
```

Linux needs the GTK, GStreamer development libraries (core, app, and video), GStreamer camera plugins, and CUPS development libraries. For macOS use 14+; for iOS use 16+. Flutter configures Apple plugin dependencies via Swift Package Manager. On desktops, saving a file and printing use the OS dialogs; Linux offers Save to Disk instead of a file share sheet.

The web version is live at https://alchemist-aloha.github.io/PortraitFlow/ and is redeployed by CI on every push to `main`. For a self-contained web deployment:

```sh
cd apps/portrait_flow
sh tool/build_web.sh
python3 -m http.server 8080 --directory build/web
```

Open `http://localhost:8080`, or deploy `build/web` to HTTPS. The build script compiles the Dart image worker and bundles CanvasKit, ONNX Runtime, and all model weights on the same origin. Once cached, the app can reopen offline. Clearing site data deletes local projects. Camera access requires a secure context.

## Package dependencies

- [`print_sheet_composer`](https://pub.dev/packages/print_sheet_composer): millimeter layout, trim guides, exact-scale PDF and DPI-tagged raster renderers.
- [`biometric_crop_overlay`](https://pub.dev/packages/biometric_crop_overlay): crop controller, gesture viewport, eye/crown/chin framing rails.
- [`portrait_matte_onnx`](https://pub.dev/packages/portrait_matte_onnx): local model sessions, mask resampling and compositing, BlazeFace.

Model and runtime licenses and origins are listed in [SOURCES.md](apps/portrait_flow/assets/models/SOURCES.md). [Technical specification](docs/spec.md).

## Verification

```sh
cd apps/portrait_flow
flutter analyze
flutter test test/portrait_render_test.dart
```

Release gate: print an A4 PDF and a 4 × 6 inch JPEG with a 35 × 45 mm portrait, at 100% Actual Size. Measure each crop with a millimeter ruler; dimensions must be within ±0.3 mm. Camera and printer behavior must also be checked on each release platform with hardware.
