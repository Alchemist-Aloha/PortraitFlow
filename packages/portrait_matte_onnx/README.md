# Portrait matte ONNX

On-device alpha matting and BlazeFace landmarks for Flutter. Supply an ONNX asset in your own application and call `initialize` with a `MattingModelSpec`. `extractMatte` returns an 8-bit mask matched to the orientation-normalized source. Use `compositeBackground` to replace the background with a solid color and suppress edge spill. Dispose the engine when it is no longer needed.

```dart
final engine = OnnxPortraitMatteEngine();
try {
  await engine.initialize(MattingModelSpec.modnetPhotographic('assets/models/modnet.onnx'));
  final matte = await engine.extractMatte(photoBytes);
  final png = await engine.compositeBackground(
    sourceImageBytes: photoBytes,
    matte: matte,
    backgroundColor: const Color(0xffffffff),
  );
  await savePng(png);
} finally {
  await engine.dispose();
}
```

Native pixel work uses an isolate. A browser application can supply a `PixelDispatcher` backed by its own Web Worker; the pure Dart `portrait_pixels.dart` library exposes `runMattingPixels`, which the worker calls. The PortraitFlow app includes a working worker entry point and same-origin ONNX setup. Bundle the model and runtime yourself; the package does not download weights.
