part of 'tree_viewer.dart';

/// What the figure shows: tip labels, taxonomic groups and colours,
/// support classes, legends, the heat map and the layout to paint.
extension _TreeFigure on _TreeViewerState {
  List<TreeDelimitation> get _shownDelims => [
        for (final id in _delims) ?widget.delimitations.where((d) => d.id == id).firstOrNull,
      ];

  /// Width of the figure in pixels at 96 dpi.
  double get _width => _widthCm * _pxPerCm;

  /// Row height: 1.7 times the label size, times the vertical scale.
  double get _rowH => _font * _pt * 1.7 * _yScale;

  /// Thresholds of a preset for this tree's kind of support.
  List<double> _presetFroms(SupportPreset p) {
    final boot = widget.bootstrapScale;
    switch (p) {
      case SupportPreset.auto:
      case SupportPreset.three:
        return boot ? [70, 50, 0] : [95, 80, 0];
      case SupportPreset.two:
        return boot ? [70, 0] : [95, 0];
      case SupportPreset.four:
        return boot ? [90, 70, 50, 0] : [98, 95, 80, 0];
      case SupportPreset.five:
        return boot ? [90, 80, 70, 50, 0] : [99, 95, 90, 80, 0];
      case SupportPreset.quantiles:
        // Three classes cut at the tertiles of this tree's own values.
        final values = [for (final n in _tree?.nodes ?? const <TreeNode>[]) if (!n.isTip && n.support != null) n.support!]..sort();
        if (values.length < 3) return _presetFroms(SupportPreset.three);
        final hi = values[(values.length * 2 / 3).floor().clamp(0, values.length - 1)].roundToDouble();
        final lo = values[(values.length / 3).floor().clamp(0, values.length - 1)].roundToDouble();
        return [hi, if (lo < hi) lo, 0];
    }
  }

  List<SupportClass> _classesOf(List<double> froms) {
    final colors = supportColors(froms.length);
    return [for (final (i, f) in froms.indexed) (from: f, color: colors[i])];
  }

  /// The classes in use, in the editor's order.
  List<SupportClass> get _classes => _classesCustom ?? _classesOf(_presetFroms(_supportPreset));

  /// The classes in use, highest first (the figure and its legend).
  List<SupportClass> get _sortedClasses => [..._classes]..sort((a, b) => b.from.compareTo(a.from));

  /// The support classes as the figure shows them (see [supportClassRanges]).
  List<_LegendItem> _supportClasses() {
    final cls = _sortedClasses;
    return [
      for (final (i, label) in supportClassRanges([for (final c in cls) c.from.round()], _supportMin.round())) _LegendItem(label, color: cls[i].color),
    ];
  }

  /// Lowest rank all tips of [n] share (genus, family, order…), for the
  /// default name of its bar.
  String? _commonTaxon(TreeNode n) {
    for (final r in [TaxRank.genus, TaxRank.family, TaxRank.order, TaxRank.klass, TaxRank.phylum]) {
      final v = {for (final t in n.tips) _rank(r, t.name)};
      if (v.length == 1 && v.first.isNotEmpty) return v.first;
    }
    return null;
  }

  /// Distance from the root to the farthest tip.
  double _height(TreeNode root) {
    double h(TreeNode n) => n.isTip ? 0 : n.children.map((c) => (c.length ?? 0) + h(c)).reduce(math.max);
    return h(root);
  }

  double _median(Iterable<double> v) {
    final s = v.where((x) => x > 0).toList()..sort();
    return s.isEmpty ? 0 : s[s.length ~/ 2];
  }

  /// Length a shortened branch is drawn with: three times the median branch
  /// length, at least 5% of the tree height.
  double get _cap {
    final t = _tree!;
    return math.max(3 * _median(t.nodes.map((n) => n.length ?? 0)), 0.05 * _height(t));
  }

  /// Branches much longer than the rest: over 5× the median and over 30% of
  /// the tree height.
  List<TreeNode> _longBranches() {
    final t = _tree!;
    final m = _median(t.nodes.map((n) => n.length ?? 0)), h = _height(t);
    return [
      for (final n in t.nodes)
        if (n.parent != null && (n.length ?? 0) > 5 * m && (n.length ?? 0) > 0.3 * h) n,
    ];
  }

  double _drawnLength(TreeNode n) {
    final l = n.length ?? 0;
    return _truncated.contains(n) ? math.min(l, _cap) : l;
  }

  /// Rows of the drawing: tips and collapsed clades, top to bottom.
  List<TreeNode> _rows(TreeNode tree) {
    final rows = <TreeNode>[];
    void collect(TreeNode n) {
      if (n.isTip || _collapsed.contains(n)) {
        rows.add(n);
      } else {
        n.children.forEach(collect);
      }
    }

    collect(tree);
    return rows;
  }

  TipInfo _info(String name) => _tipCache.putIfAbsent(name, () => widget.tipInfo[name] ?? _byKey[_TreeViewerState._key(name)] ?? TipInfo.guess(name));

  String _display(String name) => name.replaceAll('_', ' ');

  String _field(TipField f, String name) {
    final i = _info(name);
    return switch (f) {
      TipField.label => _display(name),
      TipField.species => i.species,
      TipField.genus => i.genus,
      TipField.family => i.family,
      TipField.order => i.order,
      TipField.klass => i.klass,
      TipField.phylum => i.phylum,
      TipField.accession => i.accession,
      TipField.voucher => i.voucher,
      TipField.country => i.country,
      TipField.locality => i.locality,
      TipField.conservation => i.status.isEmpty ? '' : (i.statusName.isEmpty ? i.status : '${i.status} · ${i.statusName}'),
      TipField.commonName => i.commonName,
      TipField.endemic => i.endemic.isEmpty ? '' : '${context.l10n.colEndemic}: ${i.endemic}',
      TipField.biomes => i.biomes,
      TipField.trend => i.trend,
      TipField.officialList => i.officialList.isEmpty ? '' : '${context.l10n.colOfficialList}: ${i.officialList}',
    };
  }

  /// Label parts of tip [name] with their text (empty parts are left out;
  /// with none left, the tip name).
  List<(String, LabelPart)> _parts(String name) {
    if (_renamed[name] case final r?) return [(r.text, LabelPart(TipField.label, italic: r.italic, bold: r.bold))];
    final out = <(String, LabelPart)>[
      for (final p in _format)
        if (_field(p.field, name) case final v when v.isNotEmpty) (p.parens ? '($v)' : v, p),
    ];
    return out.isEmpty ? [(_display(name), const LabelPart(TipField.label))] : out;
  }

  String _plain(String name) => _parts(name).map((p) => p.$1).join(' ');

  /// Text of a row: the tip label, or the first tip and the count of a
  /// collapsed clade.
  String _rowText(TreeNode n) {
    if (!_collapsed.contains(n)) return _plain(n.name);
    final name = _cladeLabels[n]?.text;
    return name != null ? '$name (${n.tipCount})' : '${_plain(n.tips.first.name)} … (${n.tipCount})';
  }

  /// Styled label of a row; the searched text is highlighted where it
  /// occurs (on screen only: [search] is false for the exported figure).
  TextSpan _rowSpan(TreeNode n, TextStyle base, {bool search = true}) {
    final q = search ? _query : '';
    const mark = TextStyle(backgroundColor: _TreeViewerState._markColor, fontWeight: FontWeight.w800);
    if (_collapsed.contains(n)) return TextSpan(style: base, children: highlightSpans(_rowText(n), q, mark));
    final parts = _parts(n.name);
    return TextSpan(style: base, children: [
      for (final (i, (text, p)) in parts.indexed) ...[
        if (i > 0) const TextSpan(text: ' '),
        TextSpan(
          style: TextStyle(fontStyle: p.italic ? FontStyle.italic : FontStyle.normal, fontWeight: p.bold ? FontWeight.w700 : null),
          children: highlightSpans(text, q, mark),
        ),
      ],
    ]);
  }

  String _rank(TaxRank r, String name) {
    final i = _info(name);
    return switch (r) {
      TaxRank.species => i.species,
      TaxRank.genus => i.genus,
      TaxRank.family => i.family,
      TaxRank.order => i.order,
      TaxRank.klass => i.klass,
      TaxRank.phylum => i.phylum,
      TaxRank.kingdom => i.kingdom,
    };
  }

  /// Ranks with a value for at least one tip.
  List<TaxRank> _ranks(TreeNode tree) => [
        for (final r in TaxRank.values)
          if (tree.tips.any((t) => _rank(r, t.name).isNotEmpty)) r,
      ];

  /// Taxon of each row for [_colorBy] (a collapsed clade has one when all
  /// its tips share it) and the colour of each taxon.
  (Map<TreeNode, String>, Map<String, Color>) _groups(List<TreeNode> rows) {
    final by = _colorBy;
    if (by == null) return (const {}, const {});
    final of = <TreeNode, String>{};
    final colors = <String, Color>{};
    for (final n in rows) {
      final values = {for (final t in n.tips) _rank(by, t.name)};
      if (values.length != 1 || values.first.isEmpty) continue;
      final v = values.first;
      of[n] = v;
      // One colour per taxon, however many there are (no repeats).
      colors.putIfAbsent(v, () => SplacePalette.categoricalAt(colors.length));
    }
    return (of, colors);
  }

  /// Colour of the branch above each node: the clade colour of the nearest
  /// coloured ancestor, else (when branches follow the groups) the group all
  /// its tips share, else the branch colour.
  Map<TreeNode, Color> _branchColors(TreeNode tree, Map<TreeNode, String> groupOf, Map<String, Color> groupColors) {
    final out = <TreeNode, Color>{};
    String? group(TreeNode n) {
      if (groupOf.containsKey(n)) return groupOf[n];
      if (n.isTip || _collapsed.contains(n)) return null;
      final gs = {for (final c in n.children) group(c)};
      return gs.length == 1 ? gs.first : null;
    }

    final groupOfNode = <TreeNode, String?>{};
    if (_groupBranches && groupOf.isNotEmpty) {
      for (final n in tree.nodes) {
        groupOfNode[n] = group(n);
      }
    }
    void walk(TreeNode n, Color? inherited) {
      final own = _cladeColors[n] ?? inherited;
      final g = groupOfNode[n];
      out[n] = own ?? (g != null ? groupColors[g]! : _branchColor);
      if (!_collapsed.contains(n)) {
        for (final c in n.children) {
          walk(c, own);
        }
      }
    }

    walk(tree, null);
    return out;
  }

  String _rankLabel(AppLocalizations l10n, TaxRank r) => switch (r) {
        TaxRank.species => l10n.rankSpecies,
        TaxRank.genus => l10n.rankGenus,
        TaxRank.family => l10n.rankFamily,
        TaxRank.order => l10n.rankOrder,
        TaxRank.klass => l10n.rankClass,
        TaxRank.phylum => l10n.rankPhylum,
        TaxRank.kingdom => l10n.rankKingdom,
      };

  String _fieldLabel(AppLocalizations l10n, TipField f) => switch (f) {
        TipField.label => l10n.tipFieldOriginal,
        TipField.species => l10n.rankSpecies,
        TipField.genus => l10n.rankGenus,
        TipField.family => l10n.rankFamily,
        TipField.order => l10n.rankOrder,
        TipField.klass => l10n.rankClass,
        TipField.phylum => l10n.rankPhylum,
        TipField.accession => l10n.tipFieldAccession,
        TipField.voucher => l10n.tipFieldVoucher,
        TipField.country => l10n.tipFieldCountry,
        TipField.locality => l10n.tipFieldLocality,
        TipField.conservation => l10n.tipFieldConservation,
        TipField.commonName => l10n.colCommonNames,
        TipField.endemic => l10n.colEndemic,
        TipField.biomes => l10n.colBiomes,
        TipField.trend => l10n.colTrend,
        TipField.officialList => l10n.colOfficialList,
      };


  _Style get _style => _Style(
        family: _family,
        font: _font * _pt,
        supportFont: _supportFont * _pt,
        legendFont: _legendFont * _pt,
        titleFont: _titleFont * _pt,
        lineW: _lineW * _pt,
        dot: _dot * _pt,
        branch: _branchColor,
        label: _labelColor,
        background: _background,
        classes: _sortedClasses,
        support: _support,
        supportMin: _supportMin,
        supportBelow: _supportBelow,
        supportArrow: _supportArrow,
        supportCurved: _supportCurved,
        markShape: _markShape,
        barWidth: _barWidthPt * _pt,
        barFont: _barFontPt * _pt,
        heatGap: _heatGapPt * _pt,
        proportional: _proportional,
        tipDots: _tipDots,
        lengths: _lengths,
        showLabels: _showLabels,
        align: _align,
        labelGap: _labelGap * _pt,
        margin: _margin * _pt,
        branchStyle: _branchStyle,
        markOutgroup: _markOutgroup,
        highlightAlpha: _highlightOpacity / 100,
        groupRows: _groupRows,
        groupLabels: _groupLabels,
        legendBox: _legendBox,
        legendTitle: _legendTitle,
        title: _title,
      );

  /// The figure legend: support classes, outgroup, shortened branches,
  /// clade colours and the taxa of the colour groups, one group per line.
  List<List<_LegendItem>> _legendLines(Map<String, Color> groupColors) {
    final l10n = context.l10n;
    return [
      if (_support != TreeSupport.none && _supportInLegend)
        [
          _LegendItem(_supportLegendTitle.trim().isEmpty ? l10n.treeSupportLegend : _supportLegendTitle.trim(), heading: true),
          ..._supportClasses(),
          if (_supportMin > 0) _LegendItem(l10n.treeLegendUnmarked('${_supportMin.round()}')),
        ],
      if (widget.outgroup.isNotEmpty || _truncated.isNotEmpty)
        [
          _LegendItem(l10n.treeLegendMarks, heading: true),
          if (widget.outgroup.isNotEmpty) _LegendItem(l10n.treeOutgroupLegend, color: _Style.outgroup, box: true),
          if (_truncated.isNotEmpty) _LegendItem(l10n.treeShortenedLegend, symbol: '//'),
        ],
      if (groupColors.isNotEmpty && _colorBy != null)
        [
          _LegendItem(_rankLabel(l10n, _colorBy!), heading: true),
          for (final e in groupColors.entries)
            _LegendItem(e.key, color: e.value.withValues(alpha: _groupRows ? 0.45 : 1), box: _groupRows, italic: _colorBy == TaxRank.species || _colorBy == TaxRank.genus),
        ],
      if (_tree != null) ..._heatLegend(_tree!),
    ];
  }

  /// Some tip has a SALVE sheet (category, endemism, biomes).
  bool get _hasSalve => widget.tipInfo.values.any((i) => i.status.isNotEmpty);

  /// Biomes of the tips, in the order of [biomeColors] (others after).
  List<String> _biomesOf(TreeNode tree) {
    final found = <String>{
      for (final t in tree.tips)
        for (final b in _info(t.name).biomes.split(','))
          if (b.trim().isNotEmpty) b.trim(),
    };
    return [...biomeColors.keys.where(found.contains), ...(found.difference(biomeColors.keys.toSet()).toList()..sort())];
  }

  /// The heatmap columns chosen in the editor (rectangular layout).
  _Heat? _heatOf(TreeNode tree, _Style st) {
    final delims = _shownDelims;
    if ((_heat.isEmpty && delims.isEmpty) || _circular) return null;
    final l10n = context.l10n;
    final biomes = _heat.contains(HeatField.biomes) ? _biomesOf(tree) : const <String>[];
    final maxThreats = tree.tips.map((t) => _info(t.name).threats).fold(0, math.max);
    final titles = [
      if (_heat.contains(HeatField.status)) l10n.treeHeatStatus,
      if (_heat.contains(HeatField.trend)) l10n.colTrend,
      if (_heat.contains(HeatField.officialList)) l10n.colOfficialList,
      if (_heat.contains(HeatField.threats)) l10n.colThreats,
      if (_heat.contains(HeatField.endemic)) l10n.colEndemic,
      ...biomes,
    ];
    final salve = titles.length;
    titles.addAll([for (final d in delims) d.title]);
    if (titles.isEmpty) return null;
    // Delimitations: species number of each tip (by name, also with
    // spaces for underscores), and the species coloured alternately in the
    // order they appear down the tree.
    String key(String n) => n.toLowerCase().replaceAll('_', ' ').trim();
    final delimCells = <String, List<_HeatCell>>{};
    for (final (j, d) in delims.indexed) {
      final of = <String, int>{};
      for (final (i, sp) in d.species.indexed) {
        for (final tip in sp) {
          of[key(tip)] = i;
        }
      }
      final order = <int, int>{};
      for (final t in _rows(tree)) {
        for (final tip in t.tips) {
          final sp = of[key(tip.name)];
          if (sp != null) order.putIfAbsent(sp, () => order.length);
        }
      }
      for (final t in tree.tips) {
        final sp = of[key(t.name)];
        final list = delimCells.putIfAbsent(t.name, () => List.filled(delims.length, const _HeatCell(null)));
        if (sp != null) list[j] = _HeatCell(delimitationColors[(order[sp] ?? sp) % delimitationColors.length], '', Colors.white, '${d.id}#$sp');
      }
    }
    final cells = <String, List<_HeatCell>>{};
    for (final t in tree.tips) {
      final i = _info(t.name);
      final own = {for (final b in i.biomes.split(',')) b.trim()};
      cells[t.name] = [
        if (_heat.contains(HeatField.status))
          i.status.isEmpty ? const _HeatCell(null) : () {
            final (bg, fg) = iucnColors(i.status);
            return _HeatCell(bg, i.status, fg);
          }(),
        if (_heat.contains(HeatField.trend)) _HeatCell(trendColor(i.trend)),
        if (_heat.contains(HeatField.officialList)) _yesNo(i.officialList),
        if (_heat.contains(HeatField.threats))
          i.status.isEmpty
              ? const _HeatCell(null)
              : () {
                  // More threats, deeper red.
                  final c = Color.lerp(SplacePalette.yellow, SplacePalette.red900, maxThreats == 0 ? 0 : i.threats / maxThreats)!;
                  return _HeatCell(c, '${i.threats}', residueInk(c));
                }(),
        if (_heat.contains(HeatField.endemic))
          switch (i.endemic.toLowerCase()) {
            'sim' || 'yes' || 's' => const _HeatCell(Color(0xFF3A47AB)),
            'não' || 'nao' || 'no' || 'n' => const _HeatCell(Color(0xFFD1D5DB)),
            _ => const _HeatCell(null),
          },
        for (final b in biomes) _HeatCell(own.contains(b) ? (biomeColors[b] ?? const Color(0xFF6B7280)) : null),
        ...delimCells[t.name] ?? List.filled(delims.length, const _HeatCell(null)),
      ];
    }
    final cell = _heatCellPt > 0 ? _heatCellPt * _pt : _rowH * 0.78;
    final headerH = titles.map((x) => _Pen.width([_Run(x)], st.family, st.legendFont)).fold(0.0, math.max) + 6;
    return _Heat(titles, cells, cell, headerH, _heatGapPt * _pt, {for (var j = salve; j < titles.length; j++) j});
  }

  /// Legend of the heatmap: the categories present and the biome colours.
  List<List<_LegendItem>> _heatLegend(TreeNode tree) {
    if (_heat.isEmpty || _circular) return const [];
    final l10n = context.l10n;
    final codes = <String>{for (final t in tree.tips) _info(t.name).status}..remove('');
    const order = ['EX', 'EW', 'RE', 'CR', 'EN', 'VU', 'NT', 'LC', 'DD', 'NA', 'NE'];
    return [
      if (_heat.contains(HeatField.status) && codes.isNotEmpty)
        [
          _LegendItem(l10n.treeHeatStatusLegend, heading: true),
          for (final c in [...order.where(codes.contains), ...codes.where((c) => !order.contains(c))]) _LegendItem(c, color: iucnColors(c).$1, box: true),
        ],
      if (_heat.contains(HeatField.trend))
        [
          _LegendItem(l10n.colTrend, heading: true),
          for (final (v, label) in [('declinando', l10n.trendDeclining), ('estável', l10n.trendStable), ('aumentando', l10n.trendIncreasing), ('desconhecida', l10n.trendUnknown)])
            _LegendItem(label, color: trendColor(v) ?? _Style.outgroup, box: true),
        ],
      if (_heat.contains(HeatField.officialList))
        [
          _LegendItem(l10n.colOfficialList, heading: true),
          _LegendItem(l10n.treeHeatYes, color: const Color(0xFF3A47AB), box: true),
          _LegendItem(l10n.treeHeatNo, color: const Color(0xFFD1D5DB), box: true),
        ],
      if (_heat.contains(HeatField.threats))
        [
          _LegendItem(l10n.colThreats, heading: true),
          _LegendItem(l10n.treeHeatFew, color: SplacePalette.yellow, box: true),
          _LegendItem(l10n.treeHeatMany, color: SplacePalette.red900, box: true),
        ],
      if (_heat.contains(HeatField.endemic))
        [
          _LegendItem(l10n.colEndemic, heading: true),
          _LegendItem(l10n.treeHeatYes, color: const Color(0xFF3A47AB), box: true),
          _LegendItem(l10n.treeHeatNo, color: const Color(0xFFD1D5DB), box: true),
        ],
    ];
  }

  /// Bars beside clades: the ones named by hand and, with [_barRank], one
  /// per taxon of that rank (on the largest clade whose tips all share it).
  List<(TreeNode, _CladeMark)> _bars(TreeNode tree, Map<String, Color> groupColors) {
    final out = <(TreeNode, _CladeMark)>[for (final e in _cladeLabels.entries) (e.key, e.value)];
    final rank = _barRank;
    if (rank != null) {
      final italic = rank == TaxRank.genus || rank == TaxRank.species;
      final shared = <TreeNode, String?>{};
      String? value(TreeNode n) => shared.putIfAbsent(n, () {
            final v = {for (final t in n.tips) _rank(rank, t.name)};
            return v.length == 1 && v.first.isNotEmpty ? v.first : null;
          });
      void walk(TreeNode n) {
        final v = value(n);
        if (v != null && !_cladeLabels.containsKey(n)) {
          final color = rank == _colorBy && groupColors[v] != null ? _darker(groupColors[v]!) : _labelColor;
          out.add((n, (text: v, color: color, italic: italic)));
          return;
        }
        if (v == null && !_collapsed.contains(n)) n.children.forEach(walk);
      }

      walk(tree);
    }
    return out;
  }

  _Layout _layout(TreeNode tree, double width, Map<TreeNode, String> groupOf, Map<String, Color> groupColors) {
    final style = _style;
    double measure(TextSpan span) {
      final tp = TextPainter(text: span, textDirection: TextDirection.ltr)..layout();
      return tp.width;
    }

    final base = TextStyle(fontFamily: _family, fontSize: style.font);
    final bold = TextStyle(fontFamily: _family, fontSize: style.font, fontWeight: FontWeight.w700);
    final groupW = groupOf.isEmpty ? 0.0 : {for (final v in groupOf.values) v}.map((v) => measure(TextSpan(text: v, style: bold))).fold(0.0, math.max) + 22;
    final legend = _figLegend ? _legendLines(groupColors) : const <List<_LegendItem>>[];
    return _Layout.compute(
      tree,
      _collapsed,
      _shape,
      (n) => _showLabels ? measure(_rowSpan(n, base, search: false)) + (_tipDots && n.isTip ? style.dot : 0) + style.labelGap : 0,
      width,
      _rowH,
      _drawnLength,
      math.min(groupW, width * 0.25),
      xScale: _xScale,
      barLength: _scaleBar ? _barLength : -1,
      legend: legend,
      legendPos: _legendPos,
      style: style,
      bars: _bars(tree, groupColors),
      heat: _heatOf(tree, style),
      treeW: _treeWidthCm * _pxPerCm,
    );
  }

  _TreePainter _painter(_Layout layout, Map<TreeNode, String> groupOf, Map<String, Color> groupColors, {bool export = false, double zoom = 1}) => _TreePainter(
        layout: layout,
        zoom: zoom,
        highlights: _highlights,
        style: _style,
        accent: SplaceBlue.c500,
        query: export ? '' : _query,
        selected: export ? null : _selected,
        hover: export ? null : _hover,
        span: (n, base) => _rowSpan(n, base, search: !export),
        text: _rowText,
        outgroup: {for (final o in widget.outgroup) o.toLowerCase().replaceAll('_', ' ').trim()},
        truncated: _truncated,
        groupOf: groupOf,
        groupColors: groupColors,
        branchColors: _branchColors(layout.root, groupOf, groupColors),
        transparent: export && _transparent,
      );
}
