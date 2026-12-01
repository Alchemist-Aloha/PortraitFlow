# Biometric crop overlay

A Flutter viewport for a fixed-aspect portrait crop. Construct a `BiometricCropController` with the source image dimensions and document ratio, and pass it, an `ImageProvider`, and the document's fractional `CropGuides` to `BiometricCropOverlay`. Pan, pinch, scroll, and arrow keys adjust the crop. Hold Shift to nudge by ten pixels.

The controller returns a crop rectangle in source-image pixels and a clockwise image roll. Render by applying the inverse rotation around the rectangle center when sampling the source. `snapToLandmarks` accepts source-pixel eye coordinates ordered left to right as seen in the image. The guides are visual aids, not document certification.
