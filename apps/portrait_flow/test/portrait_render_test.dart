import 'dart:io' show File, Platform;
import 'dart:ui';

import 'package:biometric_crop_overlay/biometric_crop_overlay.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:portrait_flow/studio.dart';
import 'package:print_sheet_composer/print_sheet_composer.dart';

void main() {
  test('import passes ordinary images through untouched', () async {
    final png = img.encodePng(img.Image(width: 4, height: 4));
    expect(identical(await importPhoto(png), png), isTrue);
  });

  // Set FLASHRAW_SAMPLE to a camera RAW file to exercise a real import.
  final rawSample = Platform.environment['FLASHRAW_SAMPLE'];
  test(
    'import develops camera RAW files into a full-resolution JPEG',
    () async {
      final jpeg = await importPhoto(File(rawSample!).readAsBytesSync());
      final decoded = img.decodeJpg(jpeg)!;
      expect(decoded.width * decoded.height, greaterThan(1000000));
      final prepared = await preparePhoto(jpeg);
      expect(prepared.sourceSize.width, decoded.width);
    },
    skip: rawSample == null ? 'FLASHRAW_SAMPLE not set' : false,
  );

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

  test(
    'a saved clockwise rotation turns exported pixels, not the page',
    () async {
      final source = img.Image(width: 120, height: 80, numChannels: 3);
      for (final p in source) {
        p.setRgb(p.y < 40 ? 240 : 0, p.y >= 40 ? 240 : 0, 0);
      }
      final controller = BiometricCropController(
        imageSize: const Size(120, 80),
        aspectRatio: 1,
      )..setRollDegrees(90);
      addTearDown(controller.dispose);
      final edits = EditSessionState(
        preset: presets.first,
        crop: controller.value,
        background: 0xffffffff,
        replaceBackground: false,
      );
      final restored = EditSessionState.fromMap(edits.toMap());
      final bytes = await renderPortrait((
        bytes: img.encodePng(source),
        proxy: const Size(120, 80),
        matte: null,
        edit: restored,
        dpi: 300,
      ));
      final result = img.decodePng(bytes)!;
      expect((result.width, result.height), (600, 600));
      expect(result.getPixel(150, 300).g, 240);
      expect(result.getPixel(450, 300).r, 240);
    },
  );
}

const _square = PhysicalSize(25.4, 25.4);
