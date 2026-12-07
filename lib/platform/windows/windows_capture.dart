import 'dart:io';

import 'package:flutter/services.dart';

abstract final class WindowsCapture {
  static const _channel = MethodChannel('freerec/windows');

  static Future<Uint8List?> takeScreenshot(String source) =>
      _channel.invokeMethod<Uint8List>('takeScreenshot', source);

  static Future<String?> startRecording(String source, String microphone) =>
      _channel.invokeMethod<String>('startRecording', [source, microphone]);

  static Future<String?> stopRecording() =>
      _channel.invokeMethod<String>('stopRecording');

  static Future<String?> screenshotSavePath() =>
      _channel.invokeMethod<String>('screenshotSavePath');

  static Future<void> copyScreenshot(Uint8List dib) =>
      _channel.invokeMethod<void>('copyScreenshot', dib);

  static Future<void> notify(String title, String message, String path) =>
      _channel.invokeMethod<void>('notify', [title, message, path]);

  static void setShortcutHandler(Future<void> Function(MethodCall)? handler) =>
      _channel.setMethodCallHandler(handler);

  static Future<void> openPreview() =>
      _channel.invokeMethod<void>('openPreview');
  static Future<void> closePreview() =>
      _channel.invokeMethod<void>('closePreview');
  static Future<void> expand() => _channel.invokeMethod<void>('expand');
  static Future<void> minimize() => _channel.invokeMethod<void>('minimize');
  static Future<void> close() => _channel.invokeMethod<void>('close');
  static Future<void> startDrag() => _channel.invokeMethod<void>('startDrag');
  static Future<void> showShortcuts() =>
      _channel.invokeMethod<void>('showShortcuts');
  static Future<void> hideShortcuts() =>
      _channel.invokeMethod<void>('hideShortcuts');
  static Future<void> setTabPinned(bool pinned) =>
      _channel.invokeMethod<void>('setTabPinned', pinned);

  static Future<String> findMicrophone() async {
    try {
      final devices = await Process.run('ffmpeg.exe', [
        '-hide_banner',
        '-list_devices',
        'true',
        '-f',
        'dshow',
        '-i',
        'dummy',
      ]);
      final microphone = RegExp(r'"([^"\r\n]+)"\s+\(audio\)')
          .firstMatch(devices.stderr.toString())
          ?.group(1);
      if (microphone != null) return microphone;
    } on ProcessException {
      throw PlatformException(
        code: 'ffmpeg_missing',
        message: 'FFmpeg is required for microphone recording.',
      );
    }
    throw PlatformException(
      code: 'microphone_missing',
      message: 'No microphone detected. Check Windows sound input and microphone permissions, or turn Microphone off.',
    );
  }
}
