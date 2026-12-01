import 'dart:async';
import 'dart:math' as math;

import 'package:biometric_crop_overlay/biometric_crop_overlay.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:portrait_matte_onnx/portrait_matte_onnx.dart';

import 'camera_screen.dart' show opticalMatte;
import 'home_screen.dart' show CustomPresetDialog, WorkflowSteps, parseSwatch;
import 'studio.dart';

enum _Tool { crop, background, adjust }

enum _Brush { off, erase, restore }

class StoredEditorScreen extends ConsumerStatefulWidget {
  const StoredEditorScreen({
    super.key,
    required this.id,
    required this.instant,
  });
  final String id;
  final OpenPortrait? instant;

  @override
  ConsumerState<StoredEditorScreen> createState() => _StoredEditorScreenState();
}

class _StoredEditorScreenState extends ConsumerState<StoredEditorScreen> {
  late final _opening = widget.instant != null
      ? Future.value(widget.instant)
      : _read();

  Future<OpenPortrait?> _read() async {
    final existing = await ref.read(projectsProvider).get(widget.id);
    if (existing == null) return null;
    return OpenPortrait(
      id: widget.id,
      bytes: existing.bytes,
      photo: await preparePhoto(existing.bytes),
      initial: existing.edits,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.instant case final instance?) return _Editor(portrait: instance);
    return FutureBuilder<OpenPortrait?>(
      future: _opening,
      builder: (context, snapshot) {
        if (snapshot.hasData) return _Editor(portrait: snapshot.data!);
        return Scaffold(
          appBar: AppBar(title: const Text('Photo editor')),
          body: Center(
            child: snapshot.connectionState != ConnectionState.done
                ? const CircularProgressIndicator()
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        snapshot.hasError
                            ? 'This project could not be opened.'
                            : 'This local project was not found.',
                      ),
                      TextButton(
                        onPressed: () => context.go('/'),
                        child: const Text('Back to studio'),
                      ),
                    ],
                  ),
          ),
        );
      },
    );
  }
}

class _Editor extends ConsumerStatefulWidget {
  const _Editor({required this.portrait});
  final OpenPortrait portrait;

  @override
  ConsumerState<_Editor> createState() => _EditorState();
}

class _EditorState extends ConsumerState<_Editor> {
  late final OpenPortrait _portrait = widget.portrait;
  late final _source = MemoryImage(_portrait.photo.bytes);
  late final BiometricCropController _crop;
  late final EditHistory _history;
  late final LocalProjects _store;
  OrientedPortraitFace? _face;
  ({Offset crown, Offset skull, Offset chin})? _estimatedHead;
  MatteResult? _matte;
  MemoryImage? _preview;
  EditSessionState? _before;
  _Tool _tool = _Tool.crop;
  _Brush _brush = _Brush.off;
  double _brushWidth = 24;
  bool _comparing = false, _guides = true, _matting = true, _faceLoading = true;
  bool _rendering = false, _renderAgain = false;
  String? _highlight, _matteError;
  Timer? _debounce;
  final _stroke = <MaskPoint>[];
  bool _syncing = false;
  bool _pointerCompare = false;

  @override
  void initState() {
    super.initState();
    final seed = _portrait.initial;
    _crop = BiometricCropController(
      imageSize: _portrait.photo.size,
      aspectRatio: seed.preset.aspectRatio,
    )..value = seed.crop;
    _history = ref.read(editHistoryProvider.notifier);
    _store = ref.read(projectsProvider);
    _crop.addListener(_cropUpdated);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _history.load(seed.copyWith(crop: _crop.value));
      _processFace();
    });
  }

  Future<void> _processMatte() async {
    setState(() {
      _matting = true;
      _matteError = null;
    });
    try {
      final matte = await makeMatte(
        _portrait.photo.bytes,
        clockwiseQuarterTurns: _face?.clockwiseQuarterTurns ?? 0,
      );
      if (!mounted) return;
      setState(() {
        _matte = matte;
        _matting = false;
      });
      _refreshHead();
      _schedulePreview(immediate: true);
    } catch (_) {
      if (mounted) {
        setState(() {
          _matting = false;
          _matteError =
              'Background removal could not run. You can still crop and export the original.';
        });
      }
    }
  }

  Future<void> _processFace() async {
    try {
      final face = await findUprightFace(_portrait.photo.bytes);
      if (!mounted) return;
      setState(() => _face = face);
      _refreshHead();
      if (face != null &&
          _portrait.autoFit &&
          !_history.canUndo &&
          !_history.canRedo &&
          _before == null) {
        _fit(saveAsUndo: false);
      }
    } catch (_) {
      // Manual framing remains available if inference is unavailable.
    } finally {
      if (mounted) {
        setState(() => _faceLoading = false);
        _processMatte();
      }
    }
  }

  void _refreshHead() {
    final face = _face;
    if (face == null) return;
    final bounds = face.face.bounds;
    final skull = math.max(0.0, bounds.top - bounds.height * .24);
    var crown = skull;
    final matte = _matte;
    if (matte != null) {
      final size = face.clockwiseQuarterTurns.isOdd
          ? Size(matte.height.toDouble(), matte.width.toDouble())
          : face.sourceSize;
      final x1 = (bounds.center.dx - bounds.width * .17).floor().clamp(
        0,
        size.width.toInt() - 1,
      );
      final x2 = (bounds.center.dx + bounds.width * .17).floor().clamp(
        x1,
        size.width.toInt() - 1,
      );
      final y1 = (bounds.top - bounds.height * .65).floor().clamp(
        0,
        size.height.toInt() - 1,
      );
      final y2 = bounds.center.dy.floor().clamp(y1, size.height.toInt() - 1);
      for (var y = y1; y < y2; y++) {
        var hits = 0;
        for (var x = x1; x <= x2; x++) {
          final p = face.sourcePoint(Offset(x + .5, y + .5));
          if (matte.alphaChannel[p.dy.floor() * matte.width + p.dx.floor()] >=
              150) {
            hits++;
          }
        }
        if (hits >= (x2 - x1 + 1) * .67) {
          crown = y.toDouble();
          break;
        }
      }
    }
    setState(
      () => _estimatedHead = (
        crown: face.sourcePoint(Offset(bounds.center.dx, crown)),
        skull: face.sourcePoint(Offset(bounds.center.dx, skull)),
        chin: face.sourcePoint(bounds.bottomCenter),
      ),
    );
  }

  EditSessionState? get _edit => ref.read(editHistoryProvider);

  void _cropUpdated() {
    if (_syncing || _edit == null) return;
    final edit = _edit!;
    if (edit.crop.rect == _crop.value.rect &&
        edit.crop.rollDegrees == _crop.value.rollDegrees) {
      return;
    }
    _history.change(edit.copyWith(crop: _crop.value));
  }

  void _begin() => _before ??= _edit;

  void _finish() {
    final before = _before;
    _before = null;
    if (before == null || identical(before, _edit)) return;
    _history.commit(before);
    _save();
  }

  void _apply(EditSessionState next, {bool preview = false}) {
    _begin();
    _history.change(next);
    if (preview) _schedulePreview();
    _finish();
  }

  void _syncCrop(EditSessionState edit) {
    _syncing = true;
    _crop.setAspectRatio(edit.preset.aspectRatio);
    _crop.value = edit.crop;
    _syncing = false;
  }

  void _save() {
    final edit = _edit;
    if (edit == null) return;
    unawaited(
      _store.update(_portrait.id, edit).onError((_, _) {
        if (mounted) _message('Changes could not be saved to local storage.');
      }),
    );
  }

  void _undo({bool redo = false}) {
    final previous = _edit;
    if (redo) {
      _history.redo();
    } else {
      _history.undo();
    }
    final edit = _edit;
    if (edit == null || identical(previous, edit)) return;
    _syncCrop(edit);
    _schedulePreview();
    _save();
  }

  void _fit({bool saveAsUndo = true}) {
    final face = _face, head = _estimatedHead, edit = _edit;
    if (face == null || head == null || edit == null) return;
    final preset = edit.preset;
    final targetHead = preset.targetHeadRatio;
    if (targetHead == null) return;
    final crown = preset.excludeHair ? head.skull : head.crown;
    final headAxis = head.chin - crown;
    final double targetEyes;
    if (preset.eyeMinMm case final min?) {
      targetEyes = (min + preset.eyeMaxMm!) / (2 * preset.size.heightMm);
    } else {
      // Project onto the same leveled vertical axis that the crop fitter uses.
      final eyeLine = face.rightEye - face.leftEye;
      double down(Offset delta) =>
          eyeLine.dx * delta.dy - eyeLine.dy * delta.dx;
      final headHeight = down(headAxis);
      if (headHeight <= 0) return;
      final eyes = Offset.lerp(face.leftEye, face.rightEye, .5)!;
      targetEyes =
          1 -
          preset.targetCrownFromTop -
          targetHead * down(eyes - crown) / headHeight;
    }
    if (saveAsUndo) _begin();
    _crop.snapToLandmarks(
      headBounds: face.face.bounds,
      headAxis: headAxis,
      leftEye: face.leftEye,
      rightEye: face.rightEye,
      targetHeadRatio: targetHead,
      targetEyeFromBottom: targetEyes,
    );
    if (saveAsUndo) {
      _finish();
    } else {
      _save();
    }
  }

  void _zoom(double factor) {
    _begin();
    final r = _crop.value.rect;
    _crop.value = BiometricCropValue(
      Rect.fromCenter(
        center: r.center,
        width: r.width * factor,
        height: r.height * factor,
      ),
      _crop.value.rollDegrees,
    );
    _finish();
  }

  void _preset(DocumentPreset next) {
    final edit = _edit!;
    _begin();
    _syncing = true;
    _crop.setAspectRatio(next.aspectRatio);
    _syncing = false;
    _history.change(
      edit.copyWith(
        preset: next,
        crop: _crop.value,
        background: next.background,
      ),
    );
    _schedulePreview();
    _finish();
  }

  void _schedulePreview({bool immediate = false}) {
    _debounce?.cancel();
    if (immediate) {
      _drawPreview();
    } else {
      _debounce = Timer(const Duration(milliseconds: 115), _drawPreview);
    }
  }

  Future<void> _drawPreview() async {
    if (!mounted) return;
    if (_rendering) {
      _renderAgain = true;
      return;
    }
    final edit = _edit;
    if (edit == null) return;
    if ((edit.replaceBackground == false || _matte == null) &&
        edit.brightness == 0) {
      if (_preview != null) setState(() => _preview = null);
      return;
    }
    _rendering = true;
    try {
      final bytes = await renderPortrait((
        bytes: _portrait.photo.bytes,
        proxy: _portrait.photo.size,
        matte: _matte,
        edit: edit,
        dpi: null,
      ));
      if (mounted) setState(() => _preview = MemoryImage(bytes));
    } catch (_) {
      if (mounted) _message('Could not update the preview.');
    } finally {
      _rendering = false;
      if (_renderAgain) {
        _renderAgain = false;
        _drawPreview();
      }
    }
  }

  void _brushPoint(Offset p) {
    final radius = _brushWidth * _crop.value.rect.width / 320;
    final previous = _stroke.lastOrNull;
    if (previous != null) {
      final delta = p - previous.point;
      final segments = (delta.distance / (radius * .48)).ceil();
      if (segments < 1 || delta.distance < radius * .25) return;
      for (var i = 1; i < segments; i++) {
        _stroke.add(
          MaskPoint(
            previous.point + delta * (i / segments),
            radius,
            _brush == _Brush.restore,
          ),
        );
      }
    }
    _stroke.add(MaskPoint(p, radius, _brush == _Brush.restore));
    _history.change(
      _edit!.copyWith(
        strokes: List.unmodifiable([..._before!.strokes, ..._stroke]),
      ),
    );
    if (!_rendering) _schedulePreview(immediate: true);
  }

  void _endStroke() {
    _stroke.clear();
    _schedulePreview();
    _finish();
  }

  void _message(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  void _export({bool print = false}) {
    final edit = _edit;
    if (edit == null || _matting) return;
    final matte = _matte, source = _portrait;
    context.push(
      '/export',
      extra: ExportPortrait(
        edit.preset,
        (dpi) => renderPortrait((
          bytes: source.bytes,
          proxy: source.photo.size,
          matte: matte,
          edit: edit,
          dpi: dpi,
        )),
        print,
      ),
    );
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _crop.dispose();
    super.dispose();
  }

  KeyEventResult _compareKey(FocusNode node, KeyEvent event) {
    if (event.logicalKey != LogicalKeyboardKey.space || !node.hasPrimaryFocus) {
      return KeyEventResult.ignored;
    }
    _compare(event is! KeyUpEvent);
    return KeyEventResult.handled;
  }

  void _compare(bool next) {
    if (next != _comparing) setState(() => _comparing = next);
  }

  @override
  Widget build(BuildContext context) {
    final edit = ref.watch(editHistoryProvider);
    final colors = Theme.of(context).colorScheme;
    final viewport = MediaQuery.sizeOf(context);
    final wide = viewport.width >= 840, medium = viewport.width >= 600;
    if (edit == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    return CallbackShortcuts(
      bindings: {
        for (final isMeta in [false, true]) ...{
          SingleActivator(
            LogicalKeyboardKey.keyZ,
            control: !isMeta,
            meta: isMeta,
          ): _undo,
          SingleActivator(
            LogicalKeyboardKey.keyZ,
            control: !isMeta,
            meta: isMeta,
            shift: true,
          ): () =>
              _undo(redo: true),
          SingleActivator(
            LogicalKeyboardKey.keyP,
            control: !isMeta,
            meta: isMeta,
          ): () =>
              _export(print: true),
        },
      },
      child: Focus(
        autofocus: true,
        onKeyEvent: _compareKey,
        onFocusChange: (focused) {
          if (!focused && _comparing) setState(() => _comparing = false);
        },
        child: Scaffold(
          appBar: AppBar(
            title: Text(wide ? 'Photo editor' : 'Edit portrait'),
            actions: [
              IconButton(
                tooltip: 'Undo',
                onPressed: _history.canUndo ? _undo : null,
                icon: const Icon(Icons.undo),
              ),
              IconButton(
                tooltip: 'Redo',
                onPressed: _history.canRedo ? () => _undo(redo: true) : null,
                icon: const Icon(Icons.redo),
              ),
              if (medium)
                Padding(
                  padding: const EdgeInsets.only(left: 8, right: 16),
                  child: FilledButton.icon(
                    onPressed: _matting ? null : _export,
                    icon: const Icon(Icons.arrow_forward),
                    label: const Text('Export'),
                  ),
                ),
            ],
          ),
          bottomNavigationBar: medium
              ? null
              : SafeArea(
                  top: false,
                  minimum: const EdgeInsets.fromLTRB(14, 8, 14, 8),
                  child: FilledButton.icon(
                    onPressed: _matting ? null : _export,
                    icon: const Icon(Icons.arrow_forward),
                    label: const Text('Continue to export'),
                  ),
                ),
          body: SafeArea(
            top: false,
            bottom: medium,
            child: medium
                ? Row(
                    children: [
                      _workflowRail(wide && viewport.width >= 1230, edit),
                      VerticalDivider(width: 1, color: colors.outlineVariant),
                      Expanded(child: _canvas(edit)),
                      VerticalDivider(width: 1, color: colors.outlineVariant),
                      SizedBox(
                        width: wide ? 320 : viewport.width * .335,
                        child: _inspector(edit),
                      ),
                    ],
                  )
                : LayoutBuilder(
                    builder: (context, box) {
                      final initial = box.maxHeight < 510 ? .52 : .42;
                      return Stack(
                        children: [
                          Positioned(
                            left: 0,
                            right: 0,
                            top: 0,
                            height: box.maxHeight * (1 - initial) + 4,
                            child: _canvas(edit),
                          ),
                          DraggableScrollableSheet(
                            initialChildSize: initial,
                            minChildSize: initial,
                            maxChildSize: .86,
                            builder: (context, scroll) => Material(
                              color: colors.surface,
                              borderRadius: const BorderRadius.vertical(
                                top: Radius.circular(17),
                              ),
                              clipBehavior: Clip.antiAlias,
                              child: _inspector(
                                edit,
                                scroll: scroll,
                                handle: true,
                              ),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
          ),
        ),
      ),
    );
  }

  Widget _workflowRail(bool extended, EditSessionState edit) {
    final colors = Theme.of(context).colorScheme;
    final buttons = [
      (Icons.folder_open_outlined, 'Photo', () => context.go('/')),
      (Icons.crop_free_outlined, 'Edit', null),
      (Icons.print_outlined, 'Export', _matting ? null : _export),
    ];
    return SizedBox(
      width: extended ? 166 : 68,
      child: ColoredBox(
        color: colors.surfaceContainerLow,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 16),
          child: Column(
            children: [
              for (var i = 0; i < buttons.length; i++) ...[
                if (extended)
                  ListTile(
                    dense: true,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                    leading: Icon(buttons[i].$1),
                    title: Text(buttons[i].$2),
                    selected: i == 1,
                    selectedTileColor: colors.secondaryContainer,
                    onTap: buttons[i].$3,
                  )
                else
                  Tooltip(
                    message: buttons[i].$2,
                    child: IconButton(
                      isSelected: i == 1,
                      onPressed: buttons[i].$3,
                      icon: Icon(buttons[i].$1),
                      selectedIcon: Icon(buttons[i].$1, color: colors.primary),
                    ),
                  ),
                const SizedBox(height: 4),
              ],
              if (extended) ...[
                const Divider(),
                ListTile(
                  dense: true,
                  title: Text(edit.preset.name),
                  subtitle: Text(edit.preset.dimensions),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _canvas(EditSessionState edit) {
    final preset = edit.preset;
    final hasGuides = preset.headMin != null;
    final showGuides = hasGuides && _guides && !_comparing;
    final useDocumentGuides = preset.region != Region.custom;
    final brush =
        _tool == _Tool.background &&
        _brush != _Brush.off &&
        _matte != null &&
        edit.replaceBackground;
    final colors = Theme.of(context).colorScheme;
    return ColoredBox(
      color: opticalMatte,
      child: LayoutBuilder(
        builder: (context, box) {
          final height = box.maxHeight;
          return Stack(
            fit: StackFit.expand,
            children: [
              if (height > 160)
                Positioned(
                  top: 11,
                  left: 12,
                  right: 12,
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          edit.preset.dimensions,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Color(0xffd0d8de),
                            fontWeight: FontWeight.w600,
                            fontSize: 12,
                          ),
                        ),
                      ),
                      if (_matting)
                        Text(
                          _faceLoading
                              ? 'Checking orientation…'
                              : 'Removing background…',
                          style: const TextStyle(
                            color: Color(0xffd0d8de),
                            fontSize: 12,
                          ),
                        ),
                    ],
                  ),
                ),
              Padding(
                padding: EdgeInsets.fromLTRB(
                  16,
                  height > 160 ? 38 : 6,
                  16,
                  height > 160 ? 64 : 48,
                ),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    BiometricCropOverlay(
                      controller: _crop,
                      image: _comparing ? _source : (_preview ?? _source),
                      guides: useDocumentGuides
                          ? const CropGuides(headMin: 0, headMax: 0)
                          : preset.guides,
                      showGuides: showGuides && !useDocumentGuides,
                      highlightedGuide: _highlight,
                      onEditStart: _begin,
                      onEditEnd: brush ? _endStroke : _finish,
                      onBrushPoint: brush ? _brushPoint : null,
                      onCompare: _compare,
                    ),
                    if (showGuides && useDocumentGuides)
                      IgnorePointer(
                        child: Center(
                          child: AspectRatio(
                            aspectRatio: preset.aspectRatio,
                            child: CustomPaint(
                              painter: _DocumentGuides(preset, _highlight),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              if (_matting)
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: MediaQuery.of(context).disableAnimations
                      ? LinearProgressIndicator(
                          value: .5,
                          color: colors.primary,
                          semanticsLabel: _faceLoading
                              ? 'Checking orientation'
                              : 'Removing background',
                        )
                      : LinearProgressIndicator(
                          semanticsLabel: _faceLoading
                              ? 'Checking orientation'
                              : 'Removing background',
                        ),
                ),
              Positioned(
                left: 4,
                right: 4,
                bottom: height > 160 ? 12 : 2,
                child: Center(
                  child: Material(
                    color: const Color(0xff32373c),
                    shape: const StadiumBorder(
                      side: BorderSide(color: Color(0xff666e76)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (hasGuides)
                          _canvasButton(
                            Icons.auto_fix_high,
                            _faceLoading
                                ? 'Finding facial landmarks'
                                : _face == null
                                ? 'No single face found'
                                : 'Auto-fit framing',
                            _face == null ? null : _fit,
                          ),
                        Tooltip(
                          message: 'Hold to compare original',
                          child: Semantics(
                            button: true,
                            label: 'Compare original',
                            toggled: _comparing,
                            child: Listener(
                              onPointerDown: (_) {
                                _pointerCompare = true;
                                _compare(true);
                              },
                              onPointerUp: (_) {
                                _compare(false);
                                scheduleMicrotask(
                                  () => _pointerCompare = false,
                                );
                              },
                              onPointerCancel: (_) {
                                _pointerCompare = false;
                                _compare(false);
                              },
                              child: IconButton(
                                icon: const Icon(Icons.compare_outlined),
                                color: Colors.white,
                                onPressed: () {
                                  if (!_pointerCompare) _compare(!_comparing);
                                },
                              ),
                            ),
                          ),
                        ),
                        if (hasGuides)
                          _canvasButton(
                            _guides ? Icons.grid_on : Icons.grid_off,
                            _guides ? 'Hide guides' : 'Show guides',
                            () => setState(() => _guides = !_guides),
                          ),
                        SizedBox(
                          height: 22,
                          child: VerticalDivider(
                            width: 3,
                            color: Colors.white38,
                          ),
                        ),
                        _canvasButton(
                          Icons.remove,
                          'Zoom out',
                          () => _zoom(1.14),
                        ),
                        _canvasButton(Icons.add, 'Zoom in', () => _zoom(.88)),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _canvasButton(IconData icon, String label, VoidCallback? pressed) =>
      IconButton(
        tooltip: label,
        onPressed: pressed,
        color: Colors.white,
        disabledColor: Colors.white38,
        icon: Icon(icon, size: 21),
        visualDensity: VisualDensity.compact,
      );

  Widget _inspector(
    EditSessionState edit, {
    ScrollController? scroll,
    bool handle = false,
  }) {
    final theme = Theme.of(context), colors = theme.colorScheme;
    final width = MediaQuery.sizeOf(context).width;
    final iconTools =
        (width >= 600 && width < 840) ||
        MediaQuery.textScalerOf(context).scale(14) > 18;
    return ListView(
      controller: scroll,
      padding: EdgeInsets.fromLTRB(14, handle ? 8 : 18, 14, 24),
      children: [
        if (handle)
          Center(
            child: Container(
              width: 32,
              height: 4,
              margin: const EdgeInsets.only(bottom: 12),
              decoration: BoxDecoration(
                color: colors.outline,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
        if (scroll == null && width >= 840) ...[
          const Align(
            alignment: Alignment.centerLeft,
            child: WorkflowSteps(step: 1),
          ),
          const SizedBox(height: 16),
        ],
        SizedBox(
          width: double.infinity,
          child: SegmentedButton<_Tool>(
            showSelectedIcon: false,
            segments: [
              for (final (tool, name, icon) in const [
                (_Tool.crop, 'Crop', Icons.crop_free_outlined),
                (_Tool.background, 'Background', Icons.layers_outlined),
                (_Tool.adjust, 'Adjust', Icons.tune),
              ])
                ButtonSegment(
                  value: tool,
                  label: iconTools ? null : Text(name),
                  icon: iconTools ? Icon(icon) : null,
                  tooltip: iconTools ? name : null,
                ),
            ],
            style: ButtonStyle(
              padding: WidgetStateProperty.all(
                const EdgeInsets.symmetric(horizontal: 7),
              ),
            ),
            selected: {_tool},
            onSelectionChanged: (selection) => setState(() {
              _tool = selection.single;
              _brush = _Brush.off;
            }),
          ),
        ),
        const SizedBox(height: 18),
        switch (_tool) {
          _Tool.crop => _cropTools(edit),
          _Tool.background => _backgroundTools(edit),
          _Tool.adjust => _adjustTools(edit),
        },
        const SizedBox(height: 12),
        const Divider(),
        const SizedBox(height: 9),
        Text(
          'Framing checks',
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'Estimates only. Check the issuing authority’s photo rules.',
          style: theme.textTheme.bodySmall?.copyWith(
            color: colors.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 7),
        ..._checks(edit).map((check) => _checkTile(check)),
      ],
    );
  }

  Widget _cropTools(EditSessionState edit) {
    final selected = edit.preset;
    final entries = [
      ...presets,
      if (selected.region == Region.custom) selected,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DropdownMenu<String>(
          expandedInsets: EdgeInsets.zero,
          initialSelection: selected.id,
          key: ValueKey(selected.id),
          label: const Text('Document format'),
          dropdownMenuEntries: [
            for (final p in entries)
              DropdownMenuEntry(value: p.id, label: p.name),
            const DropdownMenuEntry(
              value: 'configure',
              label: 'Set custom format…',
            ),
          ],
          onSelected: (key) async {
            if (key == null) return;
            if (key == 'configure') {
              final custom = await showDialog<DocumentPreset>(
                context: context,
                builder: (_) => CustomPresetDialog(
                  initial: selected.region == Region.custom ? selected : null,
                ),
              );
              if (mounted && custom != null) _preset(custom);
            } else {
              _preset(entries.firstWhere((p) => p.id == key));
            }
          },
        ),
        if (selected.captureNote case final note?)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(note, style: Theme.of(context).textTheme.bodySmall),
          ),
        const SizedBox(height: 8),
        _slider(
          'Rotation',
          edit.crop.rollDegrees,
          -180,
          180,
          3600,
          '${edit.crop.rollDegrees.toStringAsFixed(1)}°',
          (v) {
            final was = _crop.value.rollDegrees;
            // Start each update from the pre-drag crop so passing a diagonal
            // does not leave the image permanently zoomed in.
            _crop.value = BiometricCropValue(
              _before?.crop.rect ?? _crop.value.rect,
              v,
            );
            if ((was < 0 && v >= 0 || was > 0 && v <= 0) &&
                !kIsWeb &&
                (defaultTargetPlatform == TargetPlatform.android ||
                    defaultTargetPlatform == TargetPlatform.iOS)) {
              HapticFeedback.selectionClick();
            }
          },
        ),
        TextButton.icon(
          onPressed: () {
            _begin();
            _crop.reset();
            _finish();
          },
          icon: const Icon(Icons.restart_alt),
          label: const Text('Reset crop'),
        ),
        Text(
          'Drag to position. Scroll or pinch to zoom.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }

  Widget _backgroundTools(EditSessionState edit) {
    const swatches = [
      ('White', 0xffffffff),
      ('Off-white', 0xfffaf8f2),
      ('Light gray', 0xffeaeaea),
      ('Light blue', 0xffe3f2fd),
    ];
    final enabled = _matte != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Replace background'),
          value: edit.replaceBackground && enabled,
          onChanged: enabled
              ? (v) {
                  if (!v) setState(() => _brush = _Brush.off);
                  _apply(edit.copyWith(replaceBackground: v), preview: true);
                }
              : null,
        ),
        if (edit.preset.backgroundRule != null)
          Text(
            'Use the original background if the authority requires an unaltered photo.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        if (_matteError case final error?) ...[
          Text(error),
          TextButton(
            onPressed: _processMatte,
            child: const Text('Retry background removal'),
          ),
        ],
        if (!_matting && enabled && edit.replaceBackground) ...[
          Wrap(
            spacing: 7,
            runSpacing: 4,
            children: [
              for (final (name, value) in swatches)
                ChoiceChip(
                  label: Text(name),
                  selected: edit.background == value,
                  avatar: CircleAvatar(
                    backgroundColor: Color(value),
                    radius: 7,
                  ),
                  onSelected: (_) =>
                      _apply(edit.copyWith(background: value), preview: true),
                ),
              ActionChip(
                avatar: const Icon(Icons.colorize, size: 16),
                label: const Text('Custom'),
                onPressed: () => _pickColor(edit),
              ),
            ],
          ),
          const SizedBox(height: 7),
          ExpansionTile(
            title: const Text('Refine edges'),
            tilePadding: EdgeInsets.zero,
            children: [
              _slider(
                'Hair edge softness',
                edit.softness,
                0,
                4,
                40,
                '${edit.softness.toStringAsFixed(1)} px',
                (v) {
                  _history.change(_edit!.copyWith(softness: v));
                  _schedulePreview();
                },
              ),
              _slider(
                'Spill suppression',
                edit.spill,
                0,
                1,
                20,
                '${(edit.spill * 100).round()}%',
                (v) {
                  _history.change(_edit!.copyWith(spill: v));
                  _schedulePreview();
                },
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  'Touch up mask',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
              const SizedBox(height: 5),
              SegmentedButton<_Brush>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: _Brush.off, label: Text('Off')),
                  ButtonSegment(value: _Brush.erase, label: Text('Erase')),
                  ButtonSegment(value: _Brush.restore, label: Text('Restore')),
                ],
                style: ButtonStyle(
                  padding: WidgetStateProperty.all(
                    const EdgeInsets.symmetric(horizontal: 6),
                  ),
                ),
                selected: {_brush},
                onSelectionChanged: (s) => setState(() => _brush = s.single),
              ),
              if (_brush != _Brush.off)
                _slider(
                  'Brush size',
                  _brushWidth,
                  8,
                  48,
                  20,
                  '${_brushWidth.round()}',
                  (v) => setState(() => _brushWidth = v),
                  history: false,
                ),
              TextButton(
                onPressed: edit.strokes.isEmpty
                    ? null
                    : () => _apply(
                        edit.copyWith(strokes: const []),
                        preview: true,
                      ),
                child: const Text('Clear touch-ups'),
              ),
            ],
          ),
        ],
      ],
    );
  }

  Future<void> _pickColor(EditSessionState edit) async {
    String color =
        '#${(edit.background & 0xffffff).toRadixString(16).padLeft(6, '0').toUpperCase()}';
    final result = await showDialog<int>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) {
          final swatch = parseSwatch(color);
          return AlertDialog(
            title: const Text('Custom background'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (swatch != null) Container(height: 56, color: Color(swatch)),
                const SizedBox(height: 9),
                TextFormField(
                  initialValue: color,
                  decoration: const InputDecoration(
                    labelText: 'Six-digit hex color',
                  ),
                  onChanged: (v) => update(() => color = v),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: swatch == null
                    ? null
                    : () => Navigator.pop(context, swatch),
                child: const Text('Use color'),
              ),
            ],
          );
        },
      ),
    );
    if (result != null && mounted) {
      _apply(_edit!.copyWith(background: result), preview: true);
    }
  }

  Widget _adjustTools(EditSessionState edit) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      _slider(
        'Brightness',
        edit.brightness,
        -.10,
        .10,
        20,
        '${(edit.brightness * 100).round()}%',
        (v) {
          _history.change(_edit!.copyWith(brightness: v));
          _schedulePreview();
        },
      ),
      Text(
        'Use small corrections only. Facial features are not retouched.',
        style: Theme.of(context).textTheme.bodySmall,
      ),
    ],
  );

  Widget _slider(
    String label,
    double v,
    double min,
    double max,
    int divisions,
    String value,
    ValueChanged<double> update, {
    bool history = true,
  }) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        children: [
          Expanded(child: Text(label)),
          Text(value),
        ],
      ),
      Slider(
        value: v,
        min: min,
        max: max,
        divisions: divisions,
        label: value,
        semanticFormatterCallback: (_) => '$label $value',
        onChangeStart: history ? (_) => _begin() : null,
        onChanged: update,
        onChangeEnd: history ? (_) => _finish() : null,
      ),
    ],
  );

  List<_Check> _checks(EditSessionState edit) {
    final preset = edit.preset, crop = edit.crop;
    final face = _face, head = _estimatedHead;
    final crown = head == null
        ? null
        : crop.project(preset.excludeHair ? head.skull : head.crown).dy;
    final mmPerPixel = preset.size.heightMm / crop.rect.height;
    final headMm = crown == null
        ? null
        : (crop.project(head!.chin).dy - crown) * mmPerPixel;
    final crownMm = crown == null ? null : (crown - crop.rect.top) * mmPerPixel;
    final eyes = face == null
        ? null
        : crop.rect.bottom -
              crop.project(Offset.lerp(face.leftEye, face.rightEye, .5)!).dy;
    final eyeMm = eyes == null ? null : eyes * mmPerPixel;
    final roll = face == null
        ? null
        : _eyeTilt(crop.project(face.rightEye) - crop.project(face.leftEye));
    final source = _portrait.photo.sourceSize, proxy = _portrait.photo.size;
    final dpi =
        math.min(
          crop.rect.width * source.width / proxy.width / preset.size.widthMm,
          crop.rect.height *
              source.height /
              proxy.height /
              preset.size.heightMm,
        ) *
        25.4;
    final unknown = _faceLoading
        ? 'Waiting for facial landmarks.'
        : 'No single face detected. Use the framing guides.';
    return [
      if (preset.headMin case final min?)
        _Check(
          'Head height',
          'head',
          headMm == null
              ? null
              : headMm >= min * preset.size.heightMm &&
                    headMm <= preset.headMax! * preset.size.heightMm,
          headMm == null
              ? unknown
              : '${mm(headMm)} mm estimated. Aim for ${preset.headRange} '
                    '${preset.excludeHair ? 'from skull to chin, excluding hair' : 'from crown to chin'}.',
        ),
      if (preset.crownGapMm case final gap?)
        _Check(
          'Crown clearance',
          'crown',
          crownMm == null ? null : crownMm >= gap.min && crownMm <= gap.max,
          crownMm == null
              ? unknown
              : '${mm(crownMm)} mm from the top. Aim for ${preset.crownRange}.',
        ),
      if (preset.eyeMinMm case final min?)
        _Check(
          'Eye line',
          'eyes',
          eyeMm == null ? null : eyeMm >= min && eyeMm <= preset.eyeMaxMm!,
          eyeMm == null
              ? unknown
              : '${mm(eyeMm)} mm from the bottom. Move the eyes into the marked band.',
        ),
      if (preset.headMin != null)
        _Check(
          'Head tilt',
          'eyes',
          roll == null ? null : roll <= 2,
          roll == null
              ? unknown
              : '${roll.toStringAsFixed(1)}° estimated. Rotate until the eyes are within 2° of level.',
        ),
      _Check(
        'Print resolution',
        'frame',
        dpi >= 300,
        '${dpi.floor()} DPI at ${preset.dimensions}. Use a larger crop or higher-resolution source if under 300 DPI.',
      ),
    ];
  }

  double _eyeTilt(Offset eyes) =>
      (math.atan2(eyes.dy, eyes.dx) * 180 / math.pi).abs();

  Widget _checkTile(_Check check) {
    final theme = Theme.of(context), colors = theme.colorScheme;
    final selected = _highlight == check.key;
    final verdict = check.good == true
        ? 'In range'
        : check.good == false
        ? 'Review'
        : 'Not checked';
    return Padding(
      padding: const EdgeInsets.only(bottom: 3),
      child: ListTile(
        dense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 5),
        visualDensity: VisualDensity.compact,
        leading: Icon(
          check.good == true
              ? Icons.check_circle_outline
              : check.good == false
              ? Icons.error_outline
              : Icons.remove_circle_outline,
          size: 19,
          color: check.good == false ? colors.error : colors.primary,
        ),
        title: Text(
          check.label,
          style: theme.textTheme.bodySmall?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        trailing: Text(verdict, style: theme.textTheme.labelSmall),
        selected: selected,
        selectedTileColor: colors.secondaryContainer,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        onTap: () {
          setState(() {
            _highlight = check.key;
            _guides = true;
          });
          _message(check.tip);
        },
      ),
    );
  }
}

class _DocumentGuides extends CustomPainter {
  const _DocumentGuides(this.preset, this.highlight);

  final DocumentPreset preset;
  final String? highlight;

  @override
  void paint(Canvas canvas, Size size) {
    final ink = Paint()..color = const Color(0xffafe2ff);
    final shade = Paint()
      ..color = const Color(0x8c162b39)
      ..strokeWidth = 3;

    void rail(Offset a, Offset b) {
      canvas.drawLine(a, b, shade);
      canvas.drawLine(a, b, ink);
    }

    void band(double low, double high, String key) {
      canvas.drawRect(
        Rect.fromLTRB(0, low, size.width, high),
        Paint()
          ..color = highlight == key
              ? const Color(0x66ffc973)
              : const Color(0x2674cfff),
      );
      rail(Offset(0, low), Offset(size.width, low));
      rail(Offset(0, high), Offset(size.width, high));
    }

    if (preset.crownGapMm case final gap?) {
      final scale = size.height / preset.size.heightMm;
      final top = gap.min * scale, bottom = gap.max * scale;
      band(top, bottom, 'crown');
      band(
        top + preset.headMin! * size.height,
        bottom + preset.headMax! * size.height,
        'head',
      );
    } else {
      final chin = preset.targetCrownFromTop + preset.targetHeadRatio!;
      band(
        (chin - preset.headMax!) * size.height,
        (chin - preset.headMin!) * size.height,
        'head',
      );
      band((chin - .018) * size.height, (chin + .018) * size.height, 'head');
    }
    final x = size.width / 2;
    for (double y = 0; y < size.height; y += 10) {
      rail(Offset(x, y), Offset(x, math.min(y + 5, size.height)));
    }
  }

  @override
  bool shouldRepaint(_DocumentGuides oldDelegate) =>
      oldDelegate.preset != preset || oldDelegate.highlight != highlight;
}

class _Check {
  const _Check(this.label, this.key, this.good, this.tip);
  final String label, key, tip;
  final bool? good;
}
