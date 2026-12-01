import 'dart:convert';
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:print_sheet_composer/print_sheet_composer.dart';
import 'package:test/test.dart';

void main() {
  test(
    'borderless 4×6 fits six 2-inch squares without overlapping trim marks',
    () {
      final plan = PrintSheetSolver.solve(
        paperSize: PhysicalSize.photo4x6,
        itemSize: const PhysicalSize(50.8, 50.8),
        safeMarginMm: 0,
        gutterMm: 0,
      );
      expect(plan.copyCount, 6);
      expect(plan.cutMarks, isEmpty);
      expect(plan.placements.first.xMm, closeTo(0, 1e-8));
      expect(plan.placements.last.yMm + 50.8, closeTo(152.4, 1e-8));
    },
  );

  test('rotation wins and a capped last row is centered independently', () {
    final plan = PrintSheetSolver.solve(
      paperSize: const PhysicalSize(90, 134),
      itemSize: const PhysicalSize(55, 40),
      maxCopies: 3,
      gutterMm: 4,
    );
    expect(plan.copyCount, 3);
    expect(plan.placements.every((p) => p.isRotated90), isTrue);
    expect(plan.placements.map((p) => p.xMm), [3, 47, 25]);
    for (final mark in plan.cutMarks) {
      for (final p in plan.placements) {
        final overlaps = mark.x1Mm == mark.x2Mm
            ? mark.x1Mm >= p.xMm &&
                  mark.x1Mm <= p.xMm + p.widthMm &&
                  [
                    mark.y1Mm,
                    mark.y2Mm,
                  ].any((y) => y >= p.yMm && y <= p.yMm + p.heightMm)
            : mark.y1Mm >= p.yMm &&
                  mark.y1Mm <= p.yMm + p.heightMm &&
                  [
                    mark.x1Mm,
                    mark.x2Mm,
                  ].any((x) => x >= p.xMm && x <= p.xMm + p.widthMm);
        expect(overlaps, isFalse);
      }
    }
  });

  test('raster and PDF encode physical paper size', () async {
    final plan = PrintSheetSolver.solve(
      paperSize: PhysicalSize.photo4x6,
      itemSize: const PhysicalSize(35, 45),
      orientation: SheetOrientation.landscape,
      maxCopies: 1,
    );
    final photo = img.encodePng(
      img.Image(width: 35, height: 45, numChannels: 3),
    );
    final png = img.PngDecoder();
    final meta =
        png.startDecode(PrintSheetRenderer.png(photo, plan, 300))!
            as img.PngInfo;
    expect(meta.width, 1800);
    expect(meta.height, 1200);
    expect(meta.pixelDimensions?.unitSpecifier, 1);
    expect(meta.pixelDimensions?.xPxPerUnit, closeTo(11811, 1));
    final jpg = ByteData.sublistView(PrintSheetRenderer.jpeg(photo, plan, 300));
    expect(jpg.getUint8(13), 1);
    expect(jpg.getUint16(14), 300);
    final pdf = latin1.decode(await PrintSheetRenderer.pdf(photo, plan));
    expect(
      pdf,
      matches(RegExp(r'/MediaBox\s*\[0\s+0\s+432(?:\.0+)?\s+288(?:\.0+)?\]')),
    );
  });
}
