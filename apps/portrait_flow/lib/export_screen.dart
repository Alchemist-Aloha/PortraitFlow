import 'dart:async';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, kIsWeb, TargetPlatform;
import 'package:flutter/services.dart';
import 'package:gal/gal.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdf/pdf.dart';
import 'package:print_sheet_composer/print_sheet_composer.dart';
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';

import 'download_stub.dart' if (dart.library.js_interop) 'download_web.dart';
import 'home_screen.dart' show WorkflowSteps;
import 'photo_worker.dart';
import 'studio.dart';

enum _Format {
  pdf('PDF', 'pdf', 'application/pdf'),
  png('PNG', 'png', 'image/png'),
  jpeg('JPEG', 'jpg', 'image/jpeg');

  const _Format(this.label, this.extension, this.mime);
  final String label, extension, mime;
}

const _papers = <String, PhysicalSize>{
  '4 × 6 in': PhysicalSize.photo4x6,
  '5 × 7 in': PhysicalSize.photo5x7,
  '3R': PhysicalSize.photo3r,
  'A4': PhysicalSize.a4,
  'A5': PhysicalSize.a5,
  'US Letter': PhysicalSize.usLetter,
};

Future<Uint8List> _file(
  Uint8List photo,
  SheetLayoutPlan? plan,
  int dpi,
  int quality,
  _Format format,
) async {
  return (await runPhotoTask('export', [
        photo,
        plan == null
            ? null
            : [
                plan.sheetSize.widthMm,
                plan.sheetSize.heightMm,
                [
                  for (final p in plan.placements)
                    [p.xMm, p.yMm, p.widthMm, p.heightMm, p.isRotated90],
                ],
                [
                  for (final m in plan.cutMarks)
                    [m.x1Mm, m.y1Mm, m.x2Mm, m.y2Mm],
                ],
              ],
        dpi,
        quality,
        format.name,
      ])).single
      as Uint8List;
}

class ExportScreen extends StatefulWidget {
  const ExportScreen({
    super.key,
    required this.presetName,
    required this.photoSize,
    required this.renderPhoto,
    this.printOnOpen = false,
  });
  final String presetName;
  final PhysicalSize photoSize;
  final Future<Uint8List> Function(int dpi) renderPhoto;
  final bool printOnOpen;

  @override
  State<ExportScreen> createState() => _ExportScreenState();
}

class _ExportScreenState extends State<ExportScreen> {
  final _actions = GlobalKey();
  String _paper = _papers.keys.first;
  PhysicalSize _custom = const PhysicalSize(160, 220);
  bool _sheet = true, _marks = true, _marginGuides = false, _busy = false;
  var _orientation = SheetOrientation.auto;
  int _dpi = 300, _quality = 92;
  int? _byteCount;
  bool _fileEstimateFailed = false;
  double _margin = 3, _gutter = 2;
  _Format _format = _Format.pdf;
  late Future<Uint8List> _photo;
  Timer? _estimateTimer;
  int _revision = 0;

  bool get _photosSupported =>
      !kIsWeb &&
      switch (defaultTargetPlatform) {
        TargetPlatform.android ||
        TargetPlatform.iOS ||
        TargetPlatform.macOS ||
        TargetPlatform.windows => true,
        _ => false,
      };
  bool get _diskSupported =>
      kIsWeb ||
      switch (defaultTargetPlatform) {
        TargetPlatform.linux ||
        TargetPlatform.macOS ||
        TargetPlatform.windows => true,
        _ => false,
      };
  bool get _shareSupported =>
      kIsWeb || defaultTargetPlatform != TargetPlatform.linux;
  PhysicalSize get _paperSize => _papers[_paper] ?? _custom;
  SheetLayoutPlan get _plan => PrintSheetSolver.solve(
    paperSize: _paperSize,
    itemSize: widget.photoSize,
    safeMarginMm: _margin,
    gutterMm: _gutter,
    includeCutMarks: _marks,
    orientation: _orientation,
  );

  @override
  void initState() {
    super.initState();
    _photo = widget.renderPhoto(_dpi);
    if (widget.printOnOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _print();
      });
    }
  }

  @override
  void dispose() {
    _estimateTimer?.cancel();
    super.dispose();
  }

  void _change(VoidCallback change, {bool estimate = false}) {
    setState(change);
    if (estimate || !_sheet) _estimate();
  }

  void _estimate() {
    _estimateTimer?.cancel();
    final revision = ++_revision;
    if (_sheet) return;
    final photo = _photo, quality = _quality, dpi = _dpi, format = _format;
    setState(() {
      _byteCount = null;
      _fileEstimateFailed = false;
    });
    _estimateTimer = Timer(const Duration(milliseconds: 160), () async {
      try {
        final bytes = await photo;
        final result = format == _Format.png
            ? bytes
            : await _file(bytes, null, dpi, quality, format);
        if (mounted && revision == _revision) {
          setState(() => _byteCount = result.length);
        }
      } catch (_) {
        if (mounted && revision == _revision) {
          setState(() => _fileEstimateFailed = true);
        }
      }
    });
  }

  Future<Uint8List> _encode(_Format format, SheetLayoutPlan? plan) async {
    final dpi = _dpi, quality = _quality;
    final photo = await _photo;
    if (format == _Format.png && plan == null) return photo;
    return _file(photo, plan, dpi, quality, format);
  }

  String _name(_Format format) =>
      'PortraitFlow-${_sheet ? 'sheet' : 'photo'}.${format.extension}';

  Future<void> _output(Future<void> Function() action) async {
    if (_busy || (_sheet && _plan.copyCount == 0)) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (_) {
      if (mounted) {
        _message(
          'Could not complete the export. Try another output format or destination.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() => _output(() async {
    final format = _format, name = _name(format);
    final plan = _sheet ? _plan : null;
    if (kIsWeb) {
      final bytes = await _encode(format, plan);
      download(bytes, name, format.mime);
      return;
    }
    final location = await getSaveLocation(
      suggestedName: name,
      acceptedTypeGroups: [
        XTypeGroup(
          label: format.label,
          extensions: [format.extension],
          mimeTypes: [format.mime],
        ),
      ],
    );
    if (location == null) return;
    final bytes = await _encode(format, plan);
    await XFile.fromData(
      bytes,
      name: name,
      mimeType: format.mime,
    ).saveTo(location.path);
    if (mounted) _message('Saved $name');
  });

  Future<void> _savePhotos() => _output(() async {
    if (!await Gal.hasPermission(toAlbum: true) &&
        !await Gal.requestPermission(toAlbum: true)) {
      if (mounted) {
        _message(
          'Allow photo library access in system settings to save this image.',
        );
      }
      return;
    }
    await Gal.putImageBytes(
      await _encode(_Format.jpeg, _sheet ? _plan : null),
      album: 'PortraitFlow',
      name: 'PortraitFlow-${DateTime.now().millisecondsSinceEpoch}',
    );
    if (mounted) _message('Saved to the PortraitFlow album.');
  });

  Future<void> _share() => _output(() async {
    final format = _format, name = _name(format);
    final render = _actions.currentContext?.findRenderObject();
    final bounds = render is RenderBox && render.hasSize
        ? render.localToGlobal(Offset.zero) & render.size
        : null;
    final bytes = await _encode(format, _sheet ? _plan : null);
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile.fromData(bytes, mimeType: format.mime, name: name)],
        fileNameOverrides: [name],
        sharePositionOrigin: bounds,
      ),
    );
  });

  Future<void> _print() async {
    if (!_sheet || _busy || _plan.copyCount == 0) return;
    final actualSize = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Print at actual size'),
        content: const Text(
          'In the print dialog, select 100% or Actual Size. Turn off Fit to Page to keep the document dimensions.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Open print dialog'),
          ),
        ],
      ),
    );
    if (actualSize != true || !mounted) return;
    await _output(() async {
      final plan = _plan;
      final bytes = await _encode(_Format.pdf, plan);
      await Printing.layoutPdf(
        onLayout: (_) => bytes,
        name: _name(_Format.pdf),
        dynamicLayout: false,
        format: PdfPageFormat(plan.sheetSize.widthPt, plan.sheetSize.heightPt),
      );
    });
  }

  void _message(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  Future<void> _customPaper() async {
    final result = await showDialog<PhysicalSize>(
      context: context,
      builder: (_) => _PaperDialog(_custom),
    );
    if (mounted && result != null) {
      _change(() {
        _custom = result;
        _paper = 'Custom';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final plan = _sheet ? _plan : null;
    final size = plan?.sheetSize ?? widget.photoSize;
    final measure =
        '${size.widthPx(_dpi)} × ${size.heightPx(_dpi)} px at $_dpi DPI';
    final count = plan?.copyCount ?? 1;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyP, control: true): _print,
        const SingleActivator(LogicalKeyboardKey.keyP, meta: true): _print,
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          appBar: AppBar(title: Text(_sheet ? 'Print sheet' : 'Digital photo')),
          body: SafeArea(
            top: false,
            child: LayoutBuilder(
              builder: (context, viewport) {
                final wide = viewport.maxWidth >= 840;
                final preview = Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Wrap(
                      spacing: 16,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          'Preview',
                          style: theme.textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          _sheet
                              ? '$_paper  ·  $count ${count == 1 ? 'copy' : 'copies'}  ·  $measure'
                              : measure,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      height: wide
                          ? (viewport.maxHeight - 170)
                                .clamp(310, 650)
                                .toDouble()
                          : 323,
                      child: FutureBuilder<Uint8List>(
                        future: _photo,
                        builder: (context, snapshot) {
                          final photo = snapshot.data;
                          return DecoratedBox(
                            decoration: BoxDecoration(
                              color: theme.colorScheme.surfaceContainerHigh,
                              borderRadius: BorderRadius.circular(16),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.all(25),
                              child: photo == null
                                  ? Center(
                                      child: snapshot.hasError
                                          ? const Text(
                                              'Could not render the portrait.',
                                            )
                                          : const CircularProgressIndicator(),
                                    )
                                  : _PaperPreview(
                                      size: size,
                                      plan: plan,
                                      bytes: photo,
                                      margin: _marginGuides ? _margin : 0,
                                    ),
                            ),
                          );
                        },
                      ),
                    ),
                    if (count == 0)
                      const Padding(
                        padding: EdgeInsets.only(top: 12),
                        child: Text(
                          'The photo does not fit. Choose larger paper or reduce the margins.',
                        ),
                      ),
                  ],
                );
                return SingleChildScrollView(
                  padding: EdgeInsets.fromLTRB(
                    wide ? 30 : 16,
                    14,
                    wide ? 30 : 16,
                    24,
                  ),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1230),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: WorkflowSteps(step: 2),
                          ),
                          const SizedBox(height: 16),
                          Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: SegmentedButton<bool>(
                              segments: const [
                                ButtonSegment(
                                  value: true,
                                  icon: Icon(Icons.print_outlined),
                                  label: Text('Print sheet'),
                                ),
                                ButtonSegment(
                                  value: false,
                                  icon: Icon(Icons.image_outlined),
                                  label: Text('Digital single'),
                                ),
                              ],
                              showSelectedIcon: false,
                              selected: {_sheet},
                              onSelectionChanged: (v) => _change(() {
                                _sheet = v.single;
                                _format = _sheet ? _Format.pdf : _Format.jpeg;
                              }, estimate: true),
                            ),
                          ),
                          const SizedBox(height: 22),
                          if (wide)
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(child: preview),
                                const SizedBox(width: 27),
                                SizedBox(width: 330, child: _settings(count)),
                              ],
                            )
                          else ...[
                            preview,
                            const SizedBox(height: 22),
                            _settings(count),
                          ],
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

  Widget _settings(int copies) {
    final theme = Theme.of(context);
    final active = !_busy && copies > 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          _sheet ? 'Sheet settings' : 'File settings',
          style: theme.textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          '${widget.presetName} · ${mm(widget.photoSize.widthMm)} × ${mm(widget.photoSize.heightMm)} mm',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 12),
        if (_sheet) ...[
          DropdownMenu<String>(
            expandedInsets: EdgeInsets.zero,
            initialSelection: _paper,
            key: ValueKey(_paper),
            label: const Text('Paper size'),
            dropdownMenuEntries: [
              for (final entry in _papers.entries)
                DropdownMenuEntry(value: entry.key, label: entry.key),
              const DropdownMenuEntry(value: 'Custom', label: 'Custom size…'),
            ],
            onSelected: (paper) {
              if (paper == 'Custom') {
                _customPaper();
              } else if (paper != null) {
                _change(() => _paper = paper);
              }
            },
          ),
          if (_paper == 'Custom')
            TextButton(
              onPressed: _customPaper,
              child: Text(
                'Edit ${mm(_custom.widthMm)} × ${mm(_custom.heightMm)} mm',
              ),
            ),
          const SizedBox(height: 10),
          DropdownMenu<SheetOrientation>(
            expandedInsets: EdgeInsets.zero,
            initialSelection: _orientation,
            label: const Text('Orientation'),
            dropdownMenuEntries: const [
              DropdownMenuEntry(
                value: SheetOrientation.auto,
                label: 'Automatic',
              ),
              DropdownMenuEntry(
                value: SheetOrientation.portrait,
                label: 'Portrait',
              ),
              DropdownMenuEntry(
                value: SheetOrientation.landscape,
                label: 'Landscape',
              ),
            ],
            onSelected: (v) {
              if (v != null) _change(() => _orientation = v);
            },
          ),
          const SizedBox(height: 12),
          _range(
            'Safe margin',
            _margin,
            10,
            20,
            '${mm(_margin)} mm',
            (v) => _change(() => _margin = v),
          ),
          _range(
            'Gutter',
            _gutter,
            5,
            10,
            '${mm(_gutter)} mm',
            (v) => _change(() => _gutter = v),
          ),
          SwitchListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: const Text('Cut marks'),
            value: _marks,
            onChanged: (v) => _change(() => _marks = v),
          ),
          SwitchListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: const Text('Show margins in preview'),
            value: _marginGuides,
            onChanged: (v) => _change(() => _marginGuides = v),
          ),
        ],
        const SizedBox(height: 8),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            SegmentedButton<int>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: 300, label: Text('300 DPI')),
                ButtonSegment(value: 600, label: Text('600 DPI')),
              ],
              selected: {_dpi},
              onSelectionChanged: _busy
                  ? null
                  : (v) {
                      if (_dpi == v.single) return;
                      _change(() {
                        _dpi = v.single;
                        _photo = widget.renderPhoto(_dpi);
                      });
                    },
            ),
            SegmentedButton<_Format>(
              showSelectedIcon: false,
              segments: [
                for (final format in _Format.values)
                  if (_sheet || format != _Format.pdf)
                    ButtonSegment(value: format, label: Text(format.label)),
              ],
              selected: {_format},
              onSelectionChanged: _busy
                  ? null
                  : (v) => _change(() => _format = v.single),
            ),
          ],
        ),
        if (!_sheet) ...[
          if (_format == _Format.jpeg)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: _range(
                'JPEG quality',
                _quality.toDouble() - 30,
                70,
                70,
                '$_quality%',
                (v) => _change(() => _quality = v.round() + 30),
              ),
            ),
          Text(
            _fileEstimateFailed
                ? 'File size could not be calculated.'
                : _byteCount == null
                ? 'Calculating file size…'
                : '${(_byteCount! / 1000).toStringAsFixed(1)} KB',
            style: theme.textTheme.labelLarge,
          ),
        ],
        const SizedBox(height: 14),
        if (_busy)
          const LinearProgressIndicator(semanticsLabel: 'Preparing export'),
        Wrap(
          key: _actions,
          spacing: 8,
          runSpacing: 8,
          children: [
            if (_diskSupported)
              FilledButton.icon(
                onPressed: active ? _save : null,
                icon: const Icon(Icons.download_outlined),
                label: Text(kIsWeb ? 'Download' : 'Save to disk'),
              ),
            if (_sheet)
              FilledButton.tonalIcon(
                onPressed: active ? _print : null,
                icon: const Icon(Icons.print_outlined),
                label: const Text('Print'),
              ),
            if (_photosSupported)
              FilledButton.tonalIcon(
                onPressed: active ? _savePhotos : null,
                icon: const Icon(Icons.photo_library_outlined),
                label: const Text('Save to Photos'),
              ),
            if (_shareSupported)
              OutlinedButton.icon(
                onPressed: active ? _share : null,
                icon: const Icon(Icons.ios_share_outlined),
                label: const Text('Share'),
              ),
          ],
        ),
        if (_sheet)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(
              'Print at 100% Actual Size, not Fit to Page.',
              style: theme.textTheme.bodySmall,
            ),
          ),
      ],
    );
  }

  Widget _range(
    String label,
    double value,
    double max,
    int divisions,
    String display,
    ValueChanged<double> changed,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        children: [
          Expanded(child: Text(label)),
          Text(display),
        ],
      ),
      Slider(
        value: value,
        max: max,
        divisions: divisions,
        onChanged: _busy ? null : changed,
        label: display,
        semanticFormatterCallback: (_) => '$label $display',
      ),
    ],
  );
}

class _PaperPreview extends StatelessWidget {
  const _PaperPreview({
    required this.size,
    required this.plan,
    required this.bytes,
    required this.margin,
  });
  final PhysicalSize size;
  final SheetLayoutPlan? plan;
  final Uint8List bytes;
  final double margin;

  @override
  Widget build(BuildContext context) => Center(
    child: AspectRatio(
      aspectRatio: size.widthMm / size.heightMm,
      child: LayoutBuilder(
        builder: (context, box) {
          final scale = box.maxWidth / size.widthMm;
          final image = MemoryImage(bytes);
          return Semantics(
            label:
                '${plan?.copyCount ?? 1} ${plan == null ? 'single photo' : 'photos on the sheet'}',
            child: DecoratedBox(
              decoration: const BoxDecoration(
                color: Colors.white,
                boxShadow: [
                  BoxShadow(
                    color: Color(0x33000000),
                    blurRadius: 16,
                    offset: Offset(0, 5),
                  ),
                ],
              ),
              child: plan == null
                  ? Image(
                      image: image,
                      fit: BoxFit.fill,
                      excludeFromSemantics: true,
                    )
                  : Stack(
                      fit: StackFit.expand,
                      children: [
                        for (final p in plan!.placements)
                          Positioned(
                            left: p.xMm * scale,
                            top: p.yMm * scale,
                            width: p.widthMm * scale,
                            height: p.heightMm * scale,
                            child: RotatedBox(
                              quarterTurns: p.isRotated90 ? 1 : 0,
                              child: Image(
                                image: image,
                                fit: BoxFit.fill,
                                excludeFromSemantics: true,
                              ),
                            ),
                          ),
                        CustomPaint(
                          painter: _SheetGuides(plan!, margin, scale),
                        ),
                      ],
                    ),
            ),
          );
        },
      ),
    ),
  );
}

class _SheetGuides extends CustomPainter {
  const _SheetGuides(this.plan, this.margin, this.scale);
  final SheetLayoutPlan plan;
  final double margin, scale;

  @override
  void paint(Canvas canvas, Size size) {
    if (margin > 0) {
      canvas.drawRect(
        (Offset.zero & size).deflate(margin * scale),
        Paint()
          ..style = PaintingStyle.stroke
          ..color = const Color(0xff62839b)
          ..strokeWidth = .8,
      );
    }
    final ink = Paint()
      ..color = const Color(0xff9e9e9e)
      ..strokeWidth = .7;
    for (final m in plan.cutMarks) {
      canvas.drawLine(
        Offset(m.x1Mm * scale, m.y1Mm * scale),
        Offset(m.x2Mm * scale, m.y2Mm * scale),
        ink,
      );
    }
  }

  @override
  bool shouldRepaint(_SheetGuides oldDelegate) =>
      oldDelegate.plan != plan ||
      oldDelegate.margin != margin ||
      oldDelegate.scale != scale;
}

class _PaperDialog extends StatefulWidget {
  const _PaperDialog(this.initial);
  final PhysicalSize initial;

  @override
  State<_PaperDialog> createState() => _PaperDialogState();
}

class _PaperDialogState extends State<_PaperDialog> {
  late final _width = TextEditingController(text: mm(widget.initial.widthMm));
  late final _height = TextEditingController(text: mm(widget.initial.heightMm));
  String? _error;

  @override
  void dispose() {
    _width.dispose();
    _height.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Custom paper'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (text, label) in [
          (_width, 'Width (mm)'),
          (_height, 'Height (mm)'),
        ])
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: TextField(
              controller: text,
              decoration: InputDecoration(labelText: label),
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
            ),
          ),
        if (_error case final error?)
          Text(
            error,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () {
          final w = double.tryParse(_width.text),
              h = double.tryParse(_height.text);
          if (w == null ||
              h == null ||
              !w.isFinite ||
              !h.isFinite ||
              w < 25 ||
              h < 25 ||
              w > 330 ||
              h > 330) {
            setState(
              () => _error = 'Enter a width and height from 25 to 330 mm.',
            );
          } else {
            Navigator.pop(context, PhysicalSize(w, h));
          }
        },
        child: const Text('Use paper'),
      ),
    ],
  );
}
