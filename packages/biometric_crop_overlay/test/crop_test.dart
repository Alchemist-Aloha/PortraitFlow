import 'dart:math' as math;
import 'package:biometric_crop_overlay/biometric_crop_overlay.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('rotated crop never reads beyond the image at drag limits', () {
    final controller = BiometricCropController(
      imageSize: const Size(900, 1600),
      aspectRatio: 35 / 45,
    );
    controller.setRollDegrees(15);
    final r = controller.value.rect;
    controller.value = BiometricCropValue(
      r.shift(const Offset(-1800, 2000)),
      15,
    );
    final crop = controller.value;
    final angle = -crop.rollDegrees * math.pi / 180;
    for (final corner in [
      crop.rect.topLeft,
      crop.rect.topRight,
      crop.rect.bottomLeft,
      crop.rect.bottomRight,
    ]) {
      final d = corner - crop.rect.center;
      final p =
          crop.rect.center +
          Offset(
            d.dx * math.cos(angle) - d.dy * math.sin(angle),
            d.dx * math.sin(angle) + d.dy * math.cos(angle),
          );
      expect(p.dx, inInclusiveRange(-1e-9, 900 + 1e-9));
      expect(p.dy, inInclusiveRange(-1e-9, 1600 + 1e-9));
    }
    expect(crop.rect.width / crop.rect.height, closeTo(35 / 45, 1e-9));
    controller.dispose();
  });

  test('auto fit levels the two eyes and targets measured eye height', () {
    final controller = BiometricCropController(
      imageSize: const Size(1000, 1400),
      aspectRatio: 35 / 45,
    );
    const left = Offset(400, 500), right = Offset(600, 540);
    controller.snapToLandmarks(
      headBounds: const Rect.fromLTRB(310, 370, 690, 750),
      leftEye: left,
      rightEye: right,
      targetHeadRatio: .7,
      targetEyeFromBottom: .65,
    );
    final crop = controller.value;
    expect(crop.project(left).dy, closeTo(crop.project(right).dy, 1e-9));
    expect(
      (crop.rect.bottom - crop.project(left).dy) / crop.rect.height,
      closeTo(.65, 1e-9),
    );
    controller.dispose();
  });
}
