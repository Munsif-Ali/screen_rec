import 'package:material_ui/material_ui.dart';

Future<Color?> showAnnotationColorPicker(
  BuildContext context, {
  required Color current,
  required String title,
}) {
  var hex = current.toARGB32().toRadixString(16).substring(2).toUpperCase();
  return showDialog<Color>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, update) {
        final rgb = RegExp(r'^[0-9a-fA-F]{6}$').hasMatch(hex)
            ? int.parse(hex, radix: 16)
            : null;
        return AlertDialog(
          title: Text(title),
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
}
