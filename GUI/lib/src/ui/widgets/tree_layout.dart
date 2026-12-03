part of 'tree_viewer.dart';

// Where every node, label, bar and legend of the tree figure goes.

/// Positions of the nodes: x from the drawn branch lengths (phylogram) or
/// depth (cladogram), y one row per visible tip or collapsed clade; the
/// title above, the row-group names, the scale bar and the legend.
class _Layout {
  _Layout._(this.root, this.rows, this._x, this._y, this.size, this.left, this.top, this.scale, this.collapsed, this.maxX, this.shape, this.rowH,
      this.groupW, this.groupRight, this.barLength, this.legendBox, this.legendOrigin, this.bars, this.heat, this.heatX);

  /// SALVE heatmap beside the labels, from [heatX].
  final _Heat? heat;
  final double heatX;

  final TreeNode root;
  final List<TreeNode> rows;
  final Map<TreeNode, double> _x, _y;
  final Size size;
  final double left, top, scale, maxX, rowH, groupW;

  /// Right edge of the row bands and their names (left of a side legend).
  final double groupRight;
  final Set<TreeNode> collapsed;
  final TreeShape shape;

  /// Scale bar length (0 = automatic, negative = hidden).
  final double barLength;
  final _LegendBox? legendBox;
  final Offset legendOrigin;

  /// Bars beside clades with their x (nested ones in columns further out).
  final List<({TreeNode node, _CladeMark mark, double x})> bars;

  /// Bottom of the last row.
  double get rowsBottom => top + rows.length * rowH;

  static _Layout compute(TreeNode root, Set<TreeNode> collapsed, TreeShape shape, double Function(TreeNode) labelWidth, double width,
      double rowH, double Function(TreeNode) length, double groupW,
      {required _Style style,
      double xScale = 1,
      double barLength = 0,
      List<List<_LegendItem>> legend = const [],
      LegendPosition legendPos = LegendPosition.below,
      List<(TreeNode, _CladeMark)> bars = const [],
      _Heat? heat,
      double treeW = 0}) {
    final rows = <TreeNode>[];
    final x = <TreeNode, double>{}, y = <TreeNode, double>{};
    int height(TreeNode n) => n.isTip || collapsed.contains(n) ? 0 : 1 + n.children.map(height).reduce(math.max);
    final depth = height(root);
    double place(TreeNode n, double px) {
      final nx = shape == TreeShape.phylogram ? px + (n.parent == null ? 0 : length(n)) : (depth - height(n)).toDouble();
      x[n] = nx;
      if (n.isTip || collapsed.contains(n)) {
        rows.add(n);
        y[n] = (rows.length - 1).toDouble();
      } else {
        final ys = [for (final c in n.children) place(c, nx)];
        y[n] = (ys.first + ys.last) / 2;
      }
      return y[n]!;
    }

    place(root, 0);
    var maxX = x.values.fold<double>(0, math.max);
    // Collapsed clades reach their deepest tip.
    for (final n in collapsed) {
      if (!x.containsKey(n)) continue;
      double deepest(TreeNode k, double acc) =>
          k.isTip ? acc : k.children.map((c) => deepest(c, acc + (shape == TreeShape.phylogram ? length(c) : 1))).reduce(math.max);
      maxX = math.max(maxX, x[n]! + deepest(n, 0));
    }
    if (maxX <= 0) maxX = 1;
    var labelW = 0.0;
    for (final n in rows) {
      labelW = math.max(labelW, labelWidth(n));
    }
    labelW = math.min(labelW + 8, width * 0.5);
    final left = style.margin + 4;
    final heatW = heat?.width ?? 0;
    final top = style.margin + 6 + style.titleH + (heat?.headerH ?? 0);
    final side = legend.isNotEmpty && legendPos == LegendPosition.right;
    final sideBox = side ? _LegendBox.compute(legend, style, vertical: true, maxWidth: width * 0.35) : null;
    final sideW = sideBox == null ? 0.0 : sideBox.size.width + 24;
    // Bars beside clades: a clade holding other labelled clades goes one
    // column further out; each column is as wide as its longest name.
    final shown = [for (final b in bars) if (x.containsKey(b.$1)) b];
    final level = <TreeNode, int>{};
    for (final b in [...shown]..sort((a, b) => a.$1.tipCount.compareTo(b.$1.tipCount))) {
      var lv = 0;
      for (final o in shown) {
        if (!identical(o.$1, b.$1) && level.containsKey(o.$1) && b.$1.nodes.contains(o.$1)) lv = math.max(lv, level[o.$1]! + 1);
      }
      level[b.$1] = lv;
    }
    final colW = <int, double>{};
    for (final (n, m) in shown) {
      final tp = TextPainter(
        text: TextSpan(text: m.text, style: TextStyle(fontFamily: style.family, fontSize: style.barText, fontWeight: FontWeight.w700, fontStyle: m.italic ? FontStyle.italic : null)),
        textDirection: TextDirection.ltr,
      )..layout();
      colW[level[n]!] = math.max(colW[level[n]!] ?? 0, tp.width + 16);
    }
    final barW = colW.values.fold(0.0, (a, b) => a + b);
    // The horizontal scale stretches (or shrinks) the branches only; the
    // drawing grows sideways past the set width when it is over 1.
    // Branches: the width set by the user ([treeW]) or what is left beside
    // the labels, heatmap, bars and legend, but never under 45 % of the
    // figure: with many extras the figure grows instead of squeezing the
    // tree.
    final room = width - left - labelW - heatW - barW - groupW - sideW - style.margin;
    final branchW = treeW > 0 ? treeW : math.max(room, width * 0.45);
    final scale = math.max(10.0, branchW) * xScale / maxX;
    final w = math.max(width, left + maxX * scale + labelW + heatW + barW + groupW + sideW + style.margin);
    final labelsRight = left + maxX * scale + labelW;
    double colX(int lv) => labelsRight + heatW + [for (var i = 0; i < lv; i++) colW[i] ?? 0].fold(0.0, (a, b) => a + b) + 4;
    final barList = [for (final (n, m) in shown) (node: n, mark: m, x: colX(level[n]!))];
    final barH = barLength < 0 || shape != TreeShape.phylogram ? 0.0 : 40.0;
    final rowsBottom = top + rows.length * rowH;
    _LegendBox? box;
    Offset origin;
    double h;
    final bottom = style.margin + 4;
    if (legend.isEmpty) {
      origin = Offset.zero;
      h = rowsBottom + barH + bottom;
    } else if (side) {
      box = sideBox;
      origin = Offset(w - sideW + 12, top);
      h = math.max(rowsBottom + barH, top + box!.size.height) + bottom;
    } else {
      box = _LegendBox.compute(legend, style, vertical: false, maxWidth: w - 2 * left);
      origin = Offset(left, rowsBottom + barH + 8);
      h = origin.dy + box.size.height + bottom;
    }
    return _Layout._(root, rows, x, {for (final e in y.entries) e.key: top + e.value * rowH + rowH / 2}, Size(w, h), left, top, scale, collapsed, maxX,
        shape, rowH, groupW, w - sideW, barLength, box, origin, barList, heat, labelsRight + 4);
  }

  bool hidden(TreeNode n) => !_x.containsKey(n);

  Offset point(TreeNode n) => Offset(left + _x[n]! * scale, _y[n]!);

  /// Middle of the branch above [n] (where a shortened branch shows `//`).
  Offset breakPoint(TreeNode n, [BranchStyle style = BranchStyle.square]) {
    final o = point(n);
    if (n.parent == null) return Offset(o.dx - 6, o.dy);
    final p = point(n.parent!);
    return style == BranchStyle.slanted ? Offset.lerp(p, o, 0.5)! : Offset((p.dx + o.dx) / 2, o.dy);
  }

  /// Centre of the first and of the last row of clade [n] (null when it is
  /// hidden inside a collapsed clade).
  (double, double)? span(TreeNode n) {
    if (hidden(n)) return null;
    if (n.isTip || collapsed.contains(n)) return (_y[n]!, _y[n]!);
    double? a, b;
    for (final k in n.nodes) {
      if ((k.isTip || collapsed.contains(k)) && _y.containsKey(k)) {
        final v = _y[k]!;
        a = a == null ? v : math.min(a, v);
        b = b == null ? v : math.max(b, v);
      }
    }
    return a == null ? null : (a, b!);
  }

  /// Branches as drawing commands (`M`, `L`, `Q` with their points) and the
  /// node whose colour each takes. Square: the vertical bar of a node takes
  /// the node's colour, the horizontal branch to a child the child's.
  /// Rounded and slanted: one line from the node to each child, in the
  /// child's colour.
  Iterable<(List<(String, List<Offset>)>, TreeNode)> branchPaths(BranchStyle style) sync* {
    for (final n in _x.keys) {
      if (n.isTip || collapsed.contains(n)) continue;
      final o = point(n);
      if (style == BranchStyle.square) {
        final ys = n.children.map((c) => _y[c]!).toList();
        yield ([('M', [Offset(o.dx, ys.reduce(math.min))]), ('L', [Offset(o.dx, ys.reduce(math.max))])], n);
      }
      for (final c in n.children) {
        final e = point(c);
        switch (style) {
          case BranchStyle.square:
            yield ([('M', [Offset(o.dx, e.dy)]), ('L', [e])], c);
          case BranchStyle.slanted:
            yield ([('M', [o]), ('L', [e])], c);
          case BranchStyle.rounded:
            final dy = e.dy - o.dy;
            final r = math.min(rowH * 0.5, math.min(dy.abs(), e.dx - o.dx));
            if (r <= 0.5) {
              yield ([('M', [o]), ('L', [Offset(o.dx, e.dy)]), ('L', [e])], c);
            } else {
              final sign = dy.sign;
              yield ([
                ('M', [o]),
                ('L', [Offset(o.dx, e.dy - sign * r)]),
                ('Q', [Offset(o.dx, e.dy), Offset(o.dx + r, e.dy)]),
                ('L', [e]),
              ], c);
            }
        }
      }
    }
  }

  /// Runs of consecutive rows of one group: (name, top, bottom).
  List<(String, double, double)> groups(Map<TreeNode, String> of) {
    final out = <(String, double, double)>[];
    String? current;
    double start = 0;
    for (final (i, n) in rows.indexed) {
      final v = of[n];
      final y0 = top + i * rowH;
      if (v != current) {
        if (current != null) out.add((current, start, y0));
        current = v;
        start = y0;
      }
    }
    if (current != null) out.add((current, start, top + rows.length * rowH));
    return out;
  }

  /// Node under [p]: its horizontal branch (from the parent's x to its own)
  /// within half a row, or the tip label.
  TreeNode? hit(Offset p) {
    TreeNode? best;
    var bestD = double.infinity;
    final reach = math.max(7.0, rowH / 2 - 1);
    for (final n in _x.keys) {
      final o = point(n);
      final x0 = n.parent == null ? o.dx - 12 : point(n.parent!).dx;
      final x1 = n.isTip || collapsed.contains(n) ? groupRight : o.dx + 4;
      final dy = (p.dy - o.dy).abs();
      if (p.dx < x0 - 4 || p.dx > x1 || dy > reach) continue;
      if (dy < bestD) {
        bestD = dy;
        best = n;
      }
    }
    return best;
  }

  /// Scale bar of a round length about a fifth of the tree (phylogram).
  (Offset, Offset, String)? scaleBar() {
    if (shape != TreeShape.phylogram || barLength < 0) return null;
    var nice = barLength;
    if (nice <= 0) {
      final target = maxX / 5;
      final mag = math.pow(10, (math.log(target) / math.ln10).floor()).toDouble();
      nice = [1, 2, 5, 10].map((k) => k * mag).lastWhere((v) => v <= target, orElse: () => mag);
    }
    final y = rowsBottom + 14;
    return (Offset(left, y), Offset(left + nice * scale, y), _fmt(nice));
  }

  static String _fmt(double v) =>
      v >= 1 ? (v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2)) : double.parse(v.toStringAsPrecision(2)).toString();
}

// ---------------------------------------------------------------------------
// Legend
// ---------------------------------------------------------------------------

/// One entry of the figure legend: a coloured dot or box, a symbol (`//`)
/// or a heading, with its text.
class _LegendItem {
  const _LegendItem(this.label, {this.color, this.box = false, this.heading = false, this.italic = false, this.symbol});
  final String label;
  final Color? color;
  final bool box, heading, italic;
  final String? symbol;
}

/// Legend items placed in a box: below the tree each group is a line with
/// its heading in a left column (the items wrap under each other); on the
/// right each item has its own line under its heading.
class _LegendBox {
  _LegendBox(this.items, this.size, this.title, this.pad);
  final List<(_LegendItem, Offset)> items;
  final Size size;
  final String title;
  final double pad;

  static TextStyle textStyle(_LegendItem it, _Style s, Color color) => TextStyle(
        fontFamily: s.family,
        fontSize: s.legendFont,
        fontWeight: it.heading ? FontWeight.w700 : FontWeight.w400,
        fontStyle: it.italic ? FontStyle.italic : null,
        color: color,
      );

  static double _textW(String text, TextStyle style) => (TextPainter(text: TextSpan(text: text, style: style), textDirection: TextDirection.ltr)..layout()).width;

  static double itemWidth(_LegendItem it, _Style s) =>
      _textW(it.label, textStyle(it, s, const Color(0xFF000000))) + (it.symbol != null ? s.legendFont * 1.5 : (it.color != null ? 17 : 0));

  static _LegendBox compute(List<List<_LegendItem>> lines, _Style s, {required bool vertical, required double maxWidth}) {
    final pad = s.legendBox ? 10.0 : 0.0;
    final lineH = s.legendFont * 1.7;
    final title = s.legendTitle.trim();
    var y = pad + (title.isEmpty ? 0 : lineH + 2);
    final out = <(_LegendItem, Offset)>[];
    var right = 0.0;
    if (vertical) {
      for (final (i, line) in lines.indexed) {
        if (i > 0) y += lineH * 0.4;
        for (final it in line) {
          out.add((it, Offset(pad + (it.heading ? 0 : 8), y)));
          right = math.max(right, pad + (it.heading ? 0 : 8) + itemWidth(it, s));
          y += lineH;
        }
      }
    } else {
      // A grid: headings in the first column, the entries of every line in
      // shared columns, so each entry sits exactly below the one above it.
      final headingW = lines.map((l) => l.where((it) => it.heading).map((it) => itemWidth(it, s)).fold(0.0, math.max)).fold(0.0, math.max);
      final x0 = pad + (headingW > 0 ? headingW + 14 : 0);
      const gap = 16.0;
      final entries = [for (final l in lines) l.where((it) => !it.heading).toList()];
      final most = entries.map((e) => e.length).fold(0, math.max);
      List<double> widths(int cols) {
        final w = List<double>.filled(math.max(1, cols), 0);
        for (final e in entries) {
          for (final (j, it) in e.indexed) {
            w[j % cols] = math.max(w[j % cols], itemWidth(it, s));
          }
        }
        return w;
      }

      var cols = math.max(1, most);
      var colW = widths(cols);
      while (cols > 1 && x0 + colW.fold(0.0, (a, b) => a + b) + gap * (cols - 1) > maxWidth - pad) {
        cols--;
        colW = widths(cols);
      }
      final colX = <double>[];
      var cx = x0;
      for (final w in colW) {
        colX.add(cx);
        cx += w + gap;
      }
      for (final (i, line) in lines.indexed) {
        for (final it in line.where((it) => it.heading)) {
          out.add((it, Offset(pad, y)));
        }
        final e = entries[i];
        for (final (j, it) in e.indexed) {
          if (j > 0 && j % cols == 0) y += lineH;
          out.add((it, Offset(colX[j % cols], y)));
          right = math.max(right, colX[j % cols] + colW[j % cols]);
        }
        y += lineH;
      }
    }
    if (title.isNotEmpty) right = math.max(right, pad + _textW(title, TextStyle(fontFamily: s.family, fontSize: s.legendFont + 1, fontWeight: FontWeight.w700)));
    return _LegendBox(out, Size(right + pad, y + pad - lineH * 0.3), title, pad);
  }
}

/// Branch length as a label: three significant digits.
String _lengthText(double v) => v == 0 ? '0' : (v >= 1 ? v.toStringAsFixed(2) : v.toStringAsPrecision(2));

// ---------------------------------------------------------------------------
// Painter
// ---------------------------------------------------------------------------
