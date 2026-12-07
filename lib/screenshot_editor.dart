import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data' show Endian;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

part 'screenshot_annotations.dart';

enum _Tool {
  pen('Freehand', Icons.edit_outlined),
  line('Line', Icons.horizontal_rule),
  arrow('Arrow', Icons.north_east),
  rectangle('Rectangle', Icons.crop_square),
  ellipse('Ellipse', Icons.circle_outlined),
  highlight('Highlight', Icons.highlight);

  const _Tool(this.label, this.icon);
  final String label;
  final IconData icon;
}

class ScreenshotEditor extends StatefulWidget {
  const ScreenshotEditor({super.key, required this.image});

  final Uint8List image;

  @override
  State<ScreenshotEditor> createState() => _ScreenshotEditorState();
}

class _ScreenshotEditorState extends State<ScreenshotEditor> {
  late final Future<ui.Image> _loading = _load();
  ui.Image? _image;
  final List<_Annotation> _annotations = [];
  _Tool? _tool;
  double _width = 4;
  double _textSize = 22;
  bool _grid = false;
  final List<_Annotation> _redo = [];
  bool _busy = false;
  String? _pendingText;
  String _status = '';
  Color _textColor = Colors.white;
  Color _drawingColor = const Color(0xffff406e);
  _Line? _stroke;

  void _addAnnotation(_Annotation annotation) {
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
    var hex = current.toARGB32().toRadixString(16).substring(2).toUpperCase();
    final color = await showDialog<Color>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) {
          final rgb = RegExp(r'^[0-9a-fA-F]{6}$').hasMatch(hex)
              ? int.parse(hex, radix: 16)
              : null;
          return AlertDialog(
            title: Text(drawing ? 'Drawing color' : 'Text color'),
            content: SizedBox(
              width: 300,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Wrap(
                    children: [
                      for (final (name, swatch) in const [
                        ('White', Colors.white),
                        ('Black', Colors.black),
                        ('Red', Color(0xffff406e)),
                        ('Orange', Color(0xffff931f)),
                        ('Yellow', Color(0xffffdc48)),
                        ('Green', Color(0xff36d580)),
                        ('Blue', Color(0xff449cff)),
                        ('Purple', Color(0xffa774ff)),
                      ])
                        IconButton(
                          tooltip: name,
                          onPressed: () => Navigator.pop(context, swatch),
                          icon: Icon(
                            Icons.circle,
                            color: swatch,
                            shadows: const [
                              Shadow(color: Colors.white54, blurRadius: 3),
                            ],
                          ),
                        ),
                    ],
                  ),
                  TextFormField(
                    initialValue: hex,
                    decoration: InputDecoration(
                      labelText: 'Custom hex color',
                      prefixText: '#',
                      suffixIcon: rgb == null
                          ? null
                          : Icon(Icons.circle, color: Color(0xff000000 | rgb)),
                    ),
                    maxLength: 6,
                    onChanged: (value) => update(() => hex = value.trim()),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: rgb == null
                    ? null
                    : () => Navigator.pop(context, Color(0xff000000 | rgb)),
                child: const Text('Use color'),
              ),
            ],
          );
        },
      ),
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
    final recorder = ui.PictureRecorder();
    final size = Size(image.width.toDouble(), image.height.toDouble());
    _PreviewPainter(image, _annotations).paint(Canvas(recorder), size);
    final picture = recorder.endRecording();
    ui.Image? rendered;
    try {
      rendered = await picture.toImage(image.width, image.height);
      if (copy) {
        final rgba = (await rendered.toByteData())!.buffer.asUint8List();
        final dib = ByteData(40 + rgba.length);
        dib.setUint32(0, 40, Endian.little);
        dib.setInt32(4, image.width, Endian.little);
        dib.setInt32(8, -image.height, Endian.little);
        dib.setUint16(12, 1, Endian.little);
        dib.setUint16(14, 32, Endian.little);
        final bytes = dib.buffer.asUint8List();
        for (var i = 0; i < rgba.length; i += 4) {
          bytes[i + 40] = rgba[i + 2];
          bytes[i + 41] = rgba[i + 1];
          bytes[i + 42] = rgba[i];
        }
        await const MethodChannel('freerec/windows')
            .invokeMethod<void>('copyScreenshot', bytes);
        if (mounted) Navigator.pop(context);
      } else {
        final png = (await rendered.toByteData(
          format: ui.ImageByteFormat.png,
        ))!;
        final path = await const MethodChannel('freerec/windows')
            .invokeMethod<String>('screenshotSavePath');
        if (path == null) throw StateError('Missing screenshot save path');
        final file = File(path);
        await file.writeAsBytes(png.buffer.asUint8List(), flush: true);
        if (mounted) Navigator.pop(context, file.path);
      }
    } catch (error) {
      if (mounted) {
        setState(
          () => _status = error is PlatformException
              ? error.message ?? 'Clipboard unavailable'
              : 'Could not export the image',
        );
      }
    } finally {
      rendered?.dispose();
      picture.dispose();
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
                                        _Label(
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
                                      final stroke = _Line(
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
                                painter: _PreviewPainter(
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
        for (final tool in _Tool.values)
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

sealed class _Annotation {
  void paint(Canvas canvas, double unit);
}

class _Line extends _Annotation {
  _Line(this.points, this.color, this.tool, this.width);
  final List<Offset> points;
  final Color color;
  final _Tool tool;
  final double width;

  void extend(Offset point) {
    if (tool == _Tool.pen || points.length == 1) {
      points.add(point);
    } else {
      points[1] = point;
    }
  }

  @override
  void paint(Canvas canvas, double unit) {
    final brush = Paint()
      ..color = color
      ..strokeWidth = width * unit
      ..strokeCap = StrokeCap.round
      ..isAntiAlias = true;
    if (tool != _Tool.pen) {
      _paintShape(canvas, tool, points.first, points.last, brush);
      return;
    }
    canvas.drawCircle(points.first, brush.strokeWidth / 2, brush);
    for (var i = 1; i < points.length; i++) {
      canvas.drawLine(points[i - 1], points[i], brush);
    }
  }
}

class _Label extends _Annotation {
  _Label(this.position, this.text, this.color, this.fontSize);
  final Offset position;
  final String text;
  final Color color;
  final double fontSize;

  @override
  void paint(Canvas canvas, double unit) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: color,
          backgroundColor: color.computeLuminance() < 0.25
              ? const Color(0xddffffff)
              : const Color(0xdc181322),
          fontSize: fontSize * unit,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    painter.paint(canvas, position);
    painter.dispose();
  }
}

class _PreviewPainter extends CustomPainter {
  _PreviewPainter(this.image, this.annotations, {this.grid = false});
  final ui.Image image;
  final List<_Annotation> annotations;
  final bool grid;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.scale(size.width / image.width, size.height / image.height);
    canvas.drawImage(
      image,
      Offset.zero,
      Paint()..filterQuality = FilterQuality.medium,
    );
    final unit = math.max(0.5, math.max(image.width, image.height) / 1000);
    for (final annotation in annotations) {
      annotation.paint(canvas, unit);
    }
    if (grid) _paintGrid(canvas, image, unit);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_PreviewPainter oldDelegate) => true;
}
