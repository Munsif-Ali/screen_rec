import 'package:material_ui/material_ui.dart';

import '../features/capture/recorder_panel.dart';

class FreeRecApp extends StatelessWidget {
  const FreeRecApp({super.key});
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
