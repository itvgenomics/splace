part of 'tree_viewer.dart';

// Colour and text dialogs of the tree viewer and the PNG resolution (pHYs).

Color _darker(Color c) => Color.lerp(c, const Color(0xFF000000), 0.25)!;

// ---------------------------------------------------------------------------
// Colour picker
// ---------------------------------------------------------------------------

class _ColorButton extends StatelessWidget {
  const _ColorButton({required this.color, required this.onPick});
  final Color color;
  final VoidCallback onPick;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onPick,
      child: Container(
        width: _fieldW,
        height: _fieldH,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(color: t.surface, borderRadius: BorderRadius.circular(8), border: Border.all(color: t.border)),
        child: Row(children: [
          Container(
            width: 28,
            height: 20,
            decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(4), border: Border.all(color: t.border)),
          ),
          const SizedBox(width: 10),
          Expanded(child: Text(_hex(color), style: TextStyle(fontFamily: monoFont, fontSize: 12.5, color: t.text))),
          Icon(FA.palette, size: 11, color: t.textFaint),
        ]),
      ),
    );
  }
}

String _hex(Color c) => '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

/// Swatches of the app palette and a hex field.
Future<Color?> _pickColor(BuildContext context, Color current) {
  final hex = TextEditingController(text: _hex(current));
  return showDialog<Color>(
    context: context,
    builder: (context) {
      final t = context.tokens;
      final l10n = context.l10n;
      return AlertDialog(
        title: Text(l10n.treePickColor, style: const TextStyle(fontSize: 16)),
        content: SizedBox(
          width: 300,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final c in _swatches)
                InkWell(
                  borderRadius: BorderRadius.circular(6),
                  onTap: () => Navigator.of(context).pop(c),
                  child: Container(
                    width: 38,
                    height: 30,
                    decoration: BoxDecoration(
                      color: c,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: c.toARGB32() == current.toARGB32() ? t.accent : t.border, width: c.toARGB32() == current.toARGB32() ? 2.5 : 1),
                    ),
                  ),
                ),
            ]),
            const SizedBox(height: 14),
            TextField(
              controller: hex,
              style: const TextStyle(fontFamily: monoFont, fontSize: 13),
              decoration: const InputDecoration(isDense: true, labelText: 'HEX', hintText: '#3A47AB'),
              onSubmitted: (v) {
                final c = _parseHex(v);
                if (c != null) Navigator.of(context).pop(c);
              },
            ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(l10n.cancel)),
          FilledButton(
            onPressed: () {
              final c = _parseHex(hex.text);
              if (c != null) Navigator.of(context).pop(c);
            },
            child: const Text('OK'),
          ),
        ],
      );
    },
  );
}

/// Text with italic / bold and, when [color] is given, a colour: the name
/// of a clade bar or a tip's own label. An empty text removes it.
Future<({String text, bool italic, bool bold, Color? color})?> _textDialog(
  BuildContext context, {
  required String title,
  required String initial,
  bool italic = false,
  bool bold = false,
  Color? color,
}) {
  final ctrl = TextEditingController(text: initial);
  var it = italic, bd = bold;
  var col = color;
  return showDialog(
    context: context,
    builder: (context) => StatefulBuilder(builder: (context, setLocal) {
      final t = context.tokens;
      final l10n = context.l10n;
      Widget flag(String label, bool on, TextStyle style, VoidCallback onTap) => InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () => setLocal(onTap),
            child: Container(
              width: 36,
              height: 36,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: on ? t.accent : t.surface,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: on ? t.accent : t.border),
              ),
              child: Text(label, style: style.copyWith(fontSize: 14, color: on ? Colors.white : t.textMuted)),
            ),
          );
      void done() => Navigator.of(context).pop((text: ctrl.text, italic: it, bold: bd, color: col));
      return AlertDialog(
        title: Text(title, style: const TextStyle(fontSize: 16)),
        content: SizedBox(
          width: 360,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Expanded(
                child: TextField(
                  controller: ctrl,
                  autofocus: true,
                  style: TextStyle(fontSize: 14, fontStyle: it ? FontStyle.italic : null, fontWeight: bd ? FontWeight.w700 : null),
                  decoration: InputDecoration(isDense: true, hintText: l10n.treeTextHint),
                  onSubmitted: (_) => done(),
                ),
              ),
              const SizedBox(width: 8),
              SplaceTooltip(message: l10n.treeItalic, child: flag('I', it, const TextStyle(fontStyle: FontStyle.italic, fontWeight: FontWeight.w600), () => it = !it)),
              if (color == null) ...[
                const SizedBox(width: 6),
                SplaceTooltip(message: l10n.treeBold, child: flag('B', bd, const TextStyle(fontWeight: FontWeight.w800), () => bd = !bd)),
              ],
            ]),
            if (col != null) ...[
              const SizedBox(height: 12),
              _ColorButton(
                color: col!,
                onPick: () async {
                  final c = await _pickColor(context, col!);
                  if (c != null) setLocal(() => col = c);
                },
              ),
            ],
            const SizedBox(height: 8),
            Text(l10n.treeTextEmptyHint, style: TextStyle(fontSize: 12, color: t.textMuted)),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(l10n.cancel)),
          FilledButton(onPressed: done, child: const Text('OK')),
        ],
      );
    }),
  );
}

Color? _parseHex(String s) {
  final h = s.trim().replaceFirst('#', '');
  if (!RegExp(r'^[0-9a-fA-F]{6}$').hasMatch(h)) return null;
  return Color(0xFF000000 | int.parse(h, radix: 16));
}

// ---------------------------------------------------------------------------
// PNG resolution
// ---------------------------------------------------------------------------

/// [png] with a pHYs chunk saying [dpi] (so figures open at the right size
/// in editors and journals' systems).
Uint8List pngWithDpi(Uint8List png, double dpi) {
  // Signature (8) + IHDR chunk (4 length + 4 type + 13 data + 4 CRC).
  const ihdrEnd = 8 + 25;
  if (png.length < ihdrEnd) return png;
  final ppm = (dpi / 0.0254).round();
  final data = ByteData(9)
    ..setUint32(0, ppm)
    ..setUint32(4, ppm)
    ..setUint8(8, 1);
  final type = 'pHYs'.codeUnits;
  final body = Uint8List.fromList([...type, ...data.buffer.asUint8List()]);
  final chunk = ByteData(4 + body.length + 4)..setUint32(0, 9);
  final bytes = chunk.buffer.asUint8List()..setRange(4, 4 + body.length, body);
  chunk.setUint32(4 + body.length, _crc32(body));
  return Uint8List.fromList([...png.sublist(0, ihdrEnd), ...bytes, ...png.sublist(ihdrEnd)]);
}

final _crcTable = List<int>.generate(256, (n) {
  var c = n;
  for (var k = 0; k < 8; k++) {
    c = (c & 1) != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1;
  }
  return c;
});

int _crc32(List<int> bytes) {
  var c = 0xFFFFFFFF;
  for (final b in bytes) {
    c = _crcTable[(c ^ b) & 0xFF] ^ (c >> 8);
  }
  return (c ^ 0xFFFFFFFF) & 0xFFFFFFFF;
}

// ---------------------------------------------------------------------------
// Layout
// ---------------------------------------------------------------------------
