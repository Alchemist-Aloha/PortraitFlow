import 'dart:async';
import 'dart:math' as math;

import 'package:camera/camera.dart';
import 'package:file_selector/file_selector.dart' show XTypeGroup, openFile;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart' show ImagePicker, ImageSource;
import 'package:material_ui/material_ui.dart';
import 'package:portrait_matte_onnx/portrait_matte_onnx.dart';

import 'photo_worker.dart';
import 'studio.dart';

const opticalMatte = Color(0xff1c1e21);

class CameraScreen extends StatefulWidget {
  const CameraScreen({super.key, required this.preset});
  final DocumentPreset preset;

  @override
  State<CameraScreen> createState() => _CameraScreenState();
}

class _CameraScreenState extends State<CameraScreen>
    with WidgetsBindingObserver {
  List<CameraDescription> _cameras = const [];
  CameraController? _camera;
  BlazeFaceDetector? _detector;
  final _clock = Stopwatch()..start();
  int _lastFrame = -150, _selection = 0, _generation = 0;
  int _timer = 0, _countdown = 0;
  bool _reading = false, _saving = false, _stream = false;
  String? _error;
  PortraitFace? _face;
  double _imageHeight = 0;

  bool get _mobile =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _open();
  }

  Future<void> _open({bool selectFront = true}) async {
    final generation = ++_generation;
    final prior = _camera;
    setState(() {
      _camera = null;
      _error = null;
      _face = null;
      _stream = false;
      _imageHeight = 0;
    });
    if (prior != null) await prior.dispose();
    CameraController? opening;
    try {
      if (_cameras.isEmpty) {
        final cameras = await availableCameras();
        if (!mounted || generation != _generation) return;
        if (cameras.isEmpty) {
          throw CameraException('NoCamera', 'No camera detected.');
        }
        _cameras = cameras;
        if (selectFront) {
          _selection = math.max(
            0,
            _cameras.indexWhere(
              (c) => c.lensDirection == CameraLensDirection.front,
            ),
          );
        }
      }
      opening = CameraController(
        _cameras[_selection],
        ResolutionPreset.high,
        enableAudio: false,
        imageFormatGroup: defaultTargetPlatform == TargetPlatform.android
            ? ImageFormatGroup.yuv420
            : ImageFormatGroup.bgra8888,
      );
      await opening.initialize();
      if (!mounted || generation != _generation) {
        await opening.dispose();
        return;
      }
      final camera = opening;
      setState(() => _camera = camera);
      await _startTracking(camera, generation);
    } catch (error) {
      await opening?.dispose();
      if (!mounted || generation != _generation) return;
      setState(() {
        _camera = null;
        _error =
            error is CameraException &&
                error.code.toLowerCase().contains('access')
            ? 'Camera access is blocked. Allow access in your device or browser settings, or import a photo.'
            : 'No camera is available. Connect a camera or import a photo.';
      });
    }
  }

  Future<void> _startTracking(CameraController camera, int generation) async {
    if (!camera.supportsImageStreaming()) return;
    try {
      await camera.startImageStream(
        (frame) => _analyze(frame, camera, generation),
      );
      if (mounted && generation == _generation) setState(() => _stream = true);
    } catch (_) {
      if (mounted && generation == _generation) setState(() => _stream = false);
    }
  }

  Future<void> _analyze(
    CameraImage image,
    CameraController camera,
    int generation,
  ) async {
    if (!mounted ||
        generation != _generation ||
        _reading ||
        _saving ||
        _clock.elapsedMilliseconds - _lastFrame < 150) {
      return;
    }
    _reading = true;
    _lastFrame = _clock.elapsedMilliseconds;
    try {
      final upright = camera.value.deviceOrientation;
      final orientation = switch (upright) {
        DeviceOrientation.portraitUp => 0,
        DeviceOrientation.landscapeLeft => 90,
        DeviceOrientation.portraitDown => 180,
        DeviceOrientation.landscapeRight => 270,
      };
      final sensor = camera.description.sensorOrientation;
      final angle = !_mobile
          ? 0
          : (sensor +
                    (camera.description.lensDirection ==
                            CameraLensDirection.front
                        ? orientation
                        : -orientation) +
                    360) %
                360;
      final (bytes, height) = await _encodeFrame(image, angle);
      if (!mounted || generation != _generation) return;
      if (bytes == null) {
        setState(() => _stream = false);
        return;
      }
      final detector = _detector ??= BlazeFaceDetector(
        'assets/models/blazeface.onnx',
        pixels: runPhotoTask,
      );
      final face = await detector.detect(bytes);
      if (mounted && generation == _generation) {
        setState(() {
          _face = face;
          _imageHeight = height;
        });
      }
    } catch (_) {
      if (mounted && generation == _generation) setState(() => _stream = false);
    } finally {
      _reading = false;
    }
  }

  Future<void> _take() async {
    final camera = _camera;
    final generation = _generation;
    if (_saving || camera == null) return;
    setState(() {
      _saving = true;
      _countdown = _timer;
    });
    try {
      while (_countdown > 0) {
        await Future<void>.delayed(const Duration(seconds: 1));
        if (!mounted || generation != _generation) return;
        setState(() => _countdown--);
      }
      if (camera.value.isStreamingImages) await camera.stopImageStream();
      final file = await camera.takePicture();
      if (mounted && generation == _generation) context.pop(file);
    } catch (_) {
      if (mounted && generation == _generation) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Could not take the photo. Try again or import an image.',
            ),
          ),
        );
        if (!camera.value.isStreamingImages) {
          await _startTracking(camera, generation);
        }
      }
    } finally {
      if (mounted) {
        setState(() {
          _saving = false;
          _countdown = 0;
        });
      }
    }
  }

  Future<void> _fallback({bool capture = false}) async {
    try {
      final file = _mobile
          ? await ImagePicker().pickImage(
              source: capture ? ImageSource.camera : ImageSource.gallery,
              requestFullMetadata: false,
            )
          : await openFile(
              acceptedTypeGroups: [
                XTypeGroup(
                  label: 'Images',
                  extensions: photoExtensions,
                  mimeTypes: const ['image/jpeg', 'image/png', 'image/webp'],
                ),
              ],
            );
      if (mounted && file != null) context.pop(file);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Could not open the system picker. Check your permissions.',
            ),
          ),
        );
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      final camera = _camera;
      if (camera != null) {
        _generation++;
        setState(() {
          _camera = null;
          _countdown = 0;
        });
        unawaited(camera.dispose());
      }
    } else if (state == AppLifecycleState.resumed &&
        _camera == null &&
        _error == null) {
      _open(selectFront: false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (_camera case final camera?) unawaited(camera.dispose());
    if (_detector case final detector?) unawaited(detector.dispose());
    super.dispose();
  }

  Widget _viewfinder(CameraController camera, DocumentPreset preset) {
    final guide = IgnorePointer(
      child: LayoutBuilder(
        builder: (context, box) => Center(
          child: SizedBox(
            width: math.min(
              box.maxWidth * .84,
              box.maxHeight * .72 * preset.aspectRatio,
            ),
            child: AspectRatio(
              aspectRatio: preset.aspectRatio,
              child: CustomPaint(painter: _CameraGuide(preset)),
            ),
          ),
        ),
      ),
    );
    if (_mobile) return CameraPreview(camera, child: guide);
    return AspectRatio(
      aspectRatio: camera.value.aspectRatio,
      child: Stack(
        fit: StackFit.expand,
        children: [camera.buildPreview(), guide],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final camera = _camera, face = _face, preset = widget.preset;
    final ratio = !_stream || face == null || _imageHeight == 0
        ? null
        : face.bounds.height / _imageHeight;
    final distance = ratio == null
        ? (_stream ? 'Find one face' : 'Manual framing')
        : ratio < .29
        ? 'Move closer'
        : ratio > .59
        ? 'Step back'
        : 'Good';
    final tilt = !_stream || face == null ? null : face.rollDegrees.abs() <= 2;
    final light = !_stream || face == null
        ? null
        : face.lightingImbalance < .16;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Take photo'),
        actions: [
          if (MediaQuery.sizeOf(context).width >= 480)
            Padding(
              padding: const EdgeInsets.only(right: 16),
              child: Center(child: Text(preset.dimensions)),
            ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Expanded(
              child: ColoredBox(
                color: opticalMatte,
                child: LayoutBuilder(
                  builder: (context, box) {
                    if (_error case final message?) {
                      return Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.no_photography_outlined,
                                color: Color(0xffcfdfec),
                                size: 36,
                              ),
                              const SizedBox(height: 14),
                              Text(
                                message,
                                textAlign: TextAlign.center,
                                style: const TextStyle(color: Colors.white),
                              ),
                              const SizedBox(height: 16),
                              Wrap(
                                alignment: WrapAlignment.center,
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  FilledButton.tonal(
                                    onPressed: _open,
                                    child: const Text('Retry camera'),
                                  ),
                                  FilledButton.tonal(
                                    onPressed: _fallback,
                                    child: const Text('Import instead'),
                                  ),
                                  if (_mobile)
                                    FilledButton.tonal(
                                      onPressed: () => _fallback(capture: true),
                                      child: const Text('System camera'),
                                    ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      );
                    }
                    if (camera == null) {
                      return const Center(
                        child: CircularProgressIndicator(
                          semanticsLabel: 'Opening camera',
                        ),
                      );
                    }
                    return Stack(
                      fit: StackFit.expand,
                      children: [
                        Center(child: _viewfinder(camera, preset)),
                        Positioned(
                          left: 10,
                          right: 10,
                          top: 12,
                          child: Wrap(
                            alignment: WrapAlignment.center,
                            spacing: 7,
                            runSpacing: 6,
                            children: [
                              _Readiness(
                                'Distance',
                                distance,
                                ratio == null ? null : distance == 'Good',
                              ),
                              _Readiness(
                                'Head level',
                                tilt == null
                                    ? '—'
                                    : tilt
                                    ? 'Good'
                                    : 'Level eyes',
                                tilt,
                              ),
                              _Readiness(
                                'Lighting',
                                light == null
                                    ? '—'
                                    : light
                                    ? 'Even'
                                    : 'Even out light',
                                light,
                              ),
                            ],
                          ),
                        ),
                        if (_countdown > 0)
                          Center(
                            child: Semantics(
                              liveRegion: true,
                              label: 'Capturing in $_countdown seconds',
                              child: Text(
                                '$_countdown',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 75,
                                  fontWeight: FontWeight.w800,
                                  shadows: [
                                    Shadow(
                                      color: Colors.black,
                                      blurRadius: 9,
                                      offset: Offset(0, 3),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        const Positioned(
                          left: 12,
                          right: 12,
                          bottom: 14,
                          child: Center(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: Color(0xeb191b1e),
                                borderRadius: BorderRadius.all(
                                  Radius.circular(8),
                                ),
                              ),
                              child: Padding(
                                padding: EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 8,
                                ),
                                child: Text(
                                  'Face forward. Align your eyes with the guide.',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(color: Color(0xfff1f4f7)),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
            if (camera != null)
              Padding(
                padding: const EdgeInsets.symmetric(
                  vertical: 12,
                  horizontal: 12,
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    MenuAnchor(
                      builder: (context, anchor, _) => IconButton(
                        tooltip: _timer == 0
                            ? 'Self-timer off'
                            : 'Self-timer $_timer seconds',
                        onPressed: _saving
                            ? null
                            : () => anchor.isOpen
                                  ? anchor.close()
                                  : anchor.open(),
                        icon: Icon(
                          _timer == 0
                              ? Icons.timer_off_outlined
                              : Icons.timer_outlined,
                        ),
                      ),
                      menuChildren: [
                        for (final seconds in [0, 3, 5])
                          MenuItemButton(
                            onPressed: () => setState(() => _timer = seconds),
                            leadingIcon: _timer == seconds
                                ? const Icon(Icons.check)
                                : null,
                            child: Text(
                              seconds == 0 ? 'Off' : '$seconds seconds',
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(width: 16),
                    IconButton.filled(
                      tooltip: 'Take photo',
                      iconSize: 33,
                      padding: const EdgeInsets.all(16),
                      onPressed: _saving ? null : _take,
                      icon: const Icon(Icons.camera_alt_outlined),
                    ),
                    const SizedBox(width: 16),
                    IconButton(
                      tooltip: 'Switch camera',
                      icon: const Icon(Icons.cameraswitch_outlined),
                      onPressed: _saving || _cameras.length < 2
                          ? null
                          : () {
                              _selection = (_selection + 1) % _cameras.length;
                              _open(selectFront: false);
                            },
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _Readiness extends StatelessWidget {
  const _Readiness(this.label, this.description, this.good);
  final String label, description;
  final bool? good;

  @override
  Widget build(BuildContext context) => Semantics(
    label: '$label: $description',
    excludeSemantics: true,
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0xf2191b1e),
        border: Border.all(color: const Color(0xff71777d)),
        borderRadius: BorderRadius.circular(30),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              good == true
                  ? Icons.check
                  : good == false
                  ? Icons.info_outline
                  : Icons.remove,
              size: 14,
              color: good == true
                  ? const Color(0xffa3e5ba)
                  : good == false
                  ? const Color(0xffffd08a)
                  : Colors.white70,
            ),
            const SizedBox(width: 4),
            Text(
              '$label: $description',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 11,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _CameraGuide extends CustomPainter {
  const _CameraGuide(this.preset);
  final DocumentPreset preset;

  @override
  void paint(Canvas canvas, Size size) {
    final ink = Paint()
      ..color = const Color(0xffcff0ff)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    final edge = Paint()
      ..color = const Color(0xb01c1e21)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4;
    final w = size.width, h = size.height;
    final frame = Offset.zero & size;
    canvas.drawRect(frame, edge);
    canvas.drawRect(frame, ink);
    final headRatio = preset.targetHeadRatio;
    if (headRatio == null) return;
    final crown = h * preset.targetCrownFromTop;
    final chin = crown + h * headRatio;
    final top = crown + (chin - crown) * .38;
    final x = w / 2;
    final r = math.min(w * .26, (chin - crown) * .33);
    final contour = Path()
      ..moveTo(x, crown)
      ..cubicTo(x - r, crown, x - r, top, x - r, top)
      ..cubicTo(x - r, chin * .94, x - r * .38, chin, x, chin)
      ..cubicTo(x + r * .38, chin, x + r, chin * .94, x + r, top)
      ..cubicTo(x + r, top, x + r, crown, x, crown)
      ..close()
      ..moveTo(x - r * .55, chin * .98)
      ..quadraticBezierTo(x - r * .55, chin * 1.06, x - r, chin * 1.06)
      ..quadraticBezierTo(w * .12, chin * 1.07, w * .08, h)
      ..moveTo(x + r * .55, chin * .98)
      ..quadraticBezierTo(x + r * .55, chin * 1.06, x + r, chin * 1.06)
      ..quadraticBezierTo(w * .88, chin * 1.07, w * .92, h);
    for (final p in [edge, ink]) {
      canvas.drawPath(contour, p);
    }
    if (preset.eyeMinMm case final min?) {
      final y = h * (1 - (min + preset.eyeMaxMm!) / (2 * preset.size.heightMm));
      for (var dx = 0.0; dx < w; dx += 10) {
        canvas.drawLine(Offset(dx, y), Offset(math.min(dx + 5, w), y), ink);
      }
    }
  }

  @override
  bool shouldRepaint(_CameraGuide oldDelegate) => oldDelegate.preset != preset;
}

Future<(Uint8List?, double)> _encodeFrame(CameraImage image, int angle) async {
  final layout = image.format.raw == 'rgba8888'
      ? 'rgba'
      : switch (image.format.group) {
          ImageFormatGroup.bgra8888 => 'bgra',
          ImageFormatGroup.yuv420 when image.planes.length == 3 => 'yuv',
          _ => null,
        };
  if (layout == null) return (null, 0.0);
  final [encoded, height] = await runPhotoTask('frame', [
    image.width,
    image.height,
    layout,
    angle,
    [
      for (final p in image.planes) [p.bytes, p.bytesPerRow, p.bytesPerPixel],
    ],
  ]);
  return (encoded as Uint8List, (height as num).toDouble());
}
