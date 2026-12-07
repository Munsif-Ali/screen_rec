import 'dart:io';
import 'dart:typed_data' show Endian;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../platform/windows/windows_capture.dart';
import 'annotation.dart';
import 'screenshot_painter.dart';

Future<String?> exportScreenshot(
  ui.Image image,
  List<Annotation> annotations, {
  required bool copy,
}) async {
  final recorder = ui.PictureRecorder();
  final size = Size(image.width.toDouble(), image.height.toDouble());
  ScreenshotPainter(image, annotations).paint(Canvas(recorder), size);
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
      await WindowsCapture.copyScreenshot(bytes);
      return null;
    } else {
      final png = (await rendered.toByteData(format: ui.ImageByteFormat.png))!;
      final path = await WindowsCapture.screenshotSavePath();
      if (path == null) throw StateError('Missing screenshot save path');
      final file = File(path);
      await file.writeAsBytes(png.buffer.asUint8List(), flush: true);
      return file.path;
    }
  } finally {
    rendered?.dispose();
    picture.dispose();
  }
}
