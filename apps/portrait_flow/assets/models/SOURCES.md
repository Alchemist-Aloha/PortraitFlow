# Bundled model weights

- `modnet.onnx`: [MODNet photographic checkpoint](https://huggingface.co/DavG25/modnet-pretrained-models/blob/903cc06311b3b12071edfa1b42b534e4a31c718a/models/modnet_photographic_portrait_matting.onnx), from [ZHKKKe/MODNet](https://github.com/ZHKKKe/MODNet) (Apache-2.0). Converted to FP16 weights while retaining FP32 inputs/outputs using `onnxconverter-common` 1.16.0, with fixed 512 × 512 preprocessing in the app.
- `u2netp.onnx`: [ONNX conversion redistributed by rembg](https://github.com/danielgatis/rembg/releases/download/v0.0.0/u2netp.onnx), from [xuebinqin/U-2-Net](https://github.com/xuebinqin/U-2-Net) (Apache-2.0); original saliency model, used as the lite fallback.
- `blazeface.onnx`: [yakhyo/mediapipe-face-mesh-onnx](https://github.com/yakhyo/mediapipe-face-mesh-onnx/releases/tag/weights), Apache-2.0 conversion of the [MediaPipe BlazeFace short-range detector](https://chuoling.github.io/mediapipe/solutions/face_detection.html).

Web runtime in `web/runtime/`: [ONNX Runtime Web 1.30.0 WASM distribution](https://www.npmjs.com/package/onnxruntime-web/v/1.30.0), MIT. The app never requests assets from the upstream hosts while processing a photo.
