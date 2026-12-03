import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/accessions.dart';
import '../theme.dart';
import 'splace_tooltip.dart';

/// Keeps the text of an accession list one entry per line: separators and
/// special characters, typed or pasted, become a single line break.
class AccessionInputFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    // A final line break is kept while typing (Enter starts the next
    // line), not from a paste: a spreadsheet copy ends with one.
    final typing = newValue.text.length - oldValue.text.length <= 1;
    final text = normalizeAccessions(newValue.text, keepTrailingBreak: typing);
    if (text == newValue.text) return newValue;
    // The caret stays after the same characters.
    int map(int offset) {
      if (offset < 0) return offset;
      final before = newValue.text.substring(0, math.min(offset, newValue.text.length));
      return math.min(normalizeAccessions(before, keepTrailingBreak: true).length, text.length);
    }

    final sel = newValue.selection;
    return TextEditingValue(
      text: text,
      selection: TextSelection(baseOffset: map(sel.baseOffset), extentOffset: map(sel.extentOffset)),
    );
  }
}

/// Paints the lines that are not accession numbers in red.
class AccessionEditingController extends TextEditingController {
  AccessionEditingController({super.text});

  @override
  TextSpan buildTextSpan({required BuildContext context, TextStyle? style, required bool withComposing}) {
    final check = checkAccessions(text);
    final lines = text.split('\n');
    if (check.invalid.isEmpty || lines.length != check.lines.length) {
      return super.buildTextSpan(context: context, style: style, withComposing: withComposing);
    }
    final bad = check.invalid.toSet();
    const danger = TextStyle(color: SplaceTokens.danger, decoration: TextDecoration.underline, decorationStyle: TextDecorationStyle.wavy, decorationColor: SplaceTokens.danger);
    return TextSpan(style: style, children: [
      for (final (i, l) in lines.indexed) ...[
        if (i > 0) const TextSpan(text: '\n'),
        TextSpan(text: l, style: bad.contains(i + 1) ? danger : null),
      ],
    ]);
  }
}

/// The accession list of step 1b: one accession per line with the line
/// numbers in a gutter; invalid lines in red (number and text), repeated
/// ones in amber.
class AccessionListField extends StatefulWidget {
  const AccessionListField({
    super.key,
    required this.controller,
    this.onChanged,
    this.hintText,
    this.minLines = 4,
    this.maxVisibleLines = 10,
    this.invalidTooltip,
  });

  final AccessionEditingController controller;
  final ValueChanged<String>? onChanged;
  final String? hintText;
  final int minLines;

  /// Taller lists scroll (field and numbers together).
  final int maxVisibleLines;

  /// Tooltip of an invalid line number.
  final String Function(int line, String value)? invalidTooltip;

  @override
  State<AccessionListField> createState() => _AccessionListFieldState();
}

class _AccessionListFieldState extends State<AccessionListField> {
  final _focus = FocusNode();
  final _scroll = ScrollController();

  static const _fontSize = 13.0;
  // A whole number of pixels: the text engine rounds each line's height,
  // so 13 × 1.6 = 20.8 px became 21 px in the field but not in the
  // gutter, and the numbers fell behind (3 lines over 334).
  static const _line = 21.0;
  static const _lineHeight = _line / _fontSize;
  static const _padV = 10.0;

  @override
  void initState() {
    super.initState();
    _focus.addListener(_refresh);
    widget.controller.addListener(_refresh);
  }

  @override
  void didUpdateWidget(AccessionListField old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.removeListener(_refresh);
      widget.controller.addListener(_refresh);
    }
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.controller.removeListener(_refresh);
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final check = checkAccessions(widget.controller.text);
    final lines = check.lines;
    final bad = check.invalid.toSet();
    final rows = math.max(lines.length, widget.minLines);
    final digits = '$rows'.length;
    final gutterW = 20.0 + digits * 8.0;
    const strut = StrutStyle(fontFamily: monoFont, fontSize: _fontSize, height: _lineHeight, forceStrutHeight: true);
    final dark = Theme.of(context).brightness == Brightness.dark;

    Widget number(int i) {
      final n = i + 1;
      final has = i < lines.length;
      final invalid = bad.contains(n);
      final repeated = check.duplicates.contains(n);
      final color = invalid ? SplaceTokens.danger : (repeated ? SplaceTokens.warn : (has && lines[i].isNotEmpty ? t.textMuted : t.textFaint));
      Widget label = Container(
        height: _line,
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 8),
        color: invalid ? SplaceTokens.danger.withValues(alpha: 0.12) : null,
        child: Text(
          has ? '$n' : '',
          strutStyle: strut,
          style: TextStyle(fontFamily: monoFont, fontSize: 12, height: _lineHeight, fontWeight: invalid ? FontWeight.w700 : FontWeight.w500, color: color),
        ),
      );
      if (invalid && widget.invalidTooltip != null) label = SplaceTooltip(message: widget.invalidTooltip!(n, lines[i]), child: label);
      return label;
    }

    return Container(
      decoration: BoxDecoration(color: dark ? t.surface2 : t.surface, borderRadius: BorderRadius.circular(8)),
      // The border on top, so focus (2 px) does not move the text.
      foregroundDecoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: _focus.hasFocus ? SplaceBlue.c400 : (bad.isNotEmpty ? SplaceTokens.danger : t.border),
          width: _focus.hasFocus ? 2 : 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: widget.maxVisibleLines * _line + 2 * _padV),
        child: Scrollbar(
          controller: _scroll,
          child: SingleChildScrollView(
            controller: _scroll,
            // Gutter and text have the same number of lines, so the same
            // height.
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              // Line numbers: clicking them puts the caret in the list.
              GestureDetector(
                onTap: _focus.requestFocus,
                child: Container(
                  width: gutterW,
                  decoration: BoxDecoration(color: t.surface2, border: Border(right: BorderSide(color: t.border))),
                  padding: const EdgeInsets.symmetric(vertical: _padV),
                  child: Column(children: [for (var i = 0; i < rows; i++) number(i)]),
                ),
              ),
              Expanded(
                child: TextField(
                  controller: widget.controller,
                  focusNode: _focus,
                  minLines: widget.minLines,
                  maxLines: null,
                  keyboardType: TextInputType.multiline,
                  inputFormatters: [AccessionInputFormatter()],
                  style: TextStyle(fontFamily: monoFont, fontSize: _fontSize, height: _lineHeight, color: t.text),
                  strutStyle: strut,
                  decoration: InputDecoration(
                    hintText: widget.hintText,
                    hintMaxLines: widget.minLines,
                    filled: false,
                    isDense: true,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    disabledBorder: InputBorder.none,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: _padV),
                  ),
                  onChanged: widget.onChanged,
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
