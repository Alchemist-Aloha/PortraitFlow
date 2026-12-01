/// Physical photo layouts and print-ready renderers.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// A size stored in millimeters, independent of layout and output resolution.
class PhysicalSize {
  const PhysicalSize(this.widthMm, this.heightMm)
    : assert(widthMm > 0 && heightMm > 0);

  factory PhysicalSize.fromInches(double width, double height) =>
      PhysicalSize(width * 25.4, height * 25.4);

  final double widthMm;
  final double heightMm;
  static const photo4x6 = PhysicalSize(101.6, 152.4);
  static const photo5x7 = PhysicalSize(127, 177.8);
  static const photo3r = PhysicalSize(89, 127);
  static const a4 = PhysicalSize(210, 297);
  static const a5 = PhysicalSize(148, 210);
  static const usLetter = PhysicalSize(215.9, 279.4);

  int widthPx(int dpi) => mmToPixels(widthMm, dpi);
  int heightPx(int dpi) => mmToPixels(heightMm, dpi);
  double get widthPt => mmToPoints(widthMm);
  double get heightPt => mmToPoints(heightMm);
  PhysicalSize get rotated => PhysicalSize(heightMm, widthMm);
}

int mmToPixels(double millimeters, int dpi) =>
    (millimeters / 25.4 * dpi).round();
double mmToPoints(double millimeters) => millimeters / 25.4 * 72;

/// Top-left placement in physical coordinates, before output rounding.
class SheetPlacement {
  const SheetPlacement({
    required this.xMm,
    required this.yMm,
    required this.widthMm,
    required this.heightMm,
    required this.isRotated90,
  });

  final double xMm, yMm, widthMm, heightMm;
  final bool isRotated90;
}

/// A trim line, entirely outside the adjacent photographs.
class CutMarkSegment {
  const CutMarkSegment(this.x1Mm, this.y1Mm, this.x2Mm, this.y2Mm);
  final double x1Mm, y1Mm, x2Mm, y2Mm;
}

enum SheetOrientation { auto, portrait, landscape }

class SheetLayoutPlan {
  const SheetLayoutPlan({
    required this.sheetSize,
    required this.placements,
    required this.cutMarks,
  });
  final PhysicalSize sheetSize;
  final List<SheetPlacement> placements;
  final List<CutMarkSegment> cutMarks;
  int get copyCount => placements.length;
}

/// Maximizes same-orientation grid capacity, preferring portrait and unrotated
/// photos on ties. A partial last row is centered independently.
abstract final class PrintSheetSolver {
  static SheetLayoutPlan solve({
    required PhysicalSize paperSize,
    required PhysicalSize itemSize,
    double safeMarginMm = 3,
    double gutterMm = 2,
    bool allowItemRotation = true,
    bool includeCutMarks = true,
    int? maxCopies,
    SheetOrientation orientation = SheetOrientation.auto,
  }) {
    for (final d in [
      paperSize.widthMm,
      paperSize.heightMm,
      itemSize.widthMm,
      itemSize.heightMm,
    ]) {
      if (!d.isFinite || d <= 0)
        throw ArgumentError('Sizes must be finite and positive.');
    }
    if (!safeMarginMm.isFinite ||
        safeMarginMm < 0 ||
        !gutterMm.isFinite ||
        gutterMm < 0 ||
        (maxCopies != null && maxCopies < 0)) {
      throw ArgumentError(
        'Margins, gutters and maximum copies must be nonnegative.',
      );
    }
    final portrait = paperSize.widthMm <= paperSize.heightMm
        ? paperSize
        : paperSize.rotated;
    final sheets = switch (orientation) {
      SheetOrientation.auto => [portrait, portrait.rotated],
      SheetOrientation.portrait => [portrait],
      SheetOrientation.landscape => [portrait.rotated],
    };
    var sheet = sheets.first;
    var item = itemSize;
    var rotated = false;
    var cols = 0;
    var capacity = 0;
    int fit(double paper, double photo) => math.max(
      0,
      ((paper - 2 * safeMarginMm + gutterMm) / (photo + gutterMm) + 1e-10)
          .floor(),
    );
    for (final candidate in sheets) {
      for (var turn = 0; turn <= (allowItemRotation ? 1 : 0); turn++) {
        final size = turn == 0 ? itemSize : itemSize.rotated;
        final columns = fit(candidate.widthMm, size.widthMm);
        final rows = fit(candidate.heightMm, size.heightMm);
        if (columns * rows <= capacity) continue;
        capacity = columns * rows;
        cols = columns;
        sheet = candidate;
        item = size;
        rotated = turn == 1;
      }
    }
    final count = math.min(capacity, maxCopies ?? capacity);
    final photos = <SheetPlacement>[];
    if (count > 0) {
      final rows = (count + cols - 1) ~/ cols;
      final y =
          (sheet.heightMm - (rows * item.heightMm + (rows - 1) * gutterMm)) / 2;
      for (var row = 0; row < rows; row++) {
        final n = math.min(cols, count - row * cols);
        final x = (sheet.widthMm - (n * item.widthMm + (n - 1) * gutterMm)) / 2;
        for (var col = 0; col < n; col++) {
          photos.add(
            SheetPlacement(
              xMm: x + col * (item.widthMm + gutterMm),
              yMm: y + row * (item.heightMm + gutterMm),
              widthMm: item.widthMm,
              heightMm: item.heightMm,
              isRotated90: rotated,
            ),
          );
        }
      }
    }
    return SheetLayoutPlan(
      sheetSize: sheet,
      placements: List.unmodifiable(photos),
      cutMarks: includeCutMarks
          ? List.unmodifiable(_marks(sheet, photos))
          : const [],
    );
  }

  static Iterable<CutMarkSegment> _marks(
    PhysicalSize sheet,
    List<SheetPlacement> photos,
  ) sync* {
    const offset = 1.0;
    const clearance = 0.08; // Keeps the centered 0.25 pt stroke off the photo.
    for (final p in photos) {
      for (final sx in [-1, 1]) {
        for (final sy in [-1, 1]) {
          final x = sx < 0 ? p.xMm : p.xMm + p.widthMm;
          final y = sy < 0 ? p.yMm : p.yMm + p.heightMm;
          var horizontal = sx < 0 ? x : sheet.widthMm - x;
          var vertical = sy < 0 ? y : sheet.heightMm - y;
          for (final other in photos) {
            if (identical(p, other)) continue;
            final right = other.xMm + other.widthMm;
            final bottom = other.yMm + other.heightMm;
            if (y >= other.yMm - clearance && y <= bottom + clearance) {
              final distance = sx < 0 ? x - right : other.xMm - x;
              if (distance >= -1e-8)
                horizontal = math.min(horizontal, distance / 2);
            }
            if (x >= other.xMm - clearance && x <= right + clearance) {
              final distance = sy < 0 ? y - bottom : other.yMm - y;
              if (distance >= -1e-8)
                vertical = math.min(vertical, distance / 2);
            }
          }
          horizontal = math.min(3, horizontal - clearance);
          vertical = math.min(3, vertical - clearance);
          if (horizontal > offset)
            yield CutMarkSegment(x + sx * offset, y, x + sx * horizontal, y);
          if (vertical > offset)
            yield CutMarkSegment(x, y + sy * offset, x, y + sy * vertical);
        }
      }
    }
  }
}

/// Renders the same layout to pixels and to a physical-size PDF page.
abstract final class PrintSheetRenderer {
  static img.Image raster(Uint8List photoBytes, SheetLayoutPlan plan, int dpi) {
    var photo = img.decodeImage(photoBytes);
    if (photo == null)
      throw const FormatException('Could not decode the portrait.');
    if (plan.placements.firstOrNull?.isRotated90 ?? false) {
      photo = img.copyRotate(photo, angle: 90);
    }
    final sheet = img.Image(
      width: plan.sheetSize.widthPx(dpi),
      height: plan.sheetSize.heightPx(dpi),
      numChannels: 3,
    );
    img.fill(sheet, color: img.ColorRgb8(255, 255, 255));
    int px(double mm) => mmToPixels(mm, dpi);
    for (final p in plan.placements) {
      final x = px(p.xMm), y = px(p.yMm);
      img.compositeImage(
        sheet,
        photo,
        dstX: x,
        dstY: y,
        dstW: px(p.xMm + p.widthMm) - x,
        dstH: px(p.yMm + p.heightMm) - y,
      );
    }
    for (final mark in plan.cutMarks) {
      img.drawLine(
        sheet,
        x1: px(mark.x1Mm),
        y1: px(mark.y1Mm),
        x2: px(mark.x2Mm),
        y2: px(mark.y2Mm),
        color: img.ColorRgb8(158, 158, 158),
        thickness: math.max(1, 0.25 * dpi / 72),
      );
    }
    return sheet;
  }

  /// Writes a PNG with physical resolution metadata.
  static Uint8List png(Uint8List photo, SheetLayoutPlan plan, int dpi) =>
      (img.PngEncoder()
            ..pixelDimensions = img.PngPhysicalPixelDimensions.dpi(dpi))
          .encode(raster(photo, plan, dpi));

  /// Encodes a single photo or sheet with an explicit JFIF pixels-per-inch unit.
  static Uint8List jpeg(
    Uint8List photo,
    SheetLayoutPlan? plan,
    int dpi, {
    int quality = 92,
  }) {
    if (dpi < 1 || dpi > 65535) throw RangeError.range(dpi, 1, 65535, 'dpi');
    final pixels = plan == null
        ? img.decodeImage(photo)
        : raster(photo, plan, dpi);
    if (pixels == null)
      throw const FormatException('Could not decode the portrait.');
    final encoded = img.encodeJpg(pixels, quality: quality);
    // package:image writes JFIF APP0 immediately after the SOI marker.
    if (encoded.length < 18 ||
        encoded[2] != 0xff ||
        encoded[3] != 0xe0 ||
        encoded[6] != 0x4a ||
        encoded[7] != 0x46 ||
        encoded[8] != 0x49 ||
        encoded[9] != 0x46) {
      throw StateError(
        'JPEG encoder no longer writes the expected JFIF header.',
      );
    }
    ByteData.sublistView(encoded)
      ..setUint8(13, 1)
      ..setUint16(14, dpi)
      ..setUint16(16, dpi);
    return encoded;
  }

  static Future<Uint8List> pdf(Uint8List bytes, SheetLayoutPlan plan) async {
    final turned = plan.placements.firstOrNull?.isRotated90 ?? false;
    final photo = pw.MemoryImage(
      turned
          ? img.encodePng(img.copyRotate(img.decodeImage(bytes)!, angle: 90))
          : bytes,
    );
    final document = pw.Document();
    final width = plan.sheetSize.widthPt, height = plan.sheetSize.heightPt;
    document.addPage(
      pw.Page(
        pageFormat: PdfPageFormat(width, height),
        margin: pw.EdgeInsets.zero,
        build: (_) => pw.Stack(
          children: [
            for (final p in plan.placements)
              pw.Positioned(
                left: mmToPoints(p.xMm),
                top: mmToPoints(p.yMm),
                child: pw.Image(
                  photo,
                  width: mmToPoints(p.widthMm),
                  height: mmToPoints(p.heightMm),
                  fit: pw.BoxFit.fill,
                ),
              ),
            pw.CustomPaint(
              size: PdfPoint(width, height),
              painter: (canvas, size) {
                canvas.setStrokeColor(const PdfColor(0.62, 0.62, 0.62));
                canvas.setLineWidth(0.25);
                for (final mark in plan.cutMarks) {
                  canvas.moveTo(
                    mmToPoints(mark.x1Mm),
                    height - mmToPoints(mark.y1Mm),
                  );
                  canvas.lineTo(
                    mmToPoints(mark.x2Mm),
                    height - mmToPoints(mark.y2Mm),
                  );
                }
                canvas.strokePath();
              },
            ),
          ],
        ),
      ),
    );
    return document.save();
  }
}
