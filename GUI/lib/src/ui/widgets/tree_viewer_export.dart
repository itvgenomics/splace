part of 'tree_viewer.dart';

/// Export of the figure: PNG at the chosen resolution, SVG and the
/// tanglegram.
extension _TreeExport on _TreeViewerState {
  Future<void> _save(String ext, String content, {String? name}) async {
    final loc = await getSaveLocation(suggestedName: '${name ?? widget.fileName}.$ext');
    if (loc == null) return;
    await File(loc.path).writeAsString(content);
  }

  /// Pixels per figure pixel (1/96 in) of the PNG: the chosen DPI, with the
  /// longest side kept within 16 000 px.
  double _pngRatio(Size figure) {
    final ratio = _dpi / 96;
    final longest = math.max(figure.width, figure.height);
    return longest * ratio > 16000 ? 16000 / longest : ratio;
  }

  (int, int) _pngSize(Size figure) {
    final r = _pngRatio(figure);
    return ((figure.width * r).ceil(), (figure.height * r).ceil());
  }

  /// PNG of the figure at the chosen DPI, drawn off screen (no selection
  /// or search marks), with the DPI written in the file. Its size in
  /// centimetres is the figure's, whatever the screen.
  Future<void> _savePng() async {
    final tree = _tree;
    if (tree == null) return;
    final (groupOf, groupColors) = _groups(_rows(tree));
    final circle = _circular ? _circle(tree, groupOf, groupColors) : null;
    final layout = circle == null ? _layout(tree, _width, groupOf, groupColors) : null;
    final size = circle?.size ?? layout!.size;
    final ratio = _pngRatio(size);
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..scale(ratio);
    if (circle != null) {
      _drawCircle(_CanvasPen(canvas), circle, groupOf, groupColors, export: true);
    } else {
      _painter(layout!, groupOf, groupColors, export: true).paint(canvas, size);
    }
    final image = await recorder.endRecording().toImage((size.width * ratio).ceil(), (size.height * ratio).ceil());
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    if (bytes == null) return;
    final loc = await getSaveLocation(suggestedName: '${widget.fileName}.png');
    if (loc == null) return;
    await File(loc.path).writeAsBytes(pngWithDpi(bytes.buffer.asUint8List(), _dpi * ratio / (_dpi / 96)));
  }

  /// SVG file of [size] (its real size in centimetres) around [body].
  String _svgDocument(Size size, String body) {
    final family = '${_SvgPen.esc(_family)}, Arial, sans-serif';
    return '<svg xmlns="http://www.w3.org/2000/svg" width="${(size.width / _pxPerCm).toStringAsFixed(2)}cm" '
        'height="${(size.height / _pxPerCm).toStringAsFixed(2)}cm" viewBox="0 0 ${_SvgPen.f(size.width)} ${_SvgPen.f(size.height)}" '
        'font-family="$family">\n$body</svg>\n';
  }

  /// The two trees face to face, as SVG or as PNG at the chosen DPI.
  Future<void> _saveTangle({required bool svg}) async {
    final tree = _tree, other = _otherTree;
    if (tree == null || other == null || widget.compareWith.isEmpty) return;
    final l = _tangle(tree, _facing(other));
    final right = widget.compareWith[_otherIndex.clamp(0, widget.compareWith.length - 1)].label;
    final name = '${widget.fileName}_compare';
    if (svg) {
      final pen = _SvgPen();
      _drawTangle(pen, l, right, export: true);
      await _save('svg', _svgDocument(l.size, pen.b.toString()), name: name);
      return;
    }
    final ratio = _pngRatio(l.size);
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..scale(ratio);
    _drawTangle(_CanvasPen(canvas), l, right, export: true);
    final image = await recorder.endRecording().toImage((l.size.width * ratio).ceil(), (l.size.height * ratio).ceil());
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    if (bytes == null) return;
    final loc = await getSaveLocation(suggestedName: '$name.png');
    if (loc == null) return;
    await File(loc.path).writeAsBytes(pngWithDpi(bytes.buffer.asUint8List(), _dpi * ratio / (_dpi / 96)));
  }

  /// The same figure as SVG (vector, for journals and editing).
  String _svg(TreeNode tree) {
    final (groupOf, groupColors) = _groups(_rows(tree));
    if (_circular) {
      final c = _circle(tree, groupOf, groupColors);
      final pen = _SvgPen();
      _drawCircle(pen, c, groupOf, groupColors, export: true);
      return _svgDocument(c.size, pen.b.toString());
    }
    final layout = _layout(tree, _width, groupOf, groupColors);
    final st = _style;
    final colors = _branchColors(tree, groupOf, groupColors);
    String hex(Color c) => '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';
    String op(Color c) => c.a.toStringAsFixed(2);
    String esc(String s) => s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');
    String f(double v) => v.toStringAsFixed(1);
    final family = '${esc(st.family)}, Arial, sans-serif';
    // Size in centimetres (the figure's real size), drawn in 1/96 in units.
    final cm = (layout.size.width / _pxPerCm, layout.size.height / _pxPerCm);
    final b = StringBuffer()
      ..writeln('<svg xmlns="http://www.w3.org/2000/svg" width="${cm.$1.toStringAsFixed(2)}cm" height="${cm.$2.toStringAsFixed(2)}cm" '
          'viewBox="0 0 ${f(layout.size.width)} ${f(layout.size.height)}" font-family="$family">');
    if (!_transparent) b.writeln('<rect width="100%" height="100%" fill="${hex(st.background)}"/>');
    // Title.
    if (st.title.trim().isNotEmpty) {
      b.writeln('<text x="${f(layout.left)}" y="${f(st.margin + st.titleFont)}" font-size="${f(st.titleFont)}" font-weight="bold" fill="${hex(st.label)}">${esc(st.title)}</text>');
    }
    // Row backgrounds by taxon, named on the right.
    final groups = layout.groups(groupOf);
    if (st.groupRows) {
      for (final (name, y0, y1) in groups) {
        final c = groupColors[name]!;
        b
          ..writeln('<rect x="0" y="${f(y0)}" width="${f(layout.groupRight)}" height="${f(y1 - y0)}" fill="${hex(c)}" fill-opacity="0.2"/>')
          ..writeln('<text x="${f(layout.groupRight - 8)}" y="${f((y0 + y1) / 2 + st.font * 0.35)}" font-size="${st.font}" font-weight="bold" '
              'text-anchor="end" fill="${hex(c)}">${esc(name)}</text>');
      }
    }
    // Coloured boxes behind clades.
    for (final e in _highlights.entries.toList()..sort((a, b) => b.key.tipCount.compareTo(a.key.tipCount))) {
      final sp = layout.span(e.key);
      if (sp == null) continue;
      final x0 = (e.key.parent == null ? layout.point(e.key).dx : (layout.point(e.key).dx + layout.point(e.key.parent!).dx) / 2) - 2;
      b.writeln('<rect x="${f(x0)}" y="${f(sp.$1 - _rowH / 2 + 1)}" width="${f(layout.groupRight - 4 - x0)}" height="${f(sp.$2 - sp.$1 + _rowH - 2)}" rx="5" '
          'fill="${hex(e.value)}" fill-opacity="${st.highlightAlpha.toStringAsFixed(2)}"/>');
    }
    // Branches, each in its colour.
    final cap = st.branchStyle == BranchStyle.square ? 'square' : 'round';
    b.writeln('<g stroke-width="${st.lineW.toStringAsFixed(2)}" fill="none" stroke-linecap="$cap" stroke-linejoin="round">');
    for (final (cmds, n) in layout.branchPaths(st.branchStyle)) {
      final d = [for (final (op, pts) in cmds) '$op${pts.map((p) => '${f(p.dx)},${f(p.dy)}').join(' ')}'].join(' ');
      b.writeln('<path d="$d" stroke="${hex(colors[n] ?? st.branch)}"/>');
    }
    b.writeln('</g>');
    // Shortened branches: // on the branch.
    if (_shape == TreeShape.phylogram) {
      for (final n in _truncated) {
        if (layout.hidden(n) || n.parent == null) continue;
        final m = layout.breakPoint(n, st.branchStyle);
        var gap = st.background;
        if (st.groupRows) {
          for (final (name, y0, y1) in groups) {
            if (m.dy >= y0 && m.dy < y1) gap = Color.alphaBlend(groupColors[name]!.withValues(alpha: 0.2), gap);
          }
        }
        b.writeln('<rect x="${f(m.dx - 4)}" y="${f(m.dy - 6)}" width="8" height="12" fill="${hex(gap)}"/>');
        for (final dx in [-2.5, 2.5]) {
          b.writeln('<line x1="${f(m.dx + dx - 2)}" y1="${f(m.dy + 5)}" x2="${f(m.dx + dx + 2)}" y2="${f(m.dy - 5)}" stroke="${hex(st.branch)}" stroke-width="1.3"/>');
        }
      }
    }
    // Branch lengths.
    if (st.lengths) {
      for (final n in tree.nodes) {
        if (n.parent == null || n.length == null || layout.hidden(n)) continue;
        final m = layout.breakPoint(n, st.branchStyle);
        b.writeln('<text x="${f(m.dx)}" y="${f(m.dy - st.lineW / 2 - 2)}" font-size="${math.max(7.0, st.supportFont - 1).toStringAsFixed(1)}" '
            'text-anchor="middle" fill="${hex(_Style.muted)}">${_lengthText(n.length!)}</text>');
      }
    }
    // Tip labels.
    final out = {for (final o in widget.outgroup) o.toLowerCase().replaceAll('_', ' ').trim()};
    final end = layout.left + layout.maxX * layout.scale;
    for (final n in layout.rows) {
      final o = layout.point(n);
      final collapsed = _collapsed.contains(n);
      if (collapsed) {
        b.writeln('<path d="M${f(o.dx)},${f(o.dy)} L${f(end)},${f(o.dy - _rowH * 0.42)} L${f(end)},${f(o.dy + _rowH * 0.42)} Z" '
            'fill="${hex(colors[n] ?? st.branch)}" fill-opacity="0.25" stroke="${hex(colors[n] ?? st.branch)}"/>');
      }
      if (st.tipDots && n.isTip) b.writeln('<circle cx="${f(o.dx)}" cy="${f(o.dy)}" r="${f(st.dot)}" fill="${hex(colors[n] ?? st.branch)}"/>');
      if (!st.showLabels) continue;
      var x = (collapsed || st.align ? end : o.dx) + st.labelGap;
      if (st.align && !collapsed && end - o.dx > 6) {
        b.writeln('<line x1="${f(o.dx + 4)}" y1="${f(o.dy)}" x2="${f(end + st.labelGap - 3)}" y2="${f(o.dy)}" stroke="${hex(_Style.guide)}" stroke-width="1" stroke-dasharray="1.5,2.5"/>');
      }
      if (st.tipDots && n.isTip && !st.align) x += st.dot;
      final isOut = st.markOutgroup && n.isTip && out.contains(n.name.toLowerCase().replaceAll('_', ' ').trim());
      final labelColor = st.groupLabels && groupOf[n] != null ? _darker(groupColors[groupOf[n]]!) : st.label;
      final spans = collapsed
          ? esc(_rowText(n))
          : [
              for (final (text, p) in _parts(n.name))
                '<tspan${p.italic ? ' font-style="italic"' : ''}${p.bold || isOut ? ' font-weight="bold"' : ''}>${esc(text)}</tspan>',
            ].join(' ');
      if (isOut) {
        final w = TextPainter(text: _rowSpan(n, TextStyle(fontFamily: st.family, fontSize: st.font), search: false), textDirection: TextDirection.ltr)..layout();
        b.writeln('<rect x="${f(x - 3)}" y="${f(o.dy - w.height / 2 - 1)}" width="${f(w.width + 6)}" height="${f(w.height + 2)}" rx="4" fill="${hex(_Style.outgroup)}"/>');
      }
      b.writeln('<text x="${f(x)}" y="${f(o.dy + st.font * 0.35)}" font-size="${st.font}" fill="${hex(labelColor)}" xml:space="preserve">$spans</text>');
    }
    // Bars with names beside clades.
    for (final bar in layout.bars) {
      final sp = layout.span(bar.node);
      if (sp == null) continue;
      final y0 = sp.$1 - _rowH * 0.38, y1 = sp.$2 + _rowH * 0.38;
      final c = hex(bar.mark.color);
      b
        ..writeln('<line x1="${f(bar.x)}" y1="${f(y0)}" x2="${f(bar.x)}" y2="${f(y1)}" stroke="$c" stroke-width="${f(st.barStroke)}"/>')
        ..writeln('<text x="${f(bar.x + 6)}" y="${f((y0 + y1) / 2 + st.barText * 0.35)}" font-size="${f(st.barText)}" font-weight="bold"'
            '${bar.mark.italic ? ' font-style="italic"' : ''} fill="$c">${esc(bar.mark.text)}</text>');
    }
    {
      final pen = _SvgPen();
      _drawHeat(pen, layout, st);
      b.write(pen.b);
    }
    // Support.
    if (st.support != TreeSupport.none) {
      final items = <_SupportItem>[];
      for (final n in tree.nodes) {
        if (n.isTip || n.parent == null || n.label == null || layout.hidden(n)) continue;
        final v = n.support ?? 0;
        if (v < st.supportMin) continue;
        items.add((o: layout.point(n), text: n.label!, r: st.radius(n.support), color: st.supportColor(n.support)));
      }
      if (st.support == TreeSupport.numbers) {
        final pen = _SvgPen();
        _drawSupports(pen, st, items);
        b.write(pen.b);
      }
      for (final it in items) {
        final pen = _SvgPen();
        _drawMark(pen, it.o, it.r, it.color, st.markShape);
        b.write(pen.b);
      }
    }
    // Scale bar.
    final bar = layout.scaleBar();
    if (bar != null) {
      final c = hex(st.branch);
      final w = f(st.lineW);
      b
        ..writeln('<line x1="${f(bar.$1.dx)}" y1="${f(bar.$1.dy)}" x2="${f(bar.$2.dx)}" y2="${f(bar.$2.dy)}" stroke="$c" stroke-width="$w"/>')
        ..writeln('<line x1="${f(bar.$1.dx)}" y1="${f(bar.$1.dy - 4)}" x2="${f(bar.$1.dx)}" y2="${f(bar.$1.dy + 4)}" stroke="$c" stroke-width="$w"/>')
        ..writeln('<line x1="${f(bar.$2.dx)}" y1="${f(bar.$2.dy - 4)}" x2="${f(bar.$2.dx)}" y2="${f(bar.$2.dy + 4)}" stroke="$c" stroke-width="$w"/>')
        ..writeln('<text x="${f((bar.$1.dx + bar.$2.dx) / 2)}" y="${f(bar.$1.dy + 6 + st.legendFont)}" font-size="${f(st.legendFont)}" text-anchor="middle" '
            'fill="${hex(_Style.muted)}">${bar.$3}</text>');
    }
    // Legend.
    final lg = layout.legendBox;
    if (lg != null) {
      final o = layout.legendOrigin;
      if (st.legendBox) {
        b.writeln('<rect x="${f(o.dx)}" y="${f(o.dy)}" width="${f(lg.size.width)}" height="${f(lg.size.height)}" rx="6" '
            'fill="${hex(st.background)}" stroke="#d1d5db"/>');
      }
      if (lg.title.isNotEmpty) {
        b.writeln('<text x="${f(o.dx + lg.pad)}" y="${f(o.dy + lg.pad + st.legendFont)}" font-size="${f(st.legendFont + 1)}" font-weight="bold" '
            'fill="${hex(st.label)}">${esc(lg.title)}</text>');
      }
      for (final (it, at) in lg.items) {
        final p = o + at;
        var x = p.dx;
        final mid = p.dy + st.legendFont * 0.65;
        if (it.symbol != null) {
          b.writeln('<text x="${f(x)}" y="${f(p.dy + st.legendFont)}" font-size="${st.legendFont}" font-weight="bold" fill="${hex(st.branch)}">${esc(it.symbol!)}</text>');
          x += st.legendFont * 1.5;
        } else if (it.color != null) {
          final c = it.color!;
          b.writeln(it.box
              ? '<rect x="${f(x)}" y="${f(mid - 5)}" width="13" height="10" rx="2" fill="${hex(c)}" fill-opacity="${op(c)}"/>'
              : '<circle cx="${f(x + 5)}" cy="${f(mid)}" r="4.5" fill="${hex(c)}"/>');
          x += 17;
        }
        b.writeln('<text x="${f(x)}" y="${f(p.dy + st.legendFont)}" font-size="${st.legendFont}"${it.heading ? ' font-weight="bold"' : ''}'
            '${it.italic ? ' font-style="italic"' : ''} fill="${hex(it.heading ? st.label : const Color(0xFF4B5563))}">${esc(it.label)}</text>');
      }
    }
    b.writeln('</svg>');
    return b.toString();
  }
}
