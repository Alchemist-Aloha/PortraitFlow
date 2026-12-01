import 'dart:ui' show Offset, Rect, Size;

import 'package:biometric_crop_overlay/biometric_crop_overlay.dart';
import 'package:flashraw_dart/flashraw_dart.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_ce_flutter/hive_flutter.dart';
import 'package:portrait_matte_onnx/portrait_matte_onnx.dart';
import 'package:print_sheet_composer/print_sheet_composer.dart';

import 'photo_worker.dart';

enum Region {
  popular('Popular'),
  americas('Americas'),
  europe('Europe'),
  asiaPacific('Asia-Pacific'),
  custom('Custom');

  const Region(this.label);
  final String label;
}

class DocumentPreset {
  const DocumentPreset(
    this.id,
    this.name,
    this.detail,
    this.region,
    this.size,
    this.headMin,
    this.headMax,
    this.eyeMinMm,
    this.eyeMaxMm,
    this.background,
  );
  final String id, name, detail;
  final Region region;
  final PhysicalSize size;
  final double headMin, headMax;
  final double? eyeMinMm, eyeMaxMm;
  final int background;
  String get dimensions => '${mm(size.widthMm)} × ${mm(size.heightMm)} mm';
  String get headRange =>
      '${(headMin * 100).round()}–${(headMax * 100).round()}%';
  String get eyeRange => eyeMinMm == null
      ? 'Not specified'
      : '${mm(eyeMinMm!)}–${mm(eyeMaxMm!)} mm';
  double get aspectRatio => size.widthMm / size.heightMm;
  CropGuides get guides => CropGuides(
    headMin: headMin,
    headMax: headMax,
    eyeMinFromBottom: eyeMinMm == null ? null : eyeMinMm! / size.heightMm,
    eyeMaxFromBottom: eyeMaxMm == null ? null : eyeMaxMm! / size.heightMm,
  );

  Map<String, Object?> toMap() => {
    'id': id,
    'name': name,
    'w': size.widthMm,
    'h': size.heightMm,
    'headMin': headMin,
    'headMax': headMax,
    'eyeMin': eyeMinMm,
    'eyeMax': eyeMaxMm,
    'bg': background,
  };
  static DocumentPreset fromMap(Map value) {
    for (final preset in presets) {
      if (preset.id == value['id']) return preset;
    }
    return DocumentPreset(
      'custom',
      value['name'] as String,
      'Custom document',
      Region.custom,
      PhysicalSize(value['w'] as double, value['h'] as double),
      value['headMin'] as double,
      value['headMax'] as double,
      value['eyeMin'] as double?,
      value['eyeMax'] as double?,
      value['bg'] as int,
    );
  }
}

const presets = [
  DocumentPreset(
    'us',
    'United States',
    'Passport & visa',
    Region.americas,
    PhysicalSize(50.8, 50.8),
    .50,
    .69,
    28.6,
    35,
    0xffffffff,
  ),
  DocumentPreset(
    'eu',
    'EU / Schengen',
    'Includes UK & Australia sizes',
    Region.europe,
    PhysicalSize(35, 45),
    .70,
    .80,
    23,
    35,
    0xffeaeaea,
  ),
  DocumentPreset(
    'ca',
    'Canada',
    'Passport',
    Region.americas,
    PhysicalSize(50, 70),
    .44,
    .51,
    30,
    40,
    0xffffffff,
  ),
  DocumentPreset(
    'cn',
    'China',
    'Passport & visa',
    Region.asiaPacific,
    PhysicalSize(33, 48),
    .58,
    .69,
    28,
    34,
    0xffffffff,
  ),
  DocumentPreset(
    'jp',
    'Japan',
    'Passport',
    Region.asiaPacific,
    PhysicalSize(35, 45),
    .71,
    .80,
    24,
    33,
    0xffffffff,
  ),
];

String mm(double n) =>
    n == n.roundToDouble() ? n.toStringAsFixed(0) : n.toStringAsFixed(1);

class PreparedPhoto {
  const PreparedPhoto(this.bytes, this.size, this.sourceSize);
  final Uint8List bytes;
  final Size size, sourceSize;
}

/// Desktop picker extensions: RAW only where `dart:ffi` can decode it.
final photoExtensions = [
  'jpg',
  'jpeg',
  'png',
  'webp',
  if (!kIsWeb) ...rawExtensions,
];

/// Develops a camera RAW file once, at import, into a full-resolution JPEG so
/// the rest of the pipeline (proxy, render, export, storage) sees plain bytes.
Future<Uint8List> importPhoto(Uint8List bytes) async => isRawImage(bytes)
    ? (await runPhotoTask('raw', [bytes])).single as Uint8List
    : bytes;

Future<PreparedPhoto> preparePhoto(Uint8List bytes) async {
  final [proxy, width, height, sourceWidth, sourceHeight] = await runPhotoTask(
    'prepare',
    [bytes],
  );
  return PreparedPhoto(
    proxy as Uint8List,
    Size((width as num).toDouble(), (height as num).toDouble()),
    Size((sourceWidth as num).toDouble(), (sourceHeight as num).toDouble()),
  );
}

/// A local mask stroke in display-proxy pixel coordinates.
class MaskPoint {
  const MaskPoint(this.point, this.radius, this.restore);
  final Offset point;
  final double radius;
  final bool restore;
  List<Object> toList() => [point.dx, point.dy, radius, restore];
  static MaskPoint fromList(List values) => MaskPoint(
    Offset(values[0] as double, values[1] as double),
    values[2] as double,
    values[3] as bool,
  );
}

@immutable
class EditSessionState {
  const EditSessionState({
    required this.preset,
    required this.crop,
    required this.background,
    this.replaceBackground = true,
    this.brightness = 0,
    this.softness = .5,
    this.spill = 1,
    this.strokes = const [],
  });

  final DocumentPreset preset;
  final BiometricCropValue crop;
  final int background;
  final bool replaceBackground;
  final double brightness, softness, spill;
  final List<MaskPoint> strokes;

  EditSessionState copyWith({
    DocumentPreset? preset,
    BiometricCropValue? crop,
    int? background,
    bool? replaceBackground,
    double? brightness,
    double? softness,
    double? spill,
    List<MaskPoint>? strokes,
  }) => EditSessionState(
    preset: preset ?? this.preset,
    crop: crop ?? this.crop,
    background: background ?? this.background,
    replaceBackground: replaceBackground ?? this.replaceBackground,
    brightness: brightness ?? this.brightness,
    softness: softness ?? this.softness,
    spill: spill ?? this.spill,
    strokes: strokes ?? this.strokes,
  );

  Map<String, Object?> toMap() => {
    'preset': preset.toMap(),
    'crop': [
      crop.rect.left,
      crop.rect.top,
      crop.rect.width,
      crop.rect.height,
      crop.rollDegrees,
    ],
    'background': background,
    'replace': replaceBackground,
    'brightness': brightness,
    'softness': softness,
    'spill': spill,
    'strokes': [for (final s in strokes) s.toList()],
  };

  static EditSessionState fromMap(Map values) {
    final c = (values['crop'] as List).cast<double>();
    return EditSessionState(
      preset: DocumentPreset.fromMap(values['preset'] as Map),
      crop: BiometricCropValue(Rect.fromLTWH(c[0], c[1], c[2], c[3]), c[4]),
      background: values['background'] as int,
      replaceBackground: values['replace'] as bool,
      brightness: values['brightness'] as double,
      softness: values['softness'] as double,
      spill: values['spill'] as double,
      strokes: List.unmodifiable(
        (values['strokes'] as List).map((s) => MaskPoint.fromList(s as List)),
      ),
    );
  }
}

class EditHistory extends Notifier<EditSessionState?> {
  final _undo = <EditSessionState>[];
  final _redo = <EditSessionState>[];
  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;

  @override
  EditSessionState? build() => null;

  void load(EditSessionState session) {
    _undo.clear();
    _redo.clear();
    state = session;
  }

  void change(EditSessionState next) => state = next;

  void commit(EditSessionState before) {
    if (identical(before, state)) return;
    _undo.add(before);
    if (_undo.length > 80) _undo.removeAt(0);
    _redo.clear();
    // Notify after updating history (a gesture may already have published state).
    state = state!.copyWith();
  }

  void undo() {
    if (!canUndo) return;
    _redo.add(state!);
    state = _undo.removeLast();
  }

  void redo() {
    if (!canRedo) return;
    _undo.add(state!);
    state = _redo.removeLast();
  }
}

final editHistoryProvider = NotifierProvider<EditHistory, EditSessionState?>(
  EditHistory.new,
);
final projectsProvider = Provider<LocalProjects>(
  (_) => throw StateError('No local project store installed.'),
);
final recentsProvider = StreamProvider<List<RecentProject>>(
  (ref) => ref.watch(projectsProvider).recents(),
);

class RecentProject {
  const RecentProject(this.id, this.name, this.preset, this.thumb);
  final String id, name;
  final DocumentPreset preset;
  final Uint8List thumb;
}

class LocalProjects {
  LocalProjects(this._metadata, this._photos);
  final Box<Map> _metadata;
  final LazyBox<Uint8List> _photos;

  static Future<LocalProjects> open() async {
    await Hive.initFlutter('PortraitFlow');
    return LocalProjects(
      await Hive.openBox<Map>('projects'),
      await Hive.openLazyBox<Uint8List>('photos'),
    );
  }

  Stream<List<RecentProject>> recents() async* {
    List<RecentProject> list() => [
      for (final key in _metadata.keys.cast<String>().toList().reversed)
        if (_metadata.get(key) case final m?)
          RecentProject(
            key,
            m['name'] as String,
            DocumentPreset.fromMap((m['edits'] as Map)['preset'] as Map),
            m['thumb'] as Uint8List,
          ),
    ];
    yield list();
    await for (final _ in _metadata.watch()) {
      yield list();
    }
  }

  Future<({Uint8List bytes, EditSessionState edits})?> get(String id) async {
    final data = _metadata.get(id);
    final bytes = await _photos.get(id);
    return data == null || bytes == null
        ? null
        : (bytes: bytes, edits: EditSessionState.fromMap(data['edits'] as Map));
  }

  Future<String> add(
    Uint8List bytes,
    String name,
    PreparedPhoto photo,
    EditSessionState edits,
  ) async {
    final id = DateTime.now().microsecondsSinceEpoch.toString();
    final thumb =
        (await runPhotoTask('thumbnail', [photo.bytes])).single as Uint8List;
    await _photos.put(id, bytes);
    try {
      await _metadata.put(id, {
        'name': name,
        'thumb': thumb,
        'edits': edits.toMap(),
      });
    } catch (_) {
      await _photos.delete(id);
      rethrow;
    }
    return id;
  }

  Future<void> update(String id, EditSessionState edits) async {
    if (_metadata.get(id) case final record?) {
      await _metadata.put(id, {...record, 'edits': edits.toMap()});
    }
  }

  Future<void> remove(String id) async {
    await _metadata.delete(id);
    await _photos.delete(id);
  }
}

class OpenPortrait {
  const OpenPortrait({
    required this.id,
    required this.bytes,
    required this.photo,
    required this.initial,
    this.autoFit = false,
  });
  final String id;
  final Uint8List bytes;
  final PreparedPhoto photo;
  final EditSessionState initial;
  final bool autoFit;
}

class ExportPortrait {
  const ExportPortrait(this.preset, this.render, this.printOnOpen);
  final DocumentPreset preset;
  final Future<Uint8List> Function(int dpi) render;
  final bool printOnOpen;
}

Future<MatteResult> makeMatte(
  Uint8List proxy, {
  int clockwiseQuarterTurns = 0,
}) async {
  final profiles = [
    if (!kIsWeb)
      MattingModelSpec.modnetPhotographic('assets/models/modnet.onnx'),
    MattingModelSpec.u2NetLite('assets/models/u2netp.onnx'),
  ];
  final engine = OnnxPortraitMatteEngine(pixels: runPhotoTask);
  try {
    for (final spec in profiles) {
      try {
        await engine.initialize(spec);
        return await engine.extractMatte(
          proxy,
          clockwiseQuarterTurns: clockwiseQuarterTurns,
        );
      } catch (_) {
        if (identical(spec, profiles.last)) rethrow;
      }
    }
    throw StateError('No matting profile configured.');
  } finally {
    await engine.dispose();
  }
}

Future<OrientedPortraitFace?> findUprightFace(Uint8List proxy) async {
  final detector = BlazeFaceDetector(
    'assets/models/blazeface.onnx',
    pixels: runPhotoTask,
  );
  try {
    return await detector.detectUpright(proxy);
  } finally {
    await detector.dispose();
  }
}

typedef PortraitRenderJob = ({
  Uint8List bytes,
  Size proxy,
  MatteResult? matte,
  EditSessionState edit,
  int? dpi,
});

Future<Uint8List> renderPortrait(PortraitRenderJob job) async {
  final edit = job.edit, dpi = job.dpi;
  final matte = edit.replaceBackground ? job.matte : null;
  final crop = edit.crop.rect, size = edit.preset.size;
  final result = await runPhotoTask('render', [
    job.bytes,
    job.proxy.width,
    job.proxy.height,
    matte == null ? null : [matte.alphaChannel, matte.width, matte.height],
    dpi == null
        ? null
        : [
            size.widthPx(dpi),
            size.heightPx(dpi),
            dpi,
            crop.center.dx,
            crop.center.dy,
            crop.width,
            crop.height,
            edit.crop.rollDegrees,
          ],
    edit.background,
    edit.softness,
    edit.spill,
    edit.brightness,
    [for (final point in edit.strokes) point.toList()],
  ]);
  return result.single as Uint8List;
}
