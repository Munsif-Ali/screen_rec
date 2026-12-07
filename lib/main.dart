import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'screenshot_editor.dart';

void main() => runApp(const ScreenRecApp());

class ScreenRecApp extends StatelessWidget {
  const ScreenRecApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    title: 'FreeRec',
    theme: ThemeData(
      brightness: Brightness.dark,
      fontFamily: 'Segoe UI',
      scaffoldBackgroundColor: const Color(0xff10131a),
      colorScheme: const ColorScheme.dark(
        primary: Color(0xff7c5cff),
        secondary: Color(0xff24d6a1),
        surface: Color(0xff171b24),
      ),
    ),
    home: const RecorderPanel(),
  );
}

enum CaptureMode { video, screenshot }

const _logoAsset = 'windows/runner/resources/freerec_logo.png';

class RecorderPanel extends StatefulWidget {
  const RecorderPanel({super.key});
  @override
  State<RecorderPanel> createState() => _RecorderPanelState();
}

class _RecorderPanelState extends State<RecorderPanel> {
  static const _native = MethodChannel('freerec/windows');
  CaptureMode _mode = CaptureMode.video;
  String _source = 'area';
  bool _recording = false, _busy = false;
  bool _microphoneEnabled = false;
  bool _tabPinned = true;
  int _seconds = 0;
  Timer? _timer;
  String? _lastFile;
  String _status = 'Press capture, then drag an area';

  String get _clock =>
      '${(_seconds ~/ 3600).toString().padLeft(2, '0')}:${((_seconds ~/ 60) % 60).toString().padLeft(2, '0')}:${(_seconds % 60).toString().padLeft(2, '0')}';

  Future<String> _findMicrophone() async {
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

  void _notify(String title, String message, [String path = '']) {
    unawaited(_native.invokeMethod<void>('notify', [title, message, path]));
  }

  Future<void> _capture() async {
    if (_busy) return;
    if (_recording) return _stopRecording();
    setState(() => _busy = true);
    try {
      if (_mode == CaptureMode.screenshot) {
        final image = await _native.invokeMethod<Uint8List>(
          'takeScreenshot',
          _source,
        );
        if (image == null || !mounted) return;
        await _native.invokeMethod<void>('openPreview');
        if (!mounted) return;
        try {
          final savedPath = await Navigator.of(context).push<String>(
            MaterialPageRoute(builder: (_) => ScreenshotEditor(image: image)),
          );
          if (mounted && savedPath != null) {
            setState(() {
              _lastFile = savedPath;
              _status = 'Screenshot saved';
            });
            _notify(
              'Screenshot saved',
              'Click to show the image in File Explorer.',
              savedPath,
            );
          }
        } finally {
          await _native.invokeMethod<void>('closePreview');
        }
      } else {
        final microphone = _microphoneEnabled ? await _findMicrophone() : '';
        if (!mounted) return;
        final path = await _native.invokeMethod<String>('startRecording', [
          _source,
          microphone,
        ]);
        if (path == null || !mounted) return;
        _timer?.cancel();
        _timer = Timer.periodic(const Duration(seconds: 1), (_) {
          if (mounted) setState(() => _seconds++);
        });
        setState(() {
          _recording = true;
          _seconds = 0;
          _lastFile = path;
          _status = 'Recording your screen';
        });
      }
    } on PlatformException catch (e) {
      _showError(e.message ?? 'Capture failed');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _stopRecording() async {
    setState(() => _busy = true);
    try {
      final path = await _native.invokeMethod<String>('stopRecording');
      _timer?.cancel();
      setState(() {
        _recording = false;
        _lastFile = path ?? _lastFile;
        _status = 'Recording saved';
      });
      if (path != null) {
        _notify(
          'Recording saved',
          'Click to show the video in File Explorer.',
          path,
        );
      }
    } on PlatformException catch (e) {
      if (e.code == 'encoder_failed') {
        _timer?.cancel();
        setState(() {
          _recording = false;
          _lastFile = null;
        });
      }
      _showError(e.message ?? 'Could not stop recording');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _showError(String text) {
    if (!mounted) return;
    _notify('FreeRec capture error', text);
    setState(() => _status = 'Capture unavailable');
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(text), backgroundColor: const Color(0xffd14b64)),
    );
  }

  Future<void> _openLastFile() async {
    if (_lastFile != null) {
      await Process.run('explorer.exe', ['/select,${_lastFile!}']);
    }
  }

  @override
  void initState() {
    super.initState();
    if (Platform.isWindows) _native.setMethodCallHandler(_handleHotkey);
  }

  Future<void> _handleHotkey(MethodCall call) async {
    if (!mounted || _busy) return;
    switch (call.method) {
      case 'shortcutScreenshot':
        if (!_recording) unawaited(_quickCapture(CaptureMode.screenshot));
      case 'shortcutRecording':
        unawaited(_quickCapture(CaptureMode.video));
      case 'shortcutOpen':
        await _native.invokeMethod<void>('expand');
    }
  }

  @override
  void dispose() {
    if (Platform.isWindows) _native.setMethodCallHandler(null);
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxHeight < 180) {
          return _edgeTab(constraints.maxWidth > 100);
        }
        return Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xff1c2030), Color(0xff0e1118)],
            ),
          ),
          child: SafeArea(
            child: Column(
              children: [
                _titleBar(),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
                    child: Column(
                      children: [
                        _modePicker(),
                        const SizedBox(height: 12),
                        _sourcePicker(),
                        const Spacer(),
                        _captureButton(),
                        const SizedBox(height: 18),
                        Text(
                          _recording ? _clock : _status,
                          style: TextStyle(
                            color: _recording
                                ? const Color(0xffff7089)
                                : const Color(0xffaab1c3),
                            fontSize: _recording ? 28 : 14,
                            fontWeight: _recording
                                ? FontWeight.w600
                                : FontWeight.w400,
                            letterSpacing: _recording ? 1.5 : 0,
                          ),
                        ),
                        const Spacer(),
                        if (_mode == CaptureMode.video) _settingsCard(),
                        if (_lastFile != null) ...[
                          const SizedBox(height: 12),
                          _recentCapture(),
                        ],
                        const SizedBox(height: 14),
                        const Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              Icons.all_inclusive_rounded,
                              size: 16,
                              color: Color(0xff24d6a1),
                            ),
                            SizedBox(width: 7),
                            Flexible(
                              child: Text(
                                'Unlimited local captures',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: Color(0xff7f8799),
                                  fontSize: 12,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );

  Widget _edgeTab(bool showShortcuts) => MouseRegion(
    onEnter: (_) => _native.invokeMethod('showShortcuts'),
    onExit: (_) => _native.invokeMethod('hideShortcuts'),
    child: Row(
      children: [
        if (showShortcuts)
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                TextButton.icon(
                  style: TextButton.styleFrom(
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: _busy || _recording
                      ? null
                      : () => _quickCapture(CaptureMode.screenshot),
                  icon: const Icon(Icons.camera_alt_outlined, size: 18),
                  label: const Text('Screenshot'),
                ),
                TextButton.icon(
                  style: TextButton.styleFrom(
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: _busy
                      ? null
                      : () => _quickCapture(CaptureMode.video),
                  icon: Icon(
                    _recording ? Icons.stop : Icons.videocam_outlined,
                    size: 18,
                  ),
                  label: Text(_recording ? 'Stop recording' : 'Record'),
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    IconButton(
                      tooltip: 'Capture options (Ctrl+Alt+F11)',
                      onPressed: () => _native.invokeMethod('expand'),
                      icon: const Icon(Icons.tune),
                    ),
                    IconButton(
                      tooltip: _tabPinned
                          ? 'Unpin floating tab'
                          : 'Pin floating tab',
                      isSelected: _tabPinned,
                      selectedIcon: const Icon(Icons.push_pin),
                      icon: const Icon(Icons.push_pin_outlined),
                      onPressed: _toggleTabPin,
                    ),
                  ],
                ),
              ],
            ),
          ),
        if (showShortcuts)
          SizedBox(width: 26, child: _dragTab(branded: true))
        else
          Expanded(child: _dragTab(branded: _tabPinned)),
      ],
    ),
  );

  Widget _dragTab({required bool branded}) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onPanStart: (_) => _native.invokeMethod('startDrag'),
    onTap: () => _native.invokeMethod('expand'),
    child: ColoredBox(
      color: _recording ? const Color(0xffa82d50) : const Color(0xff6248d0),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Image.asset(_logoAsset, width: 20, height: 20),
            if (branded) ...[
              const SizedBox(height: 4),
              RotatedBox(
                quarterTurns: 1,
                child: Text(
                  _recording ? _clock : 'FreeRec',
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            ],
          ],
        ),
      ),
    ),
  );

  Future<void> _toggleTabPin() async {
    final pinned = !_tabPinned;
    await _native.invokeMethod<void>('setTabPinned', pinned);
    if (mounted) setState(() => _tabPinned = pinned);
  }

  Future<void> _quickCapture(CaptureMode mode) async {
    setState(() => _mode = mode);
    await _native.invokeMethod('hideShortcuts');
    await _capture();
  }

  Widget _titleBar() => GestureDetector(
    behavior: HitTestBehavior.translucent,
    onPanStart: (_) => _native.invokeMethod('startDrag'),
    child: SizedBox(
      height: 52,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18),
        child: Row(
          children: [
            Image.asset(_logoAsset, width: 30, height: 30),
            const SizedBox(width: 10),
            const Text(
              'FreeRec',
              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 17),
            ),
            const Spacer(),
            _windowButton(Icons.remove_rounded, 'minimize'),
            _windowButton(Icons.close_rounded, 'close'),
          ],
        ),
      ),
    ),
  );

  Widget _windowButton(IconData icon, String action) => IconButton(
    tooltip: action == 'minimize' ? 'Collapse to screen edge' : 'Close',
    visualDensity: VisualDensity.compact,
    icon: Icon(icon, size: 19, color: const Color(0xff8f97a9)),
    onPressed: () => _native.invokeMethod(action),
  );

  Widget _modePicker() => Container(
    padding: const EdgeInsets.all(5),
    decoration: BoxDecoration(
      color: const Color(0xff11151e),
      borderRadius: BorderRadius.circular(15),
    ),
    child: Row(
      children: [
        _modeButton(CaptureMode.video, Icons.videocam_rounded, 'Record'),
        _modeButton(
          CaptureMode.screenshot,
          Icons.camera_alt_rounded,
          'Screenshot',
        ),
      ],
    ),
  );

  Widget _modeButton(CaptureMode mode, IconData icon, String label) {
    final selected = _mode == mode;
    return Expanded(
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        decoration: BoxDecoration(
          color: selected ? const Color(0xff272d3b) : Colors.transparent,
          borderRadius: BorderRadius.circular(11),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(11),
          onTap: _recording ? null : () => setState(() => _mode = mode),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  icon,
                  size: 18,
                  color: selected ? Colors.white : const Color(0xff747d91),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      label,
                      style: TextStyle(
                        color: selected
                            ? Colors.white
                            : const Color(0xff747d91),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _captureButton() => GestureDetector(
    onTap: _capture,
    child: AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      width: 100,
      height: 100,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          colors: _recording
              ? [const Color(0xffff4868), const Color(0xffc83054)]
              : [const Color(0xff8b6cff), const Color(0xff6550e8)],
        ),
        boxShadow: [
          BoxShadow(
            color: const Color(0xff7c5cff).withValues(alpha: .28),
            blurRadius: 28,
            spreadRadius: 6,
          ),
        ],
        border: Border.all(
          color: Colors.white.withValues(alpha: .16),
          width: 2,
        ),
      ),
      child: _busy
          ? const Padding(
              padding: EdgeInsets.all(34),
              child: CircularProgressIndicator(
                strokeWidth: 3,
                color: Colors.white,
              ),
            )
          : Icon(
              _recording
                  ? Icons.stop_rounded
                  : (_mode == CaptureMode.screenshot
                        ? Icons.camera_alt_rounded
                        : Icons.fiber_manual_record_rounded),
              size: 38,
            ),
    ),
  );

  Widget _settingsCard() => Container(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
    decoration: BoxDecoration(
      color: const Color(0xff171c26),
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: Colors.white.withValues(alpha: .05)),
    ),
    child: Material(
      type: MaterialType.transparency,
      child: SwitchListTile(
        contentPadding: EdgeInsets.zero,
        secondary: Icon(_microphoneEnabled ? Icons.mic : Icons.mic_off),
        title: const Text('Microphone'),
        subtitle: Text(
          _microphoneEnabled ? 'Record microphone audio' : 'Video only',
        ),
        value: _microphoneEnabled,
        onChanged: _busy || _recording
            ? null
            : (enabled) => setState(() => _microphoneEnabled = enabled),
      ),
    ),
  );

  Widget _sourcePicker() => SegmentedButton<String>(
    showSelectedIcon: false,
    segments: const [
      ButtonSegment(value: 'area', label: Text('Area')),
      ButtonSegment(value: 'window', label: Text('Window')),
      ButtonSegment(value: 'screen', label: Text('Full Screen')),
    ],
    selected: {_source},
    onSelectionChanged: _busy || _recording
        ? null
        : (value) => setState(() {
            _source = value.single;
            _status = switch (_source) {
              'area' => 'Press capture, then drag an area',
              'window' => 'Press capture, then click a window',
              _ => 'Ready to capture the full screen',
            };
          }),
  );

  Widget _recentCapture() => InkWell(
    onTap: _openLastFile,
    borderRadius: BorderRadius.circular(12),
    child: Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xff171c26),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.check_circle_rounded,
            color: Color(0xff24d6a1),
            size: 20,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              _lastFile!.split(Platform.pathSeparator).last,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12),
            ),
          ),
          const Icon(
            Icons.folder_open_rounded,
            color: Color(0xff7f8799),
            size: 18,
          ),
        ],
      ),
    ),
  );
}
