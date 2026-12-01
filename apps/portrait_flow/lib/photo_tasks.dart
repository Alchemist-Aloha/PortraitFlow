import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flashraw_dart/flashraw_dart.dart';
import 'package:image/image.dart' as img;
import 'package:portrait_matte_onnx/portrait_pixels.dart';
import 'package:print_sheet_composer/print_sheet_composer.dart';

/// Pure Dart task entrypoint used by native isolates and the Web Worker.
Future<List<Object?>> dispatchPhotoTask((String, List<Object?>) input) async {
  final (task, args) = input;
  return switch (task) {
    'raw' => [_developRaw(args.single as Uint8List)],
    'prepare' => _prepare(args.single as Uint8List),
    'thumbnail' => [_thumbnail(args.single as Uint8List)],
    'render' => [_render(args)],
    'frame' => _frame(args),
    'export' => [await _output(args)],
    _ => runMattingPixels(input),
  };
}

img.Image _decode(Uint8List bytes) {
  final image = img.decodeImage(bytes);
  if (image == null) {
    throw const FormatException(
      'Choose a readable JPEG, PNG, WebP, or GIF photo.',
    );
  }
  return image.exif.imageIfd.hasOrientation &&
          image.exif.imageIfd.orientation != 1
      ? img.bakeOrientation(image)
      : image;
}

Uint8List _developRaw(Uint8List bytes) {
  final raw = decodeRaw(bytes);
  return img.encodeJpg(
    img.Image.fromBytes(
      width: raw.width,
      height: raw.height,
      bytes: raw.rgba.buffer,
      numChannels: 4,
    ),
    quality: 95,
  );
}

List<Object?> _prepare(Uint8List bytes) {
  final source = _decode(bytes);
  final proxy = math.max(source.width, source.height) <= 1600
      ? source
      : img.copyResize(
          source,
          width: source.width >= source.height ? 1600 : null,
          height: source.width < source.height ? 1600 : null,
          interpolation: img.Interpolation.average,
        );
  // The display proxy and exported JPEGs must not retain source EXIF/GPS data.
  proxy.exif.clear();
  return [
    img.encodeJpg(proxy, quality: 93),
    proxy.width,
    proxy.height,
    source.width,
    source.height,
  ];
}

Uint8List _thumbnail(Uint8List bytes) => img.encodeJpg(
  img.copyResize(
    _decode(bytes),
    width: 128,
    interpolation: img.Interpolation.average,
  ),
  quality: 78,
);

Uint8List _render(List<Object?> args) {
  final [
    bytes,
    proxyWidth,
    proxyHeight,
    mask,
    crop,
    background,
    softness,
    spill,
    brightness,
    strokes,
  ] = args;
  final source = _decode(bytes as Uint8List);
  final MatteResult? matte;
  if (mask is List) {
    final [alpha, width, height] = mask;
    matte = MatteResult(
      width: width as int,
      height: height as int,
      alphaChannel: alpha as Uint8List,
      inferenceTime: Duration.zero,
    );
  } else {
    matte = null;
  }
  final paint = strokes as List;
  final alpha = matte == null || paint.isEmpty
      ? matte?.alphaChannel
      : _paintMask(matte, paint);
  final int width, height, dpi;
  final double cx, cy, cw, ch, angle;
  if (crop is List) {
    width = crop[0] as int;
    height = crop[1] as int;
    dpi = crop[2] as int;
    cx = (crop[3] as num).toDouble();
    cy = (crop[4] as num).toDouble();
    cw = (crop[5] as num).toDouble();
    ch = (crop[6] as num).toDouble();
    angle = -(crop[7] as num) * math.pi / 180;
  } else {
    width = source.width;
    height = source.height;
    dpi = 0;
    cx = cy = cw = ch = angle = 0;
  }
  final out = img.Image(width: width, height: height, numChannels: 3);
  final s = math.sin(angle), c = math.cos(angle);
  final scaleX = source.width / (proxyWidth as num),
      scaleY = source.height / (proxyHeight as num);
  final bg = background as int,
      edge = (softness as num).toDouble(),
      decontaminate = (spill as num).toDouble();
  final light = (brightness as num).toDouble();
  for (final p in out) {
    final double x, y;
    if (dpi == 0) {
      x = p.x.toDouble();
      y = p.y.toDouble();
    } else {
      final dx = ((p.x + .5) / width - .5) * cw;
      final dy = ((p.y + .5) / height - .5) * ch;
      x = (cx + c * dx - s * dy) * scaleX - .5;
      y = (cy + s * dx + c * dy) * scaleY - .5;
    }
    final (r, g, b) = samplePortrait(
      source,
      x,
      y,
      alpha: alpha,
      alphaWidth: matte?.width ?? 0,
      alphaHeight: matte?.height ?? 0,
      background: bg,
      spill: decontaminate,
      feather: edge,
      brightness: light,
    );
    p.setRgb(r, g, b);
  }
  if (dpi == 0) return img.encodeJpg(out, quality: 91);
  return (img.PngEncoder()
        ..pixelDimensions = img.PngPhysicalPixelDimensions.dpi(dpi))
      .encode(out);
}

Uint8List _paintMask(MatteResult matte, List strokes) {
  final mask = Uint8List.fromList(matte.alphaChannel);
  for (final stroke in strokes) {
    final [x, y, radius, restore] = stroke as List;
    final cx = x as num, cy = y as num, r = radius as num;
    final target = restore as bool ? 255 : 0;
    final x0 = math.max(0, (cx - r).floor()),
        x1 = math.min(matte.width - 1, (cx + r).ceil());
    final y0 = math.max(0, (cy - r).floor()),
        y1 = math.min(matte.height - 1, (cy + r).ceil());
    for (var y = y0; y <= y1; y++) {
      for (var x = x0; x <= x1; x++) {
        final dx = x - cx, dy = y - cy;
        final opacity = ((1 - math.sqrt(dx * dx + dy * dy) / r) * 3).clamp(
          0.0,
          1.0,
        );
        final i = y * matte.width + x;
        mask[i] = (mask[i] + (target - mask[i]) * opacity).round();
      }
    }
  }
  return mask;
}

List<Object?> _frame(List<Object?> args) {
  final [rawWidth, rawHeight, layout, rotation, rawPlanes] = args;
  final width = rawWidth as int, height = rawHeight as int;
  final scale = math.min(1.0, 384 / math.max(width, height));
  final raster = img.Image(
    width: math.max(1, (width * scale).round()),
    height: math.max(1, (height * scale).round()),
    numChannels: 3,
  );
  final planes = rawPlanes as List;
  (Uint8List, int, int) read(int n, int fallback) {
    final [bytes, row, step] = planes[n] as List;
    return (bytes as Uint8List, row as int, step as int? ?? fallback);
  }

  if (layout == 'bgra' || layout == 'rgba') {
    final (bytes, row, step) = read(0, 4);
    final red = layout == 'rgba' ? 0 : 2, blue = 2 - red;
    for (final p in raster) {
      final i = (p.y / scale).floor() * row + (p.x / scale).floor() * step;
      p.setRgb(bytes[i + red], bytes[i + 1], bytes[i + blue]);
    }
  } else {
    final (luma, yr, ys) = read(0, 1);
    final (u, ur, us) = read(1, 1);
    final (v, vr, vs) = read(2, 1);
    int channel(double n) => n.round().clamp(0, 255);
    for (final p in raster) {
      final x = (p.x / scale).floor(), y = (p.y / scale).floor();
      final yy = luma[y * yr + x * ys];
      final uu = u[(y ~/ 2) * ur + (x ~/ 2) * us] - 128;
      final vv = v[(y ~/ 2) * vr + (x ~/ 2) * vs] - 128;
      final l = (yy - 16) * 1.164;
      p.setRgb(
        channel(l + 1.596 * vv),
        channel(l - .392 * uu - .813 * vv),
        channel(l + 2.017 * uu),
      );
    }
  }
  final angle = rotation as int;
  final upright = angle == 0 ? raster : img.copyRotate(raster, angle: angle);
  return [img.encodeJpg(upright, quality: 77), upright.height];
}

Future<Uint8List> _output(List<Object?> args) async {
  final [rawPhoto, rawPlan, dpi, quality, format] = args;
  final photo = rawPhoto as Uint8List;
  final SheetLayoutPlan? plan;
  if (rawPlan is List) {
    final [width, height, placements, marks] = rawPlan;
    double n(Object? value) => (value as num).toDouble();
    plan = SheetLayoutPlan(
      sheetSize: PhysicalSize(n(width), n(height)),
      placements: [
        for (final [x, y, w, h, rotated] in (placements as List).cast<List>())
          SheetPlacement(
            xMm: n(x),
            yMm: n(y),
            widthMm: n(w),
            heightMm: n(h),
            isRotated90: rotated as bool,
          ),
      ],
      cutMarks: [
        for (final [x1, y1, x2, y2] in (marks as List).cast<List>())
          CutMarkSegment(n(x1), n(y1), n(x2), n(y2)),
      ],
    );
  } else {
    plan = null;
  }
  return switch (format) {
    'pdf' => PrintSheetRenderer.pdf(photo, plan!),
    'png' =>
      plan == null ? photo : PrintSheetRenderer.png(photo, plan, dpi as int),
    'jpeg' => PrintSheetRenderer.jpeg(
      photo,
      plan,
      dpi as int,
      quality: quality as int,
    ),
    _ => throw ArgumentError.value(format, 'format', 'Unknown export format'),
  };
}
