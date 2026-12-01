/// A physically proportioned portrait crop viewport with biometric guide rails.
library;

import 'dart:math' as math;
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

/// Source-space rectangle sampled after rotating the image about its center.
class BiometricCropValue {
  const BiometricCropValue(this.rect, this.rollDegrees);
  final Rect rect;
  final double rollDegrees;

  /// Maps the unrotated point to its position in the crop's coordinate system.
  Offset project(Offset point) =>
      rect.center + _rotate(point - rect.center, rollDegrees * math.pi / 180);
}

Offset _rotate(Offset point, double theta) {
  final c = math.cos(theta), s = math.sin(theta);
  return Offset(c * point.dx - s * point.dy, s * point.dx + c * point.dy);
}

/// Maintains a crop that cannot expose pixels beyond the rotated source.
class BiometricCropController extends ChangeNotifier {
  BiometricCropController({
    required this.imageSize,
    required double aspectRatio,
  }) : _aspectRatio = aspectRatio {
    _value = _constrain(imageSize.center(Offset.zero), double.infinity, 0);
  }

  final Size imageSize;
  double _aspectRatio;
  double get aspectRatio => _aspectRatio;
  late BiometricCropValue _value;
  BiometricCropValue get value => _value;

  set value(BiometricCropValue next) {
    final bounded = _constrain(
      next.rect.center,
      next.rect.height,
      next.rollDegrees,
    );
    if (bounded.rect == _value.rect &&
        bounded.rollDegrees == _value.rollDegrees)
      return;
    _value = bounded;
    notifyListeners();
  }

  BiometricCropValue _constrain(
    Offset center,
    double targetHeight,
    double roll,
  ) {
    final degrees = roll.clamp(-180.0, 180.0);
    final angle = degrees * math.pi / 180;
    final c = math.cos(angle).abs(), s = math.sin(angle).abs();
    final wFactor = c * _aspectRatio + s;
    final hFactor = s * _aspectRatio + c;
    final maxHeight = math.min(
      imageSize.width / wFactor,
      imageSize.height / hFactor,
    );
    final height = targetHeight.clamp(maxHeight / 12, maxHeight).toDouble();
    final dx = math.min(imageSize.width / 2, height * wFactor / 2);
    final dy = math.min(imageSize.height / 2, height * hFactor / 2);
    return BiometricCropValue(
      Rect.fromCenter(
        center: Offset(
          center.dx.clamp(dx, imageSize.width - dx),
          center.dy.clamp(dy, imageSize.height - dy),
        ),
        width: height * _aspectRatio,
        height: height,
      ),
      degrees,
    );
  }

  void setAspectRatio(double ratio) {
    if (ratio == _aspectRatio) return;
    _aspectRatio = ratio;
    final next = _constrain(
      value.rect.center,
      math.min(value.rect.height, value.rect.width / ratio),
      value.rollDegrees,
    );
    _value = next;
    notifyListeners();
  }

  /// Rotates clockwise by up to half a turn; negative values turn left.
  void setRollDegrees(double degrees) =>
      value = BiometricCropValue(value.rect, degrees);
  void reset() =>
      value = _constrain(imageSize.center(Offset.zero), double.infinity, 0);

  void snapToLandmarks({
    required Rect headBounds,
    required Offset leftEye,
    required Offset rightEye,
    required double targetHeadRatio,
    required double targetEyeFromBottom,
    Offset? headAxis,
  }) {
    if (headBounds.isEmpty || targetHeadRatio <= 0 || leftEye == rightEye)
      return;
    final slope = rightEye - leftEye;
    final angle = -math.atan2(slope.dy, slope.dx);
    final roll = angle * 180 / math.pi;
    final axis = headAxis ?? Offset(0, headBounds.height);
    final height = _rotate(axis, angle).dy / targetHeadRatio;
    if (height <= 0) return;
    final feasible = _constrain(headBounds.center, height, roll).rect.height;
    final eyes = Offset.lerp(leftEye, rightEye, 0.5)!;
    final center =
        eyes -
        _rotate(Offset(0, (0.5 - targetEyeFromBottom) * feasible), -angle);
    value = BiometricCropValue(
      Rect.fromCenter(
        center: center,
        width: feasible * aspectRatio,
        height: feasible,
      ),
      roll,
    );
  }
}

/// Guide dimensions are fractions of the photo height, not the screen height.
class CropGuides {
  const CropGuides({
    required this.headMin,
    required this.headMax,
    this.eyeMinFromBottom,
    this.eyeMaxFromBottom,
  });
  final double headMin, headMax;
  final double? eyeMinFromBottom, eyeMaxFromBottom;
}

/// Shows a cropped, transformed source and accepts pointer, pinch, and key edits.
class BiometricCropOverlay extends StatefulWidget {
  const BiometricCropOverlay({
    super.key,
    required this.controller,
    required this.image,
    required this.guides,
    this.showGuides = true,
    this.highlightedGuide,
    this.onEditStart,
    this.onEditEnd,
    this.onBrushPoint,
    this.onCompare,
  });
  final BiometricCropController controller;
  final ImageProvider image;
  final CropGuides guides;
  final bool showGuides;
  final String? highlightedGuide;
  final VoidCallback? onEditStart, onEditEnd;
  final ValueChanged<Offset>? onBrushPoint;
  final ValueChanged<bool>? onCompare;

  @override
  State<BiometricCropOverlay> createState() => _BiometricCropOverlayState();
}

class _BiometricCropOverlayState extends State<BiometricCropOverlay> {
  final _focus = FocusNode(debugLabel: 'Portrait crop');
  late BiometricCropValue _start;
  late Offset _anchor;

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  Offset _point(Offset local, Size viewport, BiometricCropValue crop) =>
      crop.rect.center +
      _rotate(
        (local - viewport.center(Offset.zero)) *
            (crop.rect.width / viewport.width),
        -crop.rollDegrees * math.pi / 180,
      );

  void _move(Offset anchor, Offset local, Size viewport, double height) {
    final crop = widget.controller.value;
    final angle = -crop.rollDegrees * math.pi / 180;
    final center =
        anchor -
        _rotate(
          (local - viewport.center(Offset.zero)) * (height / viewport.height),
          angle,
        );
    widget.controller.value = BiometricCropValue(
      Rect.fromCenter(
        center: center,
        width: height * widget.controller.aspectRatio,
        height: height,
      ),
      crop.rollDegrees,
    );
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event.logicalKey == LogicalKeyboardKey.space &&
        widget.onCompare != null) {
      widget.onCompare!(event is! KeyUpEvent);
      return KeyEventResult.handled;
    }
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final delta = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowLeft => const Offset(-1, 0),
      LogicalKeyboardKey.arrowRight => const Offset(1, 0),
      LogicalKeyboardKey.arrowUp => const Offset(0, -1),
      LogicalKeyboardKey.arrowDown => const Offset(0, 1),
      _ => null,
    };
    if (delta == null) return KeyEventResult.ignored;
    final old = widget.controller.value;
    widget.onEditStart?.call();
    widget.controller.value = BiometricCropValue(
      old.rect.shift(
        delta * (HardwareKeyboard.instance.isShiftPressed ? 10 : 1),
      ),
      old.rollDegrees,
    );
    widget.onEditEnd?.call();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) => Center(
      child: AspectRatio(
        aspectRatio: widget.controller.aspectRatio,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final viewport = constraints.biggest;
            final crop = widget.controller.value;
            final zoom = viewport.width / crop.rect.width;
            final size = widget.controller.imageSize;
            final center = viewport.center(Offset.zero);
            return Focus(
              focusNode: _focus,
              onKeyEvent: _key,
              child: Semantics(
                label: widget.onBrushPoint == null
                    ? 'Photo crop. Drag to position, pinch or scroll to zoom. Arrow keys nudge the crop.'
                    : 'Alpha touch-up. Drag across the photo to edit the mask.',
                child: ClipRect(
                  child: Listener(
                    onPointerSignal: (event) {
                      if (event is! PointerScrollEvent ||
                          widget.onBrushPoint != null)
                        return;
                      GestureBinding.instance.pointerSignalResolver.register(
                        event,
                        (_) {
                          widget.onEditStart?.call();
                          _move(
                            _point(event.localPosition, viewport, crop),
                            event.localPosition,
                            viewport,
                            crop.rect.height *
                                math.exp(event.scrollDelta.dy / 450),
                          );
                          widget.onEditEnd?.call();
                        },
                      );
                    },
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onScaleStart: (details) {
                        _focus.requestFocus();
                        widget.onEditStart?.call();
                        _start = widget.controller.value;
                        _anchor = _point(
                          details.localFocalPoint,
                          viewport,
                          _start,
                        );
                        widget.onBrushPoint?.call(_anchor);
                      },
                      onScaleUpdate: (details) {
                        if (widget.onBrushPoint case final brush?) {
                          brush(
                            _point(
                              details.localFocalPoint,
                              viewport,
                              widget.controller.value,
                            ),
                          );
                        } else {
                          _move(
                            _anchor,
                            details.localFocalPoint,
                            viewport,
                            _start.rect.height / details.scale,
                          );
                        }
                      },
                      onScaleEnd: (_) => widget.onEditEnd?.call(),
                      child: Stack(
                        fit: StackFit.expand,
                        clipBehavior: Clip.none,
                        children: [
                          Transform.rotate(
                            angle: crop.rollDegrees * math.pi / 180,
                            child: Stack(
                              clipBehavior: Clip.none,
                              children: [
                                Positioned(
                                  left: center.dx - zoom * crop.rect.center.dx,
                                  top: center.dy - zoom * crop.rect.center.dy,
                                  width: size.width * zoom,
                                  height: size.height * zoom,
                                  child: Image(
                                    image: widget.image,
                                    fit: BoxFit.fill,
                                    gaplessPlayback: true,
                                    excludeFromSemantics: true,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (widget.showGuides)
                            IgnorePointer(
                              child: CustomPaint(
                                painter: _GuidePainter(
                                  widget.guides,
                                  widget.highlightedGuide,
                                ),
                              ),
                            ),
                          if (_focus.hasFocus ||
                              widget.highlightedGuide == 'frame')
                            IgnorePointer(
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  border: Border.fromBorderSide(
                                    BorderSide(
                                      color: widget.highlightedGuide == 'frame'
                                          ? const Color(0xFFFFC973)
                                          : const Color(0xFF79C7F1),
                                      width: 2,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    ),
  );
}

class _GuidePainter extends CustomPainter {
  const _GuidePainter(this.guides, this.highlight);
  final CropGuides guides;
  final String? highlight;

  @override
  void paint(Canvas canvas, Size size) {
    const blue = Color(0xFFAFE2FF);
    final shade = Paint()
      ..color = const Color(0x8C162B39)
      ..strokeWidth = 3;
    final ink = Paint()
      ..color = blue
      ..strokeWidth = 1;
    void rail(Offset a, Offset b) {
      for (final paint in [shade, ink]) {
        canvas.drawLine(a, b, paint);
      }
    }

    void band(double top, double bottom, String kind) {
      final low = top.clamp(0.0, 1.0) * size.height;
      final high = bottom.clamp(0.0, 1.0) * size.height;
      final selected = highlight == kind;
      canvas.drawRect(
        Rect.fromLTRB(0, low, size.width, high),
        Paint()
          ..color = selected
              ? const Color(0x66FFC973)
              : const Color(0x2674CFFF),
      );
      rail(Offset(0, low), Offset(size.width, low));
      rail(Offset(0, high), Offset(size.width, high));
    }

    const chin = .88;
    band(chin - guides.headMax, chin - guides.headMin, 'head');
    band(chin - .018, chin + .018, 'head');
    if (guides.eyeMinFromBottom != null && guides.eyeMaxFromBottom != null) {
      band(1 - guides.eyeMaxFromBottom!, 1 - guides.eyeMinFromBottom!, 'eyes');
    }
    for (double y = 0; y < size.height; y += 10) {
      rail(
        Offset(size.width / 2, y),
        Offset(size.width / 2, math.min(y + 5, size.height)),
      );
    }
  }

  @override
  bool shouldRepaint(_GuidePainter old) =>
      old.guides != guides || old.highlight != highlight;
}
