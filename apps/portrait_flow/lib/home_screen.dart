import 'dart:math' as math;

import 'package:biometric_crop_overlay/biometric_crop_overlay.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:print_sheet_composer/print_sheet_composer.dart';

import 'studio.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  DocumentPreset _preset = presets.first;
  DocumentPreset? _custom;
  Region _region = Region.popular;
  var _query = '';
  var _busy = false;
  var _over = false;

  @override
  void initState() {
    super.initState();
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _recover());
    }
  }

  Future<void> _recover() async {
    try {
      final saved = await ImagePicker().retrieveLostData();
      if (saved.files case final files? when files.isNotEmpty) {
        if (mounted) await _open(files.first);
      } else if (saved.exception != null) {
        _error(
          'The photo picker could not recover your image. Import it again.',
        );
      }
    } catch (_) {
      _error('The photo picker could not recover your image. Import it again.');
    }
  }

  Future<void> _pick() async {
    if (_busy) return;
    try {
      final isMobile =
          !kIsWeb &&
          (defaultTargetPlatform == TargetPlatform.android ||
              defaultTargetPlatform == TargetPlatform.iOS);
      final file = isMobile
          ? await ImagePicker().pickImage(
              source: ImageSource.gallery,
              requestFullMetadata: false,
            )
          : await openFile(
              acceptedTypeGroups: [
                XTypeGroup(
                  label: 'Images',
                  extensions: [...photoExtensions, 'gif'],
                  mimeTypes: const [
                    'image/jpeg',
                    'image/png',
                    'image/webp',
                    'image/gif',
                  ],
                ),
              ],
            );
      if (file != null && mounted) await _open(file);
    } catch (_) {
      _error('The image picker did not open. Try again or drop a photo here.');
    }
  }

  Future<void> _capture() async {
    if (_busy) return;
    final file = await context.push<XFile>('/camera', extra: _preset);
    if (file != null && mounted) await _open(file);
  }

  Future<void> _open(XFile file) async {
    if (_busy) return;
    final preset = _preset;
    final store = ref.read(projectsProvider);
    setState(() => _busy = true);
    try {
      final bytes = await importPhoto(await file.readAsBytes());
      final prepared = await preparePhoto(bytes);
      final controller = BiometricCropController(
        imageSize: prepared.size,
        aspectRatio: preset.aspectRatio,
      );
      final initial = EditSessionState(
        preset: preset,
        crop: controller.value,
        background: preset.background,
        replaceBackground: false,
      );
      controller.dispose();
      final id = await store.add(bytes, file.name, prepared, initial);
      if (mounted) {
        // The editor retains the prepared proxy, not decoded source pixels.
        context.push(
          '/edit/$id',
          extra: OpenPortrait(
            id: id,
            bytes: bytes,
            photo: prepared,
            initial: initial,
            autoFit: true,
          ),
        );
      }
    } on FormatException catch (error) {
      _error(error.message);
    } catch (_) {
      _error(
        'Could not open or save this photo locally. Check available storage and try again.',
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _error(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<void> _configure() async {
    final result = await showDialog<DocumentPreset>(
      context: context,
      builder: (_) => CustomPresetDialog(initial: _custom),
    );
    if (result != null && mounted) {
      setState(() {
        _custom = result;
        _preset = result;
      });
    }
  }

  Future<void> _remove(RecentProject project) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete local project?'),
        content: Text(
          'PortraitFlow will remove its copy of ${project.name} and its edits. The original file is not affected.',
        ),
        actions: [
          TextButton(
            onPressed: () => context.pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => context.pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;
    try {
      await ref.read(projectsProvider).remove(project.id);
    } catch (_) {
      _error('Could not delete this project.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), colors = theme.colorScheme;
    final recents = ref.watch(recentsProvider);
    String normalize(String text) =>
        text.toLowerCase().replaceAll('×', 'x').replaceAll(' ', '');
    final query = normalize(_query);
    final shown = [
      for (final preset in [...presets, ?_custom])
        if ((_region == Region.popular
                ? preset.region != Region.sizes || query.isNotEmpty
                : preset.region == _region) &&
            normalize(
              '${preset.name} ${preset.detail} ${preset.dimensions}',
            ).contains(query))
          preset,
    ];
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyO, control: true): _pick,
        const SingleActivator(LogicalKeyboardKey.keyO, meta: true): _pick,
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          appBar: AppBar(
            toolbarHeight: 65,
            titleSpacing: 24,
            title: const _Wordmark(),
            actions: [
              Padding(
                padding: const EdgeInsetsDirectional.only(end: 24),
                child: Tooltip(
                  message: 'Photos and edits stay on this device.',
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.lock_outline, size: 17, color: colors.primary),
                      const SizedBox(width: 7),
                      Text(
                        'On device',
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
            bottom: PreferredSize(
              preferredSize: const Size.fromHeight(1),
              child: Divider(height: 1, color: colors.outlineVariant),
            ),
          ),
          body: SafeArea(
            top: false,
            child: LayoutBuilder(
              builder: (context, viewport) {
                final wide = viewport.maxWidth >= 840;
                final horizontal = viewport.maxWidth >= 1200
                    ? 44.0
                    : viewport.maxWidth >= 600
                    ? 28.0
                    : 18.0;
                final thumbnails = _Recents(
                  value: recents,
                  onOpen: (id) => context.push('/edit/$id'),
                  onRemove: _remove,
                );
                final steps = WorkflowSteps(step: 0);
                final catalog = Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Document format',
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Choose your issuing authority’s format or a size-only template.',
                      style: TextStyle(color: colors.onSurfaceVariant),
                    ),
                    const SizedBox(height: 15),
                    TextField(
                      onChanged: (text) => setState(() {
                        _query = text.trim().toLowerCase();
                        if (_query.isNotEmpty) _region = Region.popular;
                      }),
                      decoration: const InputDecoration(
                        prefixIcon: Icon(Icons.search),
                        labelText: 'Find a country or size',
                      ),
                    ),
                    const SizedBox(height: 10),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          for (final region in Region.values)
                            Padding(
                              padding: const EdgeInsetsDirectional.only(end: 8),
                              child: FilterChip(
                                label: Text(region.label),
                                selected: region == _region,
                                showCheckmark: false,
                                onSelected: (_) =>
                                    setState(() => _region = region),
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                    if (shown.isEmpty && _region != Region.custom)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 20),
                        child: Text('No formats match this search.'),
                      ),
                    for (final preset in shown)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: _PresetTile(
                          preset: preset,
                          selected: _preset.id == preset.id,
                          select: () => setState(() => _preset = preset),
                        ),
                      ),
                    if (_region == Region.custom)
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: TextButton.icon(
                          onPressed: _configure,
                          icon: const Icon(Icons.tune),
                          label: Text(
                            _custom == null
                                ? 'Set custom dimensions'
                                : 'Edit custom dimensions',
                          ),
                        ),
                      ),
                  ],
                );
                return SingleChildScrollView(
                  padding: EdgeInsets.fromLTRB(
                    horizontal,
                    wide ? 30 : 22,
                    horizontal,
                    30,
                  ),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1192),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: steps,
                          ),
                          const SizedBox(height: 23),
                          Text(
                            'Passport photo studio',
                            style:
                                (wide
                                        ? theme.textTheme.displaySmall
                                        : theme.textTheme.headlineMedium)
                                    ?.copyWith(
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: -1.15,
                                    ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'Prepare a document photo, then save a digital file or a print sheet.',
                            style: theme.textTheme.bodyLarge?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 26),
                          if (_busy)
                            const Padding(
                              padding: EdgeInsets.only(bottom: 12),
                              child: LinearProgressIndicator(
                                semanticsLabel: 'Opening photo',
                              ),
                            ),
                          if (wide)
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  flex: 13,
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      _entry(colors),
                                      const SizedBox(height: 30),
                                      catalog,
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 28),
                                Expanded(
                                  flex: 9,
                                  child: PresetPlate(preset: _preset),
                                ),
                              ],
                            )
                          else ...[
                            _entry(colors),
                            const SizedBox(height: 28),
                            catalog,
                            const SizedBox(height: 20),
                            PresetPlate(preset: _preset),
                          ],
                          const SizedBox(height: 28),
                          thumbnails,
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _entry(ColorScheme colors) => LayoutBuilder(
    builder: (context, constraints) {
      final desktop =
          kIsWeb ||
          (defaultTargetPlatform != TargetPlatform.android &&
              defaultTargetPlatform != TargetPlatform.iOS);
      final take = _EntryAction(
        icon: Icons.photo_camera_outlined,
        title: 'Take photo',
        detail: 'Guided camera',
        onTap: _busy ? null : _capture,
        primary: false,
      );
      final action = _EntryAction(
        icon: Icons.file_upload_outlined,
        title: 'Import photo',
        detail: desktop ? 'Browse or drop a file' : 'Open your photo library',
        onTap: _busy ? null : _pick,
        primary: true,
        hovered: _over,
      );
      final drop = !desktop
          ? action
          : DropTarget(
              onDragEntered: (_) => setState(() => _over = true),
              onDragExited: (_) => setState(() => _over = false),
              onDragDone: (detail) {
                setState(() => _over = false);
                if (detail.files.isNotEmpty) _open(detail.files.first);
              },
              child: action,
            );
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(flex: 6, child: drop),
          const SizedBox(width: 12),
          Expanded(flex: 5, child: take),
        ],
      );
    },
  );
}

class _Wordmark extends StatelessWidget {
  const _Wordmark();

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            color: colors.primary,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Padding(
            padding: const EdgeInsets.all(7),
            child: Icon(
              Icons.center_focus_weak_outlined,
              size: 21,
              color: colors.onPrimary,
            ),
          ),
        ),
        const SizedBox(width: 10),
        const Text(
          'PortraitFlow',
          style: TextStyle(fontWeight: FontWeight.w700, letterSpacing: -.55),
        ),
      ],
    );
  }
}

class WorkflowSteps extends StatelessWidget {
  const WorkflowSteps({super.key, required this.step});
  final int step;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    const labels = ['Photo', 'Edit', 'Export'];
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < labels.length; i++) ...[
          if (i > 0)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: SizedBox(
                width: 12,
                child: Divider(color: colors.outlineVariant),
              ),
            ),
          Semantics(
            selected: step == i,
            label: 'Step ${i + 1}: ${labels[i]}',
            excludeSemantics: true,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 22,
                  height: 22,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: step == i
                        ? colors.primary
                        : colors.surfaceContainerHighest,
                  ),
                  child: Text(
                    '${i + 1}',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: step == i
                          ? colors.onPrimary
                          : colors.onSurfaceVariant,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  labels[i],
                  style: TextStyle(
                    color: step == i ? colors.primary : colors.onSurfaceVariant,
                    fontWeight: step == i ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _EntryAction extends StatelessWidget {
  const _EntryAction({
    required this.icon,
    required this.title,
    required this.detail,
    required this.onTap,
    required this.primary,
    this.hovered = false,
  });
  final IconData icon;
  final String title, detail;
  final VoidCallback? onTap;
  final bool primary, hovered;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), colors = theme.colorScheme;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(16),
      side: BorderSide(color: primary ? colors.primary : colors.outlineVariant),
    );
    final ink = primary ? colors.onPrimaryContainer : colors.onSurface;
    return Semantics(
      button: true,
      child: Material(
        shape: shape,
        clipBehavior: Clip.antiAlias,
        color: primary
            ? (hovered ? colors.secondaryContainer : colors.primaryContainer)
            : colors.surfaceContainerLow,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  icon,
                  size: 25,
                  color: primary ? colors.onPrimaryContainer : colors.primary,
                ),
                const SizedBox(height: 12),
                Text(
                  title,
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: ink,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  detail,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: primary ? ink : colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PresetTile extends StatelessWidget {
  const _PresetTile({
    required this.preset,
    required this.selected,
    required this.select,
  });
  final DocumentPreset preset;
  final bool selected;
  final VoidCallback select;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), colors = theme.colorScheme;
    return Semantics(
      selected: selected,
      child: Material(
        color: selected ? colors.secondaryContainer : colors.surface,
        borderRadius: BorderRadius.circular(10),
        child: ListTile(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: BorderSide(
              color: selected ? colors.primary : colors.outlineVariant,
            ),
          ),
          contentPadding: const EdgeInsets.symmetric(horizontal: 13),
          leading: Icon(
            selected ? Icons.radio_button_checked : Icons.radio_button_off,
            color: selected ? colors.primary : colors.onSurfaceVariant,
            size: 20,
          ),
          title: Text(
            preset.name,
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          subtitle: Text(
            preset.detail,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall,
          ),
          trailing: preset.name == preset.dimensions
              ? null
              : Text(
                  preset.dimensions,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
          onTap: select,
        ),
      ),
    );
  }
}

class PresetPlate extends StatelessWidget {
  const PresetPlate({super.key, required this.preset});
  final DocumentPreset preset;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), colors = theme.colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        border: Border.all(color: colors.outlineVariant),
        borderRadius: BorderRadius.circular(18),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(17),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 17, 18, 15),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          preset.name,
                          style: theme.textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          preset.detail,
                          style: TextStyle(color: colors.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                  Icon(Icons.straighten_rounded, color: colors.primary),
                ],
              ),
            ),
            Semantics(
              label: '${preset.dimensions} framing drawing.',
              child: SizedBox(
                height: 266,
                child: CustomPaint(painter: _Blueprint(preset)),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(17),
              child: Wrap(
                spacing: 22,
                runSpacing: 12,
                children: [
                  if (preset.headMin != null)
                    _Measure(
                      preset.excludeHair ? 'Skull to chin' : 'Crown to chin',
                      preset.headRange,
                    ),
                  if (preset.crownGapMm != null)
                    _Measure('Crown from top', preset.crownRange),
                  if (preset.eyeMinMm != null)
                    _Measure('Eyes from bottom', preset.eyeRange),
                  if (preset.region != Region.sizes)
                    _Measure(
                      'Background',
                      preset.backgroundRule ??
                          '#${(preset.background & 0xffffff).toRadixString(16).padLeft(6, '0').toUpperCase()}',
                    ),
                  if (preset.region == Region.sizes)
                    const Text('No document framing or background rules.'),
                ],
              ),
            ),
            if (preset.captureNote case final note?)
              Padding(
                padding: const EdgeInsets.fromLTRB(17, 0, 17, 17),
                child: Text(
                  note,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _Measure extends StatelessWidget {
  const _Measure(this.label, this.value);
  final String label, value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          value,
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );
  }
}

class _Blueprint extends CustomPainter {
  const _Blueprint(this.preset);
  final DocumentPreset preset;

  @override
  void paint(Canvas canvas, Size size) {
    const field = Color(0xff1b3447),
        grid = Color(0xff355268),
        blue = Color(0xffa8d8f5);
    canvas.drawRect(Offset.zero & size, Paint()..color = field);
    final faint = Paint()
      ..color = grid
      ..strokeWidth = .6;
    for (var x = size.width % 16 / 2; x < size.width; x += 16) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), faint);
    }
    for (double y = 5; y < size.height; y += 16) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), faint);
    }
    final ratio = preset.aspectRatio;
    final h = math.min(180.0, (size.width - 84) / ratio);
    final w = h * ratio;
    final r = Rect.fromLTWH((size.width - w) / 2 - 9, 30 + (180 - h) / 2, w, h);
    final ink = Paint()
      ..color = blue
      ..strokeWidth = 1.1
      ..style = PaintingStyle.stroke;
    canvas.drawRect(r, Paint()..color = const Color(0xff24435a));
    canvas.drawRect(r, ink);
    final center = r.center.dx;
    if (preset.targetHeadRatio case final headRatio?) {
      _drawPortrait(canvas, r, ink, headRatio);
    }
    final y = r.bottom + 17, x = r.right + 16;
    canvas.drawLine(Offset(r.left, y), Offset(r.right, y), ink);
    for (final end in [r.left, r.right]) {
      canvas.drawLine(Offset(end, y - 4), Offset(end, y + 4), ink);
    }
    canvas.drawLine(Offset(x, r.top), Offset(x, r.bottom), ink);
    for (final end in [r.top, r.bottom]) {
      canvas.drawLine(Offset(x - 4, end), Offset(x + 4, end), ink);
    }
    void tag(String label, Offset p, {bool vertical = false}) {
      final text = TextPainter(
        text: TextSpan(
          text: label,
          style: const TextStyle(
            color: Color(0xffe3f5ff),
            fontFamily: 'Inter',
            fontSize: 11,
            fontWeight: FontWeight.w600,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      canvas.save();
      canvas.translate(p.dx, p.dy);
      if (vertical) canvas.rotate(-math.pi / 2);
      text.paint(canvas, Offset(-text.width / 2, 0));
      canvas.restore();
      text.dispose();
    }

    tag('${mm(preset.size.widthMm)} mm', Offset(center, y + 8));
    tag(
      '${mm(preset.size.heightMm)} mm',
      Offset(x + 7, r.center.dy),
      vertical: true,
    );
  }

  void _drawPortrait(Canvas canvas, Rect r, Paint ink, double headRatio) {
    final w = r.width, h = r.height, center = r.center.dx;
    final crown = r.top + h * preset.targetCrownFromTop;
    final head = h * headRatio, chin = crown + head;
    final xRadius = math.min(w * .28, head * .32);
    final face = Path()
      ..moveTo(center, crown)
      ..cubicTo(
        center - xRadius,
        crown,
        center - xRadius,
        crown + head * .26,
        center - xRadius,
        crown + head * .44,
      )
      ..cubicTo(
        center - xRadius,
        crown + head * .74,
        center - xRadius * .50,
        chin,
        center,
        chin,
      )
      ..cubicTo(
        center + xRadius * .50,
        chin,
        center + xRadius,
        crown + head * .74,
        center + xRadius,
        crown + head * .44,
      )
      ..cubicTo(
        center + xRadius,
        crown + head * .26,
        center + xRadius,
        crown,
        center,
        crown,
      )
      ..close();
    canvas.save();
    canvas.clipRect(r);
    canvas.drawPath(face, Paint()..color = const Color(0xff31566f));
    canvas.drawPath(face, ink);
    canvas.drawPath(
      Path()
        ..moveTo(center - xRadius * .45, chin - head * .04)
        ..quadraticBezierTo(
          center - xRadius * .64,
          chin + head * .08,
          center - xRadius,
          chin + head * .08,
        )
        ..quadraticBezierTo(r.left + 6, chin + head * .1, r.left, r.bottom)
        ..moveTo(center + xRadius * .45, chin - head * .04)
        ..quadraticBezierTo(
          center + xRadius * .64,
          chin + head * .08,
          center + xRadius,
          chin + head * .08,
        )
        ..quadraticBezierTo(r.right - 6, chin + head * .1, r.right, r.bottom),
      ink,
    );
    if (preset.eyeMinMm != null) {
      final y1 = r.bottom - preset.eyeMaxMm! / preset.size.heightMm * h;
      final y2 = r.bottom - preset.eyeMinMm! / preset.size.heightMm * h;
      canvas.drawRect(
        Rect.fromLTRB(r.left, y1, r.right, y2),
        Paint()..color = const Color(0x337fb5d9),
      );
      _dash(
        canvas,
        Offset(r.left, (y1 + y2) / 2),
        Offset(r.right, (y1 + y2) / 2),
        ink,
      );
    }
    _dash(canvas, Offset(center, r.top), Offset(center, r.bottom), ink);
    canvas.restore();
  }

  void _dash(Canvas canvas, Offset a, Offset b, Paint p) {
    final span = (b - a).distance;
    final unit = (b - a) / span;
    for (double d = 0; d < span; d += 8) {
      canvas.drawLine(a + unit * d, a + unit * math.min(span, d + 4), p);
    }
  }

  @override
  bool shouldRepaint(_Blueprint oldDelegate) => oldDelegate.preset != preset;
}

class _Recents extends StatelessWidget {
  const _Recents({
    required this.value,
    required this.onOpen,
    required this.onRemove,
  });
  final AsyncValue<List<RecentProject>> value;
  final ValueChanged<String> onOpen;
  final ValueChanged<RecentProject> onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Divider(height: 1),
        const SizedBox(height: 18),
        Text(
          'Recent projects',
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 8),
        value.when(
          loading: () => const LinearProgressIndicator(),
          error: (_, _) => const Text('Local projects could not be loaded.'),
          data: (items) => items.isEmpty
              ? Text(
                  'Imported photos and their edits appear here.',
                  style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
                )
              : SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (final project in items)
                        Padding(
                          padding: const EdgeInsetsDirectional.only(end: 10),
                          child: SizedBox(
                            width: 250,
                            child: ListTile(
                              tileColor: theme.colorScheme.surfaceContainerLow,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                              leading: ClipRRect(
                                borderRadius: BorderRadius.circular(5),
                                child: Image.memory(
                                  project.thumb,
                                  width: 38,
                                  height: 46,
                                  fit: BoxFit.cover,
                                ),
                              ),
                              title: Text(
                                project.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              subtitle: Text(project.preset.name),
                              trailing: PopupMenuButton<String>(
                                tooltip: 'Project actions',
                                onSelected: (_) => onRemove(project),
                                itemBuilder: (_) => const [
                                  PopupMenuItem(
                                    value: 'delete',
                                    child: Text('Delete project'),
                                  ),
                                ],
                              ),
                              onTap: () => onOpen(project.id),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
        ),
      ],
    );
  }
}

class CustomPresetDialog extends StatefulWidget {
  const CustomPresetDialog({super.key, this.initial});
  final DocumentPreset? initial;

  @override
  State<CustomPresetDialog> createState() => _CustomPresetDialogState();
}

class _CustomPresetDialogState extends State<CustomPresetDialog> {
  final _form = GlobalKey<FormState>();
  late final fields = [
    TextEditingController(text: widget.initial?.name ?? 'Custom document'),
    TextEditingController(text: mm(widget.initial?.size.widthMm ?? 35)),
    TextEditingController(text: mm(widget.initial?.size.heightMm ?? 45)),
    TextEditingController(text: mm((widget.initial?.headMin ?? .70) * 100)),
    TextEditingController(text: mm((widget.initial?.headMax ?? .80) * 100)),
    TextEditingController(
      text: widget.initial?.eyeMinMm == null
          ? ''
          : mm(widget.initial!.eyeMinMm!),
    ),
    TextEditingController(
      text: widget.initial?.eyeMaxMm == null
          ? ''
          : mm(widget.initial!.eyeMaxMm!),
    ),
    TextEditingController(
      text: (widget.initial?.background ?? 0xffffffff)
          .toRadixString(16)
          .substring(2)
          .toUpperCase(),
    ),
  ];
  bool inches = false;
  String? _error;

  @override
  void dispose() {
    for (final field in fields) {
      field.dispose();
    }
    super.dispose();
  }

  void _submit() {
    double? n(int i) => double.tryParse(fields[i].text.trim());
    final w = n(1),
        h = n(2),
        low = n(3),
        high = n(4),
        eyesLow = n(5),
        eyesHigh = n(6);
    final factor = inches ? 25.4 : 1.0;
    final bg = parseSwatch(fields[7].text);
    bool dim(double? x) =>
        x != null && x.isFinite && x * factor >= 10 && x * factor <= 150;
    final eyesEmpty =
        fields[5].text.trim().isEmpty && fields[6].text.trim().isEmpty;
    if (fields.first.text.trim().isEmpty ||
        !dim(w) ||
        !dim(h) ||
        low == null ||
        high == null ||
        !low.isFinite ||
        !high.isFinite ||
        low <= 0 ||
        high < low ||
        high > 100 ||
        bg == null ||
        (!eyesEmpty &&
            (eyesLow == null ||
                eyesHigh == null ||
                !eyesLow.isFinite ||
                !eyesHigh.isFinite ||
                eyesLow < 0 ||
                eyesHigh < eyesLow ||
                eyesHigh > h!))) {
      setState(
        () => _error =
            'Enter a name, dimensions from 10 to 150 mm, ordered bounds, and a six-digit color. Leave both eye fields blank to skip that guide.',
      );
      return;
    }
    Navigator.of(context).pop(
      DocumentPreset(
        'custom',
        fields.first.text.trim(),
        'Custom document',
        Region.custom,
        PhysicalSize(w! * factor, h! * factor),
        low / 100,
        high / 100,
        eyesLow == null ? null : eyesLow * factor,
        eyesHigh == null ? null : eyesHigh * factor,
        bg,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final unit = inches ? 'in' : 'mm';
    Widget field(int i, String label, {bool numeric = true}) => Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: TextFormField(
        controller: fields[i],
        decoration: InputDecoration(labelText: label),
        keyboardType: numeric
            ? const TextInputType.numberWithOptions(decimal: true)
            : TextInputType.text,
      ),
    );
    return AlertDialog(
      scrollable: true,
      title: const Text('Custom document format'),
      content: SizedBox(
        width: 360,
        child: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              field(0, 'Name', numeric: false),
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(value: false, label: Text('Millimeters')),
                    ButtonSegment(value: true, label: Text('Inches')),
                  ],
                  selected: {inches},
                  onSelectionChanged: (v) => setState(() {
                    final next = v.single;
                    if (next == inches) return;
                    for (final i in [1, 2, 5, 6]) {
                      final value = double.tryParse(fields[i].text);
                      if (value != null) {
                        fields[i].text = (next ? value / 25.4 : value * 25.4)
                            .toStringAsPrecision(9);
                      }
                    }
                    inches = next;
                  }),
                ),
              ),
              Row(
                children: [
                  Expanded(child: field(1, 'Width ($unit)')),
                  const SizedBox(width: 8),
                  Expanded(child: field(2, 'Height ($unit)')),
                ],
              ),
              Row(
                children: [
                  Expanded(child: field(3, 'Min. head %')),
                  const SizedBox(width: 8),
                  Expanded(child: field(4, 'Max. head %')),
                ],
              ),
              Row(
                children: [
                  Expanded(child: field(5, 'Min. eyes ($unit)')),
                  const SizedBox(width: 8),
                  Expanded(child: field(6, 'Max. eyes ($unit)')),
                ],
              ),
              field(7, 'Background hex', numeric: false),
              if (_error case final message?)
                Text(
                  message,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _submit, child: const Text('Use format')),
      ],
    );
  }
}

int? parseSwatch(String text) {
  final hex = text.trim().replaceFirst(RegExp(r'^#'), '');
  if (!RegExp(r'^[0-9a-fA-F]{6}$').hasMatch(hex)) return null;
  return 0xff000000 | int.parse(hex, radix: 16);
}
