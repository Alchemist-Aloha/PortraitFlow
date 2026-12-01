import 'dart:ui';

import 'package:biometric_crop_overlay/biometric_crop_overlay.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:portrait_flow/studio.dart';
import 'package:print_sheet_composer/print_sheet_composer.dart';

void main() {
  test(
    'digital export samples the original, at the preview crop and selected DPI',
    () async {
      final source = img.Image(width: 200, height: 200, numChannels: 3);
      for (final p in source) {
        p.setRgb(p.x < 100 ? 240 : 0, p.x >= 100 ? 240 : 0, 0);
      }
      const state = EditSessionState(
        preset: DocumentPreset(
          'custom',
          'Square',
          '',
          Region.custom,
          _square,
          .5,
          .7,
          null,
          null,
          0xff000000,
        ),
        crop: BiometricCropValue(Rect.fromLTWH(50, 0, 50, 50), 0),
        background: 0xffffffff,
        replaceBackground: false,
      );
      final bytes = await renderPortrait((
        bytes: img.encodePng(source),
        proxy: const Size(100, 100),
        matte: null,
        edit: state,
        dpi: 300,
      ));
      final result = img.decodePng(bytes)!;
      expect(result.width, 300);
      expect(result.height, 300);
      expect(result.getPixel(150, 150).g, 240);
      expect(result.getPixel(150, 150).r, 0);
    },
  );
}

const _square = PhysicalSize(25.4, 25.4);
