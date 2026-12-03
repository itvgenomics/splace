part of 'tree_viewer.dart';

// Draws the tree figure on screen (and for PNG export).

class _TreePainter extends CustomPainter {
  _TreePainter({
    required this.layout,
    required this.zoom,
    required this.highlights,
    required this.style,
    required this.accent,
    required this.query,
    required this.selected,
    required this.hover,
    required this.span,
    required this.text,
    required this.outgroup,
    required this.truncated,
    required this.groupOf,
    required this.groupColors,
    required this.branchColors,
    required this.transparent,
  });

  final _Layout layout;
  final _Style style;

  /// Scale of the drawing on screen (1 for the PNG).
  final double zoom;

  /// Coloured boxes behind clades.
  final Map<TreeNode, Color> highlights;

  /// Selection and hover marks (screen only).
  final Color accent;
  final String query;
  final TreeNode? selected, hover;
  final TextSpan Function(TreeNode, TextStyle) span;
  final String Function(TreeNode) text;

  /// Outgroup names (lower case, spaces).
  final Set<String> outgroup;
  final Set<TreeNode> truncated;
  final Map<TreeNode, String> groupOf;
  final Map<String, Color> groupColors;
  final Map<TreeNode, Color> branchColors;
  final bool transparent;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(zoom);
    _paint(canvas);
    canvas.restore();
  }

  void _paint(Canvas canvas) {
    final l = layout;
    final s = style;
    final size = l.size;
    final rowH = l.rowH;
    final inSel = <TreeNode>{if (selected != null) ...selected!.nodes};
    if (!transparent) canvas.drawRect(Offset.zero & size, Paint()..color = s.background);
    // Title.
    if (s.title.trim().isNotEmpty) {
      final tp = TextPainter(
        text: TextSpan(text: s.title, style: TextStyle(fontFamily: s.family, fontSize: s.titleFont, fontWeight: FontWeight.w700, color: s.label)),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: size.width - 2 * l.left);
      tp.paint(canvas, Offset(l.left, s.margin));
    }
    // Row backgrounds by taxon, with the taxon's name on the right.
    final groups = s.groupRows ? l.groups(groupOf) : const <(String, double, double)>[];
    Color background(double y) {
      for (final (name, y0, y1) in groups) {
        if (y >= y0 && y < y1) return Color.alphaBlend(groupColors[name]!.withValues(alpha: 0.2), s.background);
      }
      return s.background;
    }

    for (final (name, y0, y1) in groups) {
      final c = groupColors[name]!;
      canvas.drawRect(Rect.fromLTRB(0, y0, l.groupRight, y1), Paint()..color = c.withValues(alpha: 0.2));
      final tp = TextPainter(
        text: TextSpan(text: name, style: TextStyle(fontFamily: s.family, fontSize: s.font, fontWeight: FontWeight.w700, color: _darker(c))),
        textDirection: TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: math.max(10, l.groupW - 12));
      tp.paint(canvas, Offset(l.groupRight - 8 - tp.width, (y0 + y1) / 2 - tp.height / 2));
    }
    // Coloured boxes behind clades (larger clades first, so nested boxes
    // stay visible).
    for (final e in highlights.entries.toList()..sort((a, b) => b.key.tipCount.compareTo(a.key.tipCount))) {
      final sp = l.span(e.key);
      if (sp == null) continue;
      final x0 = (e.key.parent == null ? l.point(e.key).dx : (l.point(e.key).dx + l.point(e.key.parent!).dx) / 2) - 2;
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTRB(x0, sp.$1 - rowH / 2 + 1, l.groupRight - 4, sp.$2 + rowH / 2 - 1), const Radius.circular(5)),
        Paint()..color = e.value.withValues(alpha: s.highlightAlpha),
      );
    }
    // Band behind the selected clade's rows.
    if (selected != null) {
      final ys = [for (final n in l.rows) if (inSel.contains(n)) l.point(n).dy];
      if (ys.isNotEmpty) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(Rect.fromLTRB(l.point(selected!).dx - 6, ys.first - rowH / 2, l.groupRight - 4, ys.last + rowH / 2), const Radius.circular(6)),
          Paint()..color = accent.withValues(alpha: 0.10),
        );
      }
    }
    // Row of the hovered tip, to follow it to its name.
    final hv = hover;
    if (hv != null && (hv.isTip || l.collapsed.contains(hv)) && !l.hidden(hv)) {
      final o = l.point(hv);
      canvas.drawRect(Rect.fromLTRB(0, o.dy - rowH / 2, l.groupRight, o.dy + rowH / 2), Paint()..color = accent.withValues(alpha: 0.10));
    }
    // Branches, each in its colour (the selected clade in the accent).
    final cap = s.branchStyle == BranchStyle.square ? StrokeCap.square : StrokeCap.round;
    final paints = <Color, Paint>{};
    Paint line(Color c) => paints.putIfAbsent(
        c,
        () => Paint()
          ..color = c
          ..strokeWidth = s.lineW
          ..strokeCap = cap
          ..strokeJoin = StrokeJoin.round
          ..style = PaintingStyle.stroke);
    final selLine = Paint()
      ..color = accent
      ..strokeWidth = s.lineW + 1.2
      ..strokeCap = cap
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    for (final (cmds, n) in l.branchPaths(s.branchStyle)) {
      final path = Path();
      for (final (op, pts) in cmds) {
        switch (op) {
          case 'M':
            path.moveTo(pts[0].dx, pts[0].dy);
          case 'L':
            path.lineTo(pts[0].dx, pts[0].dy);
          case 'Q':
            path.quadraticBezierTo(pts[0].dx, pts[0].dy, pts[1].dx, pts[1].dy);
        }
      }
      canvas.drawPath(path, inSel.contains(n) ? selLine : line(branchColors[n] ?? s.branch));
    }
    // Collapsed clades: a triangle reaching the deepest tip.
    final end = l.left + l.maxX * l.scale;
    for (final n in l.collapsed) {
      if (l.hidden(n)) continue;
      final o = l.point(n);
      final c = inSel.contains(n) ? accent : (branchColors[n] ?? s.branch);
      final path = Path()
        ..moveTo(o.dx, o.dy)
        ..lineTo(end, o.dy - rowH * 0.42)
        ..lineTo(end, o.dy + rowH * 0.42)
        ..close();
      canvas.drawPath(path, Paint()..color = c.withValues(alpha: 0.25));
      canvas.drawPath(path, Paint()
        ..color = c
        ..style = PaintingStyle.stroke);
    }
    // Shortened branches: a gap with // in the middle of the branch.
    if (l.shape == TreeShape.phylogram) {
      for (final n in truncated) {
        if (l.hidden(n) || n.parent == null) continue;
        final m = l.breakPoint(n, s.branchStyle);
        canvas.drawRect(Rect.fromCenter(center: m, width: 8, height: s.lineW + 10), Paint()..color = background(m.dy));
        final mark = Paint()
          ..color = s.branch
          ..strokeWidth = math.max(1.2, s.lineW * 0.8);
        for (final dx in [-2.5, 2.5]) {
          canvas.drawLine(Offset(m.dx + dx - 2, m.dy + 5), Offset(m.dx + dx + 2, m.dy - 5), mark);
        }
      }
    }
    // Tip labels.
    for (final n in s.showLabels ? l.rows : const <TreeNode>[]) {
      final o = l.point(n);
      final collapsed = l.collapsed.contains(n);
      var x = (collapsed || s.align ? end : o.dx) + s.labelGap;
      final out = s.markOutgroup && n.isTip && outgroup.contains(n.name.toLowerCase().replaceAll('_', ' ').trim());
      // Dotted guide from the tip to its aligned name.
      if (s.align && !collapsed && end - o.dx > 6) {
        final guide = Paint()
          ..color = _Style.guide
          ..strokeWidth = 1;
        for (var gx = o.dx + 4; gx < end + s.labelGap - 3; gx += 4) {
          canvas.drawLine(Offset(gx, o.dy), Offset(math.min(gx + 1.5, end + s.labelGap - 3), o.dy), guide);
        }
      }
      if (s.tipDots && n.isTip && !s.align) x += s.dot;
      final color = inSel.contains(n) ? accent : (s.groupLabels && groupOf[n] != null ? _darker(groupColors[groupOf[n]]!) : s.label);
      final tp = TextPainter(
        text: span(
          n,
          TextStyle(
            fontFamily: s.family,
            fontSize: s.font,
            fontWeight: identical(n, hover) || inSel.contains(n) ? FontWeight.w700 : FontWeight.w400,
            color: color,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      if (out) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(Rect.fromLTWH(x - 3, o.dy - tp.height / 2 - 1, tp.width + 6, tp.height + 2), const Radius.circular(4)),
          Paint()..color = _Style.outgroup,
        );
      }
      tp.paint(canvas, Offset(x, o.dy - tp.height / 2));
    }
    // Bars with names beside clades.
    for (final b in l.bars) {
      final sp = l.span(b.node);
      if (sp == null) continue;
      final y0 = sp.$1 - rowH * 0.38, y1 = sp.$2 + rowH * 0.38;
      canvas.drawLine(Offset(b.x, y0), Offset(b.x, y1), Paint()
        ..color = b.mark.color
        ..strokeWidth = s.barStroke
        ..strokeCap = StrokeCap.butt);
      final tp = TextPainter(
        text: TextSpan(
          text: b.mark.text,
          style: TextStyle(fontFamily: s.family, fontSize: s.barText, fontWeight: FontWeight.w700, fontStyle: b.mark.italic ? FontStyle.italic : null, color: b.mark.color),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(b.x + 6, (y0 + y1) / 2 - tp.height / 2));
    }
    _drawHeat(_CanvasPen(canvas), l, s);
    // Points on the tips.
    if (s.tipDots) {
      for (final n in l.rows) {
        if (n.isTip) canvas.drawCircle(l.point(n), s.dot, Paint()..color = inSel.contains(n) ? accent : (branchColors[n] ?? s.branch));
      }
    }
    // Support values on internal branches (from the chosen minimum).
    if (s.support != TreeSupport.none) {
      final items = <_SupportItem>[];
      for (final n in l._x.keys) {
        if (n.isTip || n.parent == null || n.label == null) continue;
        final v = n.support;
        if ((v ?? 0) < s.supportMin) continue;
        items.add((o: l.point(n), text: n.label!, r: s.radius(v), color: s.supportColor(v)));
      }
      // On a background so a value never mixes with the branches; placed
      // so that no two values overlap.
      if (s.support == TreeSupport.numbers) {
        _drawSupports(_CanvasPen(canvas), s, items, background: (o) => background(o.dy).withValues(alpha: 0.85));
      }
      for (final it in items) {
        _drawMark(_CanvasPen(canvas), it.o, it.r, it.color, s.markShape);
      }
    }
    // Branch lengths above the branches.
    if (s.lengths) {
      for (final n in l._x.keys) {
        final len = n.length;
        if (n.parent == null || len == null) continue;
        final m = l.breakPoint(n, s.branchStyle);
        final tp = TextPainter(
          text: TextSpan(text: _lengthText(len), style: TextStyle(fontFamily: s.family, fontSize: math.max(7, s.supportFont - 1), color: _Style.muted)),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(canvas, Offset(m.dx - tp.width / 2, m.dy - tp.height - s.lineW / 2));
      }
    }
    // Hovered node.
    if (hover != null && !l.hidden(hover!)) {
      canvas.drawCircle(l.point(hover!), s.dot + 2.5, Paint()
        ..color = accent
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2);
    }
    // Scale bar.
    final bar = l.scaleBar();
    if (bar != null) {
      final barLine = Paint()
        ..color = s.branch
        ..strokeWidth = s.lineW;
      canvas.drawLine(bar.$1, bar.$2, barLine);
      for (final x in [bar.$1.dx, bar.$2.dx]) {
        canvas.drawLine(Offset(x, bar.$1.dy - 4), Offset(x, bar.$1.dy + 4), barLine);
      }
      final tp = TextPainter(
        text: TextSpan(text: bar.$3, style: TextStyle(fontFamily: s.family, fontSize: s.legendFont, color: _Style.muted)),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset((bar.$1.dx + bar.$2.dx) / 2 - tp.width / 2, bar.$1.dy + 6));
    }
    // Legend.
    final lg = l.legendBox;
    if (lg != null) {
      final o = l.legendOrigin;
      if (s.legendBox) {
        final r = RRect.fromRectAndRadius(o & lg.size, const Radius.circular(6));
        canvas.drawRRect(r, Paint()..color = s.background);
        canvas.drawRRect(r, Paint()
          ..color = const Color(0xFFD1D5DB)
          ..style = PaintingStyle.stroke);
      }
      if (lg.title.isNotEmpty) {
        final tp = TextPainter(
          text: TextSpan(text: lg.title, style: TextStyle(fontFamily: s.family, fontSize: s.legendFont + 1, fontWeight: FontWeight.w700, color: s.label)),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(canvas, o + Offset(lg.pad, lg.pad));
      }
      for (final (it, at) in lg.items) {
        final p = o + at;
        var x = p.dx;
        final mid = p.dy + s.legendFont * 0.65;
        if (it.symbol != null) {
          final tp = TextPainter(
            text: TextSpan(text: it.symbol, style: TextStyle(fontFamily: s.family, fontSize: s.legendFont, fontWeight: FontWeight.w700, color: s.branch)),
            textDirection: TextDirection.ltr,
          )..layout();
          tp.paint(canvas, Offset(x, p.dy));
          x += s.legendFont * 1.5;
        } else if (it.color != null) {
          if (it.box) {
            canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(x, mid - 5, 13, 10), const Radius.circular(2)), Paint()..color = it.color!);
          } else {
            canvas.drawCircle(Offset(x + 5, mid), 4.5, Paint()..color = it.color!);
          }
          x += 17;
        }
        final tp = TextPainter(text: TextSpan(text: it.label, style: _LegendBox.textStyle(it, s, it.heading ? s.label : const Color(0xFF4B5563))), textDirection: TextDirection.ltr)
          ..layout();
        tp.paint(canvas, Offset(x, p.dy));
      }
    }
  }

  @override
  bool shouldRepaint(_TreePainter old) => true;
}

/// The SALVE heatmap: one column per field, a cell per tip row, the column
/// titles turned above the first row.
void _drawHeat(_Pen pen, _Layout l, _Style st) {
  final h = l.heat;
  if (h == null) return;
  final step = h.cell + h.gap;
  for (final (j, title) in h.titles.indexed) {
    final cx = l.heatX + j * step + h.cell / 2;
    pen.text([_Run(title)], Offset(cx, l.top - 4), family: st.family, size: st.legendFont, color: _Style.muted, angle: -math.pi / 2);
  }
  // Joined columns (species delimitation): one bar per run of rows of the
  // same species, a small gap between species.
  for (final j in h.joined) {
    final x = l.heatX + j * step + h.cell * 0.2;
    final w = h.cell * 0.6;
    String? group;
    Color? fill;
    double top = 0, bottom = 0;
    void flush() {
      final f = fill;
      if (group != null && f != null) pen.rect(Rect.fromLTRB(x, top + 1, x + w, bottom - 1), f, radius: math.min(2, w / 2));
    }

    for (final (i, n) in l.rows.indexed) {
      final cells = h.cells[n.name];
      final c = n.isTip && cells != null && j < cells.length ? cells[j] : null;
      final y0 = l.top + i * l.rowH, y1 = y0 + l.rowH;
      if (c?.group != null && c!.group == group) {
        bottom = y1;
        continue;
      }
      flush();
      group = c?.group;
      fill = c?.fill;
      top = y0;
      bottom = y1;
    }
    flush();
  }
  for (final n in l.rows) {
    final cells = h.cells[n.name];
    if (cells == null) continue;
    final y = l.point(n).dy - h.cell / 2;
    for (final (j, c) in cells.indexed) {
      if (h.joined.contains(j)) continue;
      final r = Rect.fromLTWH(l.heatX + j * step, y, h.cell, h.cell);
      if (c.fill == null) {
        pen.rect(r, _Style.outgroup.withValues(alpha: 0.6), radius: 2);
        continue;
      }
      pen.rect(r, c.fill!, radius: 2);
      if (c.text.isNotEmpty) {
        final size = math.min(st.legendFont, h.cell * 0.55);
        final tw = _Pen.width([_Run(c.text)], st.family, size, bold: true);
        pen.text([_Run(c.text)], Offset(r.center.dx - tw / 2, r.center.dy), family: st.family, size: size, color: c.ink, bold: true);
      }
    }
  }
}

/// A support mark of radius [r] at [o] in [shape].
void _drawMark(_Pen pen, Offset o, double r, Color color, MarkShape shape) {
  switch (shape) {
    case MarkShape.circle:
      pen.circle(o, r, color);
    case MarkShape.square:
      pen.rect(Rect.fromCircle(center: o, radius: r * 0.9), color);
    case MarkShape.diamond:
      final d = r * 1.25;
      pen.fill([('M', [o.translate(0, -d)]), ('L', [o.translate(d, 0)]), ('L', [o.translate(0, d)]), ('L', [o.translate(-d, 0)])], color);
    case MarkShape.triangle:
      final d = r * 1.3;
      pen.fill([('M', [o.translate(0, -d)]), ('L', [o.translate(d * 0.95, d * 0.65)]), ('L', [o.translate(-d * 0.95, d * 0.65)])], color);
  }
}
