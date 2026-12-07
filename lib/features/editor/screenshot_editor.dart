import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'annotation.dart';
import 'screenshot_export.dart';
import 'screenshot_painter.dart';
import 'widgets/annotation_color_picker.dart';

class ScreenshotEditor extends StatefulWidget {
  const ScreenshotEditor({super.key, required this.image});

  final Uint8List image;

  @override
  State<ScreenshotEditor> createState() => _ScreenshotEditorState();
}

class _ScreenshotEditorState extends State<ScreenshotEditor> {
  late final Future<ui.Image> _loading = _load();
  ui.Image? _image;
  final List<Annotation> _annotations = [];
  AnnotationTool? _tool;
  double _width = 4;
  double _textSize = 22;
  bool _grid = false;
  final List<Annotation> _redo = [];
  bool _busy = false;
  String? _pendingText;
  String _status = '';
  Color _textColor = Colors.white;
  Color _drawingColor = const Color(0xffff406e);
  StrokeAnnotation? _stroke;

  void _addAnnotation(Annotation annotation) {
    _annotations.add(annotation);
    _redo.clear();
  }

  Future<ui.Image> _load() async {
    final codec = await ui.instantiateImageCodec(widget.image);
    try {
      final image = (await codec.getNextFrame()).image;
      if (!mounted) {
        image.dispose();
        throw StateError('Preview closed');
      }
      return _image = image;
    } finally {
      codec.dispose();
    }
  }

  @override
  void dispose() {
    _image?.dispose();
    super.dispose();
  }

  Future<void> _addText() async {
    String value = '';
    final text = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Add text'),
        content: TextField(autofocus: true, onChanged: (text) => value = text),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, value.trim()),
            child: const Text('Place text'),
          ),
        ],
      ),
    );
    if (!mounted || text == null || text.isEmpty) return;
    setState(() {
      _pendingText = text;
      _tool = null;
      _status = 'Click the image to place your text';
    });
  }

  Future<void> _pickColor({required bool drawing}) async {
    final current = drawing ? _drawingColor : _textColor;
    final color = await showAnnotationColorPicker(
      context,
      current: current,
      title: drawing ? 'Drawing color' : 'Text color',
    );
    if (!mounted || color == null) return;
    setState(() {
      if (drawing) {
        _drawingColor = color;
      } else {
        _textColor = color;
      }
    });
  }

  Future<void> _export({bool copy = false}) async {
    final image = _image;
    if (image == null || _busy) return;
    setState(() => _busy = true);
    try {
      final path = await exportScreenshot(image, _annotations, copy: copy);
      if (mounted) Navigator.pop(context, path);
    } catch (error) {
      if (mounted) {
        setState(
          () => _status = error is PlatformException
              ? error.message ?? 'Clipboard unavailable'
              : 'Could not export the image',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      automaticallyImplyLeading: false,
      leading: IconButton(
        tooltip: 'Close preview',
        onPressed: _busy ? null : () => Navigator.pop(context),
        icon: const Icon(Icons.close),
      ),
      title: const Text('Screenshot preview'),
    ),
    body: FutureBuilder(
      future: _loading,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return const Center(child: Text('Could not open this screenshot'));
        }
        final image = snapshot.data;
        if (image == null) {
          return const Center(child: CircularProgressIndicator());
        }
        return Column(
          children: [
            _commands(),
            const Divider(height: 1),
            Expanded(
              child: Row(
                children: [
                  _toolsSidebar(),
                  const VerticalDivider(width: 1),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final scale = math.min(
                            constraints.maxWidth / image.width,
                            constraints.maxHeight / image.height,
                          );
                          return Center(
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTapUp: _busy || _pendingText == null
                                  ? null
                                  : (details) => setState(() {
                                      _addAnnotation(
                                        TextAnnotation(
                                          details.localPosition / scale,
                                          _pendingText!,
                                          _textColor,
                                          _textSize,
                                        ),
                                      );
                                      _pendingText = null;
                                      _status = '';
                                    }),
                              onPanStart: _tool == null || _busy
                                  ? null
                                  : (details) => setState(() {
                                      final points = [
                                        details.localPosition / scale,
                                      ];
                                      final stroke = StrokeAnnotation(
                                        points,
                                        _drawingColor,
                                        _tool!,
                                        _width,
                                      );
                                      _stroke = stroke;
                                      _addAnnotation(stroke);
                                    }),
                              onPanUpdate: _tool == null || _busy
                                  ? null
                                  : (details) => setState(
                                      () => _stroke?.extend(
                                        details.localPosition / scale,
                                      ),
                                    ),
                              child: CustomPaint(
                                size: Size(
                                  image.width * scale,
                                  image.height * scale,
                                ),
                                painter: ScreenshotPainter(
                                  image,
                                  _annotations,
                                  grid: _grid,
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Row(
                children: [
                  Text('${image.width} × ${image.height} px'),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Text(_status, overflow: TextOverflow.ellipsis),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    ),
  );

  Widget _commands() => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
    child: Wrap(
      spacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        FilledButton.icon(
          onPressed: _busy ? null : () => _export(),
          icon: const Icon(Icons.save_outlined),
          label: const Text('Save PNG'),
        ),
        OutlinedButton.icon(
          onPressed: _busy ? null : () => _export(copy: true),
          icon: const Icon(Icons.copy),
          label: const Text('Copy image'),
        ),
        IconButton(
          tooltip: 'Undo',
          onPressed: _busy || _annotations.isEmpty
              ? null
              : () => setState(() => _redo.add(_annotations.removeLast())),
          icon: const Icon(Icons.undo),
        ),
        IconButton(
          tooltip: 'Redo',
          onPressed: _busy || _redo.isEmpty
              ? null
              : () => setState(() => _annotations.add(_redo.removeLast())),
          icon: const Icon(Icons.redo),
        ),
        FilterChip(
          label: const Text('Grid'),
          selected: _grid,
          onSelected: (value) => setState(() => _grid = value),
        ),
      ],
    ),
  );

  Widget _toolsSidebar() => SizedBox(
    width: 180,
    child: ListView(
      padding: const EdgeInsets.all(10),
      children: [
        for (final tool in AnnotationTool.values)
          ListTile(
            dense: true,
            leading: Icon(tool.icon, size: 18),
            title: Text(tool.label),
            selected: _tool == tool,
            enabled: !_busy,
            onTap: () => setState(() {
              _tool = tool;
              _pendingText = null;
              _status = 'Drag on the image to place the annotation';
            }),
          ),
        ListTile(
          dense: true,
          leading: const Icon(Icons.title, size: 18),
          title: const Text('Add text'),
          selected: _pendingText != null,
          onTap: _busy ? null : _addText,
        ),
        const Divider(),
        if (_tool != null) ...[
          _colorSetting('Draw color', _drawingColor, drawing: true),
          _sizeSetting('Marker size', _width, 1, 64, (value) => _width = value),
        ] else ...[
          _colorSetting('Text color', _textColor, drawing: false),
          _sizeSetting(
            'Text size',
            _textSize,
            8,
            96,
            (value) => _textSize = value,
          ),
        ],
      ],
    ),
  );

  Widget _colorSetting(String label, Color color, {required bool drawing}) =>
      ListTile(
        dense: true,
        title: Text(label),
        trailing: Icon(Icons.circle, color: color),
        onTap: _busy ? null : () => _pickColor(drawing: drawing),
      );

  Widget _sizeSetting(
    String label,
    double current,
    double min,
    double max,
    ValueChanged<double> change,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Text('$label · ${current.round()}'),
      ),
      Slider(
        value: current,
        min: min,
        max: max,
        divisions: (max - min).round(),
        label: current.round().toString(),
        semanticFormatterCallback: (value) => '$label ${value.round()}',
        onChanged: _busy ? null : (value) => setState(() => change(value)),
      ),
    ],
  );
}
