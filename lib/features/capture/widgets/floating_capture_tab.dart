import 'package:material_ui/material_ui.dart';

import '../../../app/branding.dart';
import '../../../platform/windows/windows_capture.dart';

class FloatingCaptureTab extends StatelessWidget {
  const FloatingCaptureTab({
    super.key,
    required this.showShortcuts,
    required this.pinned,
    required this.clock,
    required this.onScreenshot,
    required this.onRecording,
    required this.onPin,
  });

  final bool showShortcuts;
  final bool pinned;
  final String? clock;
  final VoidCallback? onScreenshot;
  final VoidCallback? onRecording;
  final VoidCallback onPin;

  @override
  Widget build(BuildContext context) => MouseRegion(
    onEnter: (_) => WindowsCapture.showShortcuts(),
    onExit: (_) => WindowsCapture.hideShortcuts(),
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
                  onPressed: onScreenshot,
                  icon: const Icon(Icons.camera_alt_outlined, size: 18),
                  label: const Text('Screenshot'),
                ),
                TextButton.icon(
                  style: TextButton.styleFrom(
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: onRecording,
                  icon: Icon(
                    (clock != null) ? Icons.stop : Icons.videocam_outlined,
                    size: 18,
                  ),
                  label: Text((clock != null) ? 'Stop recording' : 'Record'),
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    IconButton(
                      tooltip: 'Capture options (Ctrl+Alt+F11)',
                      onPressed: () => WindowsCapture.expand(),
                      icon: const Icon(Icons.tune),
                    ),
                    IconButton(
                      tooltip: pinned
                          ? 'Unpin floating tab'
                          : 'Pin floating tab',
                      isSelected: pinned,
                      selectedIcon: const Icon(Icons.push_pin),
                      icon: const Icon(Icons.push_pin_outlined),
                      onPressed: onPin,
                    ),
                  ],
                ),
              ],
            ),
          ),
        if (showShortcuts)
          SizedBox(width: 26, child: _dragTab(branded: true))
        else
          Expanded(child: _dragTab(branded: pinned)),
      ],
    ),
  );

  Widget _dragTab({required bool branded}) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onPanStart: (_) => WindowsCapture.startDrag(),
    onTap: () => WindowsCapture.expand(),
    child: ColoredBox(
      color: (clock != null)
          ? const Color(0xffa82d50)
          : const Color(0xff6248d0),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Image.asset(freeRecLogoAsset, width: 20, height: 20),
            if (branded) ...[
              const SizedBox(height: 4),
              RotatedBox(
                quarterTurns: 1,
                child: Text(
                  clock ?? 'FreeRec',
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            ],
          ],
        ),
      ),
    ),
  );
}
