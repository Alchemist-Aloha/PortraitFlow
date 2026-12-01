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
    addTearDown(controller.dispose);
    for (final degrees in [-180.0, -134.2, -90.0, 15.0, 76.4, 180.0]) {
      controller.reset();
      controller.setRollDegrees(degrees);
      final r = controller.value.rect;
      controller.value = BiometricCropValue(
        r.shift(const Offset(-1800, 2000)),
        degrees,
      );
      final crop = controller.value;
      expect(crop.rollDegrees, degrees);
      final angle = -degrees * math.pi / 180;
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
    }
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

  test('auto fit restores upright eye order and head proportion', () {
    for (final (eyes, axis, roll) in const [
      ((Offset(550, 600), Offset(550, 400)), Offset(340, 0), 90.0),
      ((Offset(600, 550), Offset(400, 550)), Offset(0, -340), -180.0),
      ((Offset(450, 400), Offset(450, 600)), Offset(-340, 0), -90.0),
    ]) {
      final controller = BiometricCropController(
        imageSize: const Size(1000, 1000),
        aspectRatio: 35 / 45,
      );
      final (left, right) = eyes;
      controller.snapToLandmarks(
        headBounds: const Rect.fromLTRB(340, 340, 660, 660),
        headAxis: axis,
        leftEye: left,
        rightEye: right,
        targetHeadRatio: .68,
        targetEyeFromBottom: .6,
      );
      final crop = controller.value;
      expect(crop.rollDegrees, closeTo(roll, 1e-9));
      final l = crop.project(left), r = crop.project(right);
      expect(l.dx, lessThan(r.dx));
      expect(l.dy, closeTo(r.dy, 1e-9));
      expect((crop.rect.bottom - l.dy) / crop.rect.height, closeTo(.6, 1e-9));
      expect(crop.rect.height, closeTo(500, 1e-9));
      controller.dispose();
    }
  });
}
