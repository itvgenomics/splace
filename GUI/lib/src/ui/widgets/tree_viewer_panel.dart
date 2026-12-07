part of 'tree_viewer.dart';

/// The editor window: top bar, side panel tabs, the pan/zoom canvas,
/// the node menu and the selection bar.
extension _TreePanel on _TreeViewerState {
  /// One button per species delimitation (tool · tree): each adds or
  /// removes its column of bars beside the labels.
  Widget _delimButtons(BuildContext context, {bool heading = true}) {
    final l10n = context.l10n;
    final t = context.tokens;
    return Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
      if (heading)
      SplaceTooltip(
        message: l10n.treeDelimitationInfo,
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Kicker(l10n.treeDelimitation, size: 10.5),
          const SizedBox(width: 4),
          Icon(FA.circleInfo, size: 11, color: t.textFaint),
        ]),
      ),
      for (final d in widget.delimitations)
        ChipButton(
          label: d.label,
          icon: _delims.contains(d.id) ? FA.check : null,
          keepIcon: _delims.contains(d.id),
          style: _delims.contains(d.id) ? ChipButtonStyle.accent : ChipButtonStyle.neutral,
          tooltip: _circular ? l10n.treeDelimitationCircular : null,
          onPressed: _circular ? null : () => _toggleDelim(d.id),
        ),
    ]);
  }


  void _openEditor({bool compare = false}) {
    if (_editor != null) return;
    _set(() {
      _comparing = compare && widget.compareWith.isNotEmpty;
      if (_comparing) {
        _tab = _Tab.compare;
        _loadOther();
      } else if (_tab == _Tab.compare) {
        _tab = _Tab.tree;
      }
      _fitPending = true;
      _fitPage = false;
      _selected = null;
      _hover = null;
    });
    final route = PageRouteBuilder<void>(
      transitionDuration: const Duration(milliseconds: 160),
      reverseTransitionDuration: const Duration(milliseconds: 120),
      pageBuilder: (context, _, _) => ValueListenableBuilder<int>(valueListenable: _changes, builder: (context, _, _) => _workspace(context)),
      transitionsBuilder: (context, a, _, child) => FadeTransition(opacity: a, child: child),
    );
    _editor = route;
    unawaited(Navigator.of(context).push(route).whenComplete(() {
      _editor = null;
      if (mounted) _set(() => _hover = null);
    }));
  }

  void _closeEditor() {
    final r = _editor;
    if (r != null && r.isActive) r.navigator?.removeRoute(r);
  }

  /// Reads and roots the tree chosen for the comparison.
  void _loadOther() {
    if (widget.compareWith.isEmpty) return;
    final i = _otherIndex.clamp(0, widget.compareWith.length - 1);
    if (_otherLoaded == i) return;
    _otherLoaded = i;
    final o = widget.compareWith[i];
    try {
      var t = parseNewick(o.load());
      try {
        t = o.outgroup.isNotEmpty ? rootOnOutgroup(t, o.outgroup) : midpointRoot(t);
      } catch (_) {
        t = midpointRoot(t);
      }
      ladderize(t, outgroup: o.outgroup);
      _otherTree = t;
      _otherError = null;
    } catch (e) {
      _otherTree = null;
      _otherError = '$e';
    }
  }

  /// Puts the figure in the middle of the canvas: as wide as it fits, or
  /// (with [page]) wholly visible.
  void _fit(Size figure, Size view, {bool page = false}) {
    const pad = 36.0, status = 40.0;
    final sw = (view.width - 2 * pad) / figure.width;
    final sh = (view.height - 2 * pad - status) / figure.height;
    _scale = (page ? math.min(sw, sh) : sw).clamp(0.1, 4.0);
    final w = figure.width * _scale, h = figure.height * _scale;
    _pan = Offset((view.width - w) / 2, page ? math.max(pad, (view.height - status - h) / 2) : pad);
  }

  void _zoomAt(Offset at, double scale) {
    final s = scale.clamp(0.1, 8.0);
    final fig = (at - _pan) / _scale;
    _scale = s;
    _pan = at - fig * s;
  }

  void _wheel(PointerScrollEvent e) {
    final keys = HardwareKeyboard.instance;
    _set(() {
      if (keys.isControlPressed || keys.isMetaPressed) {
        _zoomAt(e.localPosition, _scale * math.pow(0.998, e.scrollDelta.dy).toDouble());
      } else if (keys.isShiftPressed) {
        _pan -= Offset(e.scrollDelta.dy, 0);
      } else {
        _pan -= e.scrollDelta;
      }
    });
  }

  /// Smallest clade holding [a] and [b].
  TreeNode _mrca(TreeNode a, TreeNode b) {
    final up = <TreeNode>{};
    for (TreeNode? n = a; n != null; n = n.parent) {
      up.add(n);
    }
    for (TreeNode? n = b; n != null; n = n.parent) {
      if (up.contains(n)) return n;
    }
    return _tree!;
  }

  void _select(TreeNode? hit) {
    final cur = _selected;
    _set(() {
      _selected = hit != null && cur != null && HardwareKeyboard.instance.isShiftPressed ? _mrca(cur, hit) : hit;
    });
  }

  /// Right-click menu of node [n].
  Future<void> _nodeMenu(Offset global, TreeNode n) async {
    final l10n = context.l10n;
    final tree = _tree!;
    _set(() => _selected = n);
    final truncated = _truncated.contains(n);
    final items = <(String, VoidCallback?, bool)>[
      (l10n.treeRootHere, identical(n, tree) ? null : _rootOnSelected, false),
      if (n.parent != null) (l10n.treeSelectParent, () => _set(() => _selected = n.parent), false),
      if (!n.isTip) (l10n.treeRotateClade, _rotateSelected, false),
      if (!n.isTip) (_collapsed.contains(n) ? l10n.treeExpand : l10n.treeCollapse, () => _toggleCollapse(n), false),
      (l10n.treeColorClade, () => _colorClade(n), false),
      if (_cladeColors.containsKey(n)) (l10n.treeRemoveColor, () => _edit(() => _cladeColors.remove(n)), false),
      (l10n.treeHighlightClade, () => _highlightClade(n), false),
      if (_highlights.containsKey(n)) (l10n.treeRemoveHighlight, () => _edit(() => _highlights.remove(n)), false),
      (l10n.treeCladeLabel, () => _labelClade(n), false),
      if (n.isTip) (l10n.treeRenameTip, () => _renameTip(n), false),
      if (widget.onIdentify != null) (l10n.treeIdentify, () => _identify(n), false),
      if (n.parent != null && (n.length ?? 0) > 0) (truncated ? l10n.treeRestoreBranch : l10n.treeShortenBranch, () => _toggleTruncate(n), false),
      if (n.parent != null && tree.tipCount - n.tipCount >= 2) (l10n.treeRemoveFromFigure, () => _prune(n), true),
    ];
    final t = context.tokens;
    final v = await showMenu<int>(
      context: context,
      position: RelativeRect.fromLTRB(global.dx, global.dy, global.dx + 1, global.dy + 1),
      items: [
        for (final (i, (label, f, danger)) in items.indexed)
          PopupMenuItem<int>(
            value: i,
            enabled: f != null,
            height: 34,
            child: Text(label, style: TextStyle(fontSize: 13, color: danger ? SplaceTokens.danger : t.text, fontWeight: danger ? FontWeight.w600 : null)),
          ),
      ],
    );
    if (v != null) items[v].$2?.call();
  }

  Widget _workspace(BuildContext context) {
    final t = context.tokens;
    final tree = _tree;
    if (tree == null) return const SizedBox.shrink();
    String norm(String s) => s.toLowerCase().replaceAll('_', ' ').trim();
    final matches = _query.isEmpty ? 0 : tree.tips.where((n) => _plain(n.name).toLowerCase().contains(_query) || norm(n.name).contains(_query)).length;
    bool canvasFocused() => _editorFocus.hasPrimaryFocus;
    return Material(
      color: t.bg,
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.keyZ, control: true): _undoEdit,
          const SingleActivator(LogicalKeyboardKey.keyZ, meta: true): _undoEdit,
          const SingleActivator(LogicalKeyboardKey.keyY, control: true): _redoEdit,
          const SingleActivator(LogicalKeyboardKey.keyZ, control: true, shift: true): _redoEdit,
          const SingleActivator(LogicalKeyboardKey.keyZ, meta: true, shift: true): _redoEdit,
          const SingleActivator(LogicalKeyboardKey.delete): () {
            final s = _selected;
            if (canvasFocused() && s != null && s.parent != null && tree.tipCount - s.tipCount >= 2) _prune(s);
          },
          const SingleActivator(LogicalKeyboardKey.escape): () {
            if (_selected != null) {
              _set(() => _selected = null);
            } else {
              _closeEditor();
            }
          },
        },
        child: Focus(
          focusNode: _editorFocus,
          autofocus: true,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _topBar(context, tree),
            Expanded(
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                _sidePanel(context, tree, matches),
                Expanded(child: _canvas(context, tree)),
              ]),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _topBar(BuildContext context, TreeNode tree) {
    final t = context.tokens;
    final l10n = context.l10n;
    Widget icon(IconData i, String tip, VoidCallback? onPressed) =>
        IconButton(tooltip: tip, onPressed: onPressed, visualDensity: VisualDensity.compact, icon: Icon(i, size: 14));
    Widget divider() => Container(width: 1, height: 26, margin: const EdgeInsets.symmetric(horizontal: 10), color: t.border);
    final pngLabel = 'PNG (${_dpi.round()} dpi)';
    return Container(
      height: 60,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(color: t.surface, border: Border(bottom: BorderSide(color: t.border))),
      child: Row(children: [
        icon(FA.xmark, l10n.close, _closeEditor),
        const SizedBox(width: 6),
        Container(
          width: 34,
          height: 34,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: t.accentSoft, borderRadius: BorderRadius.circular(9), border: Border.all(color: t.accentSoftBorder)),
          child: Icon(FA.diagramProject, size: 14, color: t.accent),
        ),
        const SizedBox(width: 10),
        Flexible(
          child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(l10n.treeEditorTitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: t.text)),
            if (widget.title.isNotEmpty)
              Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: t.textMuted)),
          ]),
        ),
        const SizedBox(width: 16),
        if (widget.compareWith.isNotEmpty)
          Seg<bool>(
            value: _comparing,
            options: [(false, l10n.treeModeEdit), (true, l10n.treeCompare)],
            onChanged: (v) => _set(() {
              _comparing = v;
              _selected = null;
              _tangleHover = null;
              if (v) {
                _loadOther();
                _tab = _Tab.compare;
              } else if (_tab == _Tab.compare) {
                _tab = _Tab.tree;
              }
              _fitPending = true;
            }),
          ),
        if (_comparing) ...[
          const SizedBox(width: 8),
          IconBtn(
            icon: FA.arrowRightArrowLeft,
            tooltip: '${l10n.treeSwapSides} · ${l10n.treeSwapSidesInfo}',
            active: _swapSides,
            bordered: true,
            onPressed: () => _set(() {
              _swapSides = !_swapSides;
              _tangleHover = null;
            }),
          ),
        ],
        const Spacer(),
        icon(FA.rotateLeft, '${l10n.treeUndo} (Ctrl+Z)', _undo.isEmpty ? null : _undoEdit),
        icon(FA.rotateRight, '${l10n.treeRedo} (Ctrl+Y)', _redo.isEmpty ? null : _redoEdit),
        const SizedBox(width: 4),
        ChipButton(
          label: l10n.treeReset,
          onPressed: _undo.isEmpty
              ? null
              : () => _edit(() {
                    _rooting = widget.outgroup.isNotEmpty ? TreeRooting.outgroup : TreeRooting.midpoint;
                    _build();
                  }),
        ),
        divider(),
        icon(FA.magnifyingGlassMinus, l10n.treeZoomOut, () => _set(() => _zoomAt(_viewport.center(Offset.zero), _scale / 1.25))),
        SizedBox(
          width: 48,
          child: Text('${(_scale * 100).round()}%',
              textAlign: TextAlign.center, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: t.textMuted)),
        ),
        icon(FA.magnifyingGlassPlus, l10n.treeZoomIn, () => _set(() => _zoomAt(_viewport.center(Offset.zero), _scale * 1.25))),
        const SizedBox(width: 4),
        ChipButton(label: l10n.treeFitWidth, onPressed: () => _set(() => _fitPending = true)),
        const SizedBox(width: 6),
        ChipButton(
          label: l10n.treeFitPage,
          onPressed: () => _set(() {
            _fitPending = true;
            _fitPage = true;
          }),
        ),
        divider(),
        PopupMenuButton<String>(
          tooltip: l10n.treeExport,
          position: PopupMenuPosition.under,
          onSelected: (v) => switch (v) {
            'nwk' => _save('nwk', toNewick(tree)),
            'svg' => _comparing ? _saveTangle(svg: true) : _save('svg', _svg(tree)),
            _ => _comparing ? _saveTangle(svg: false) : _savePng(),
          },
          itemBuilder: (context) => [
            const PopupMenuItem(value: 'nwk', height: 36, child: Text('Newick', style: TextStyle(fontSize: 13))),
            const PopupMenuItem(value: 'svg', height: 36, child: Text('SVG', style: TextStyle(fontSize: 13))),
            PopupMenuItem(value: 'png', height: 36, child: Text(pngLabel, style: const TextStyle(fontSize: 13))),
          ],
          child: IgnorePointer(child: ChipButton(label: l10n.treeExportMenu, icon: FA.fileExport, keepIcon: true, style: ChipButtonStyle.soft, onPressed: () {})),
        ),
        const SizedBox(width: 8),
        FilledButton(onPressed: _closeEditor, child: Text(l10n.treeDone)),
      ]),
    );
  }

  Widget _sidePanel(BuildContext context, TreeNode tree, int matches) {
    final t = context.tokens;
    final l10n = context.l10n;
    final tabs = [
      (_Tab.tree, FA.diagramProject, l10n.treeTabTree),
      (_Tab.branches, FA.codeBranch, l10n.treeTabBranches),
      (_Tab.labels, FA.font, l10n.treeTabLabels),
      (_Tab.colours, FA.palette, l10n.treeTabColours),
      (_Tab.legend, FA.listCheck, l10n.treeFigureLegend),
      (_Tab.export, FA.fileExport, l10n.treeTabFigure),
      if (widget.compareWith.isNotEmpty) (_Tab.compare, FA.clone, l10n.treeTabCompare),
    ];
    Widget railItem(_Tab tab, IconData icon, String label) {
      final on = tab == _tab;
      return Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Material(
          color: on ? t.accentSoft : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: () => _set(() {
              _tab = tab;
              if (tab == _Tab.compare && !_comparing) {
                _comparing = true;
                _loadOther();
                _fitPending = true;
              }
            }),
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
              decoration: BoxDecoration(borderRadius: BorderRadius.circular(10), border: Border.all(color: on ? t.accentSoftBorder : Colors.transparent)),
              child: Column(children: [
                Icon(icon, size: 15, color: on ? t.accent : t.textMuted),
                const SizedBox(height: 6),
                Text(label,
                    textAlign: TextAlign.center,
                    maxLines: 3,
                    style: TextStyle(fontSize: 11, height: 1.2, fontWeight: FontWeight.w600, color: on ? t.accentText : t.textMuted)),
              ]),
            ),
          ),
        ),
      );
    }

    final title = tabs.where((x) => x.$1 == _tab).map((x) => x.$3).firstOrNull ?? '';
    return Container(
      width: 88 + _panelW + 34,
      decoration: BoxDecoration(color: t.surface, border: Border(right: BorderSide(color: t.border))),
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(
          width: 88,
          decoration: BoxDecoration(color: t.surface2, border: Border(right: BorderSide(color: t.border))),
          child: ListView(padding: const EdgeInsets.all(8), children: [for (final (tab, icon, label) in tabs) railItem(tab, icon, label)]),
        ),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                TextField(
                  decoration: InputDecoration(isDense: true, hintText: l10n.treeSearch, prefixIcon: Icon(FA.magnifyingGlass, size: 13, color: t.textFaint)),
                  onChanged: (v) => _set(() => _query = v.trim().toLowerCase().replaceAll('_', ' ')),
                ),
                if (_query.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(l10n.treeMatches('$matches'),
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: matches > 0 ? t.accentText : t.textFaint)),
                ],
              ]),
            ),
            Divider(height: 1, color: t.border),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: t.text)),
                  const SizedBox(height: 14),
                  Wrap(spacing: 14, runSpacing: 14, crossAxisAlignment: WrapCrossAlignment.end, children: _fields(context, tree, _tab)),
                ]),
              ),
            ),
          ]),
        ),
      ]),
    );
  }

  Widget _canvas(BuildContext context, TreeNode tree) {
    final t = context.tokens;
    final l10n = context.l10n;
    final other = _comparing ? _otherTree : null;
    final rows = _rows(tree);
    final (groupOf, groupColors) = _groups(rows);
    final tangle = other == null ? null : _tangle(tree, _facing(other));
    final circle = tangle == null && _circular ? _circle(tree, groupOf, groupColors) : null;
    final layout = tangle == null && circle == null ? _layout(tree, _width, groupOf, groupColors) : null;
    final figure = tangle?.size ?? circle?.size ?? layout!.size;
    TreeNode? hitAt(Offset p) => circle?.hit(p) ?? layout?.hit(p);
    final rightTitle = _comparing && widget.compareWith.isNotEmpty ? widget.compareWith[_otherIndex.clamp(0, widget.compareWith.length - 1)].label : '';
    return LayoutBuilder(builder: (context, box) {
      final view = box.biggest;
      _viewport = view;
      if (_fitPending) {
        _fit(figure, view, page: _fitPage);
        _fitPending = false;
        _fitPage = false;
        // The zoom shown in the top bar was built before the fit.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _changes.value++;
        });
      }
      Offset toFigure(Offset p) => (p - _pan) / _scale;
      void paint(Canvas canvas, Size size) {
        final page = _pan & (figure * _scale);
        canvas.drawRect(
          page.shift(const Offset(0, 3)).inflate(2),
          Paint()
            ..color = const Color(0x2A0F172A)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8),
        );
        canvas.save();
        canvas.clipRect(page);
        canvas.translate(_pan.dx, _pan.dy);
        canvas.scale(_scale);
        if (tangle != null) {
          _drawTangle(_CanvasPen(canvas), tangle, rightTitle, export: false);
        } else if (circle != null) {
          _drawCircle(_CanvasPen(canvas), circle, groupOf, groupColors, export: false);
        } else {
          _painter(layout!, groupOf, groupColors).paint(canvas, figure);
        }
        canvas.restore();
      }

      final sel = _selected;
      final status = tangle != null
          ? (_tangleHover ?? l10n.treeCanvasHint)
          : (_hover != null ? _describe(_hover, l10n) : l10n.treeCanvasHint);
      final (pw, ph) = _pngSize(figure);
      return Stack(children: [
        Positioned.fill(
          child: Listener(
            onPointerSignal: (e) {
              if (e is PointerScrollEvent) GestureBinding.instance.pointerSignalResolver.register(e, (e) => _wheel(e as PointerScrollEvent));
            },
            child: MouseRegion(
              cursor: (tangle == null && _hover != null) ? SystemMouseCursors.click : SystemMouseCursors.grab,
              onHover: (e) {
                final p = toFigure(e.localPosition);
                if (tangle != null) {
                  final k = tangle.hit(p);
                  if (k != _tangleHover) _set(() => _tangleHover = k);
                } else {
                  final n = hitAt(p);
                  if (!identical(n, _hover)) _set(() => _hover = n);
                }
              },
              onExit: (_) => _set(() {
                _hover = null;
                _tangleHover = null;
              }),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapDown: (_) => _editorFocus.requestFocus(),
                onTapUp: (d) {
                  if (tangle == null) _select(hitAt(toFigure(d.localPosition)));
                },
                onSecondaryTapUp: (d) {
                  final n = tangle == null ? hitAt(toFigure(d.localPosition)) : null;
                  if (n != null) unawaited(_nodeMenu(d.globalPosition, n));
                },
                onPanUpdate: (d) => _set(() => _pan += d.delta),
                child: CustomPaint(size: view, painter: _FnPainter(paint)),
              ),
            ),
          ),
        ),
        if (tangle == null && sel != null) Positioned(left: 14, right: 14, bottom: 46, child: _selectionBar(context, tree, sel)),
        if (_comparing && other == null)
          Positioned(
            left: 14,
            right: 14,
            top: 14,
            child: TonePanel(tone: PanelTone.danger, child: Text(l10n.treeCompareError(_otherError ?? ''), style: const TextStyle(fontSize: 13))),
          ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: Container(
            height: 34,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(color: t.surface.withValues(alpha: 0.94), border: Border(top: BorderSide(color: t.border))),
            child: Row(children: [
              Expanded(
                child: Text(status, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: t.textMuted)),
              ),
              const SizedBox(width: 12),
              Text(
                l10n.treeFigureSize((figure.width / _pxPerCm).toStringAsFixed(1), (figure.height / _pxPerCm).toStringAsFixed(1), '$pw', '$ph', '${_dpi.round()}'),
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: t.textMuted),
              ),
            ]),
          ),
        ),
      ]);
    });
  }

  /// Options of the comparison: the other tree, untangling, marks and the
  /// distance between the two.
  List<Widget> _compareFields(
    BuildContext context,
    Widget Function(String, Widget, {String? info, bool wide}) group,
    Widget Function<T>(String, T, List<(T, String)>, ValueChanged<T>, {String? info, String? display, bool fonts}) select,
    Widget Function(String, String, bool, VoidCallback, {String? info}) check,
    Widget Function(String, double, double, double, ValueChanged<double>, {double step, int decimals, String? suffix, String? info}) number,
    Widget Function(String, Color, ValueChanged<Color>) color,
  ) {
    final t = context.tokens;
    final l10n = context.l10n;
    final other = _otherTree;
    // In the order drawn, so "left" and "right" in the result match.
    final cmp = other == null ? null : (_swapSides ? compareTrees(other, _tree!) : compareTrees(_tree!, other));
    return [
      group(l10n.treeCompare, Text(l10n.treeCompareIntro, style: TextStyle(fontSize: 12.5, height: 1.45, color: t.textMuted)), wide: true),
      group(
        l10n.treeCompareWith,
        wide: true,
        DropdownButtonFormField<int>(
          key: ValueKey(_otherIndex),
          initialValue: _otherIndex.clamp(0, widget.compareWith.length - 1),
          isExpanded: true,
          icon: dropdownChevron,
          decoration: const InputDecoration(isDense: true),
          items: [
            for (final (i, o) in widget.compareWith.indexed)
              DropdownMenuItem(value: i, child: Text(o.label, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13))),
          ],
          onChanged: (v) => _set(() {
            _otherIndex = v ?? 0;
            _loadOther();
            _fitPending = true;
          }),
        ),
      ),
      check(l10n.treeSwapSides, l10n.treeSwapSidesText, _swapSides, () => _swapSides = !_swapSides, info: l10n.treeSwapSidesInfo),
      check(l10n.treeUntangle, l10n.treeUntangleText, _untangle, () => _untangle = !_untangle, info: l10n.treeUntangleInfo),
      check(l10n.treeConflicts, l10n.treeConflictsText, _markConflicts, () => _markConflicts = !_markConflicts, info: l10n.treeConflictsInfo),
      color(l10n.treeConflictColor, _conflictColor, (c) => _conflictColor = c),
      check(l10n.treeConnectors, l10n.treeConnectorsGroup, _groupConnectors, () => _groupConnectors = !_groupConnectors, info: l10n.treeConnectorsInfo),
      number(l10n.treeCompareGap, _gapPct, 4, 40, (v) => _gapPct = v, suffix: '%'),
      if (cmp != null)
        group(
          l10n.treeCompareResult,
          info: l10n.treeCompareRfInfo,
          wide: true,
          cmp.common.length < 4
              ? Text(l10n.treeCompareTooFew, style: TextStyle(fontSize: 12.5, color: SplaceTokens.warn))
              : Container(
                  width: _panelW,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(color: t.accentSoft, borderRadius: BorderRadius.circular(8), border: Border.all(color: t.accentSoftBorder)),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(l10n.treeCompareRf('${cmp.rf}', cmp.normalizedRf.toStringAsFixed(2)),
                        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: cmp.rf == 0 ? SplaceTokens.success : t.accentText)),
                    const SizedBox(height: 4),
                    for (final line in [
                      l10n.treeCompareShared('${cmp.shared}', '${cmp.splitsA.length - cmp.shared}', '${cmp.splitsB.length - cmp.shared}'),
                      l10n.treeCompareCommon('${cmp.common.length}'),
                      if (cmp.onlyA.isNotEmpty || cmp.onlyB.isNotEmpty) l10n.treeCompareOnly('${cmp.onlyA.length}', '${cmp.onlyB.length}'),
                    ])
                      Text(line, style: TextStyle(fontSize: 12.5, height: 1.5, color: t.text)),
                  ]),
                ),
        ),
    ];
  }

  /// Options of editor tab [tab]. Every field (number, colour, text,
  /// choice, on/off) has the same size, so the options line up in two
  /// columns; groups of buttons take the whole width.
  List<Widget> _fields(BuildContext context, TreeNode tree, _Tab tab) {
    final t = context.tokens;
    final l10n = context.l10n;
    final box = BoxDecoration(color: t.surface, borderRadius: BorderRadius.circular(8), border: Border.all(color: t.border));
    Widget group(String label, Widget child, {String? info, bool wide = false}) {
      final w = Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        // Boxes that continue the group before them have no heading.
        if (label.trim().isNotEmpty) ...[
          Row(children: [
            Flexible(child: Kicker(label, size: 10, singleLine: true)),
            if (info != null) ...[const SizedBox(width: 5), InfoDot(info)],
          ]),
          const SizedBox(height: 6),
        ],
        child,
      ]);
      return SizedBox(width: wide ? _panelW : _fieldW, child: w);
    }

    Widget select<T>(String label, T value, List<(T, String)> options, ValueChanged<T> onChanged, {String? info, String? display, bool fonts = false}) {
      final current = display ?? options.where((o) => o.$1 == value).map((o) => o.$2).firstOrNull ?? '';
      return group(
        label,
        info: info,
        PopupMenuButton<T>(
          tooltip: label,
          position: PopupMenuPosition.under,
          constraints: const BoxConstraints(minWidth: _fieldW),
          onSelected: (v) => _set(() => onChanged(v)),
          itemBuilder: (context) => [
            for (final (v, text) in options)
              PopupMenuItem<T>(
                value: v,
                height: 36,
                child: Row(children: [
                  Expanded(
                    child: Text(text,
                        style: TextStyle(fontSize: 13, fontFamily: fonts ? text : null, color: v == value ? t.accentText : t.text, fontWeight: v == value ? FontWeight.w600 : null)),
                  ),
                  if (v == value) Icon(FA.check, size: 11, color: t.accent),
                ]),
              ),
          ],
          child: Container(
            width: _fieldW,
            height: _fieldH,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: box,
            child: Row(children: [
              Expanded(
                child: Text(current,
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: t.text, fontFamily: fonts ? current : null)),
              ),
              Icon(FA.chevronDown, size: 10, color: t.textMuted),
            ]),
          ),
        ),
      );
    }

    Widget check(String label, String text, bool on, VoidCallback onTap, {String? info}) => group(
          label,
          info: info,
          InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () => _set(onTap),
            child: Container(
              width: _fieldW,
              height: _fieldH,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              decoration: BoxDecoration(
                color: on ? t.accentSoft : t.surface,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: on ? t.accentSoftBorder : t.border),
              ),
              child: Row(children: [
                Container(
                  width: 16,
                  height: 16,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: on ? t.accent : Colors.transparent,
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(color: on ? t.accent : t.textFaint, width: 1.5),
                  ),
                  child: on ? const Icon(FA.check, size: 9, color: Colors.white) : null,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(text,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: on ? t.accentText : t.text)),
                ),
              ]),
            ),
          ),
        );
    Widget number(String label, double value, double min, double max, ValueChanged<double> onChanged,
            {double step = 1, int decimals = 0, String? suffix, String? info}) =>
        group(
          label,
          info: info,
          NumberField(
            value: value,
            min: min,
            max: max,
            step: step,
            decimals: decimals,
            suffix: suffix,
            width: _fieldW,
            height: _fieldH,
            onChanged: (v) => _set(() => onChanged(v)),
          ),
        );
    Widget color(String label, Color value, ValueChanged<Color> onChanged) => group(
          label,
          _ColorButton(color: value, onPick: () async {
            final c = await _pickColor(context, value);
            if (c != null) _set(() => onChanged(c));
          }),
        );
    Widget text(String label, String value, ValueChanged<String> onChanged, {String? hint}) => group(
          label,
          SizedBox(
            width: _fieldW,
            height: _fieldH,
            child: TextFormField(
              initialValue: value,
              style: TextStyle(fontSize: 13, color: t.text),
              decoration: InputDecoration(
                isDense: true,
                hintText: hint,
                hintStyle: TextStyle(fontSize: 12.5, color: t.textFaint),
                contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
              ),
              onChanged: (v) => _set(() => onChanged(v)),
            ),
          ),
        );
    Widget buttons(String label, List<Widget> children, {String? info}) =>
        group(label, info: info, wide: true, Wrap(spacing: 6, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: children));

    final long = _longBranches();
    final ranks = _ranks(tree);
    final canRotate = _selected != null && !_selected!.isTip;
    // Ranks by index (-1 = none): a menu item cannot carry null.
    final rankOptions = [(-1, l10n.treeColorNone), for (final r in ranks) (r.index, _rankLabel(l10n, r))];
    final preset = _presets.entries.where((e) => _TreeViewerState._sameFormat(_format, e.value)).map((e) => e.key).firstOrNull;
    final widthPreset = _widthPresets.where((w) => (w - _widthCm).abs() < 0.01).firstOrNull;
    return switch (tab) {
      _Tab.tree => [
          select<TreeRooting>(
            l10n.treeRootLabel,
            _rooting == TreeRooting.manual ? TreeRooting.asIs : _rooting,
            [
              (TreeRooting.asIs, l10n.treeRootAsIs),
              if (widget.outgroup.isNotEmpty) (TreeRooting.outgroup, l10n.treeRootOutgroup),
              (TreeRooting.midpoint, l10n.treeRootMidpoint),
            ],
            _setRooting,
            display: _rooting == TreeRooting.manual ? l10n.treeRootManual : null,
          ),
          select<bool>(l10n.treeLayoutLabel, _circular, [(false, l10n.treeLayoutRect), (true, l10n.treeLayoutCircle)], (v) {
            _circular = v;
            _fitPending = true;
          }, info: l10n.treeLayoutInfo),
          select<TreeShape>(l10n.treeShapeLabel, _shape, [(TreeShape.phylogram, l10n.treePhylogram), (TreeShape.cladogram, l10n.treeCladogram)], (v) => _shape = v),
          if (_circular) ...[
            number(l10n.treeArc, _arcDeg, 30, 360, (v) => _arcDeg = v, step: 10, suffix: '°', info: l10n.treeArcInfo),
            number(l10n.treeRotation, _rotateDeg, -180, 180, (v) => _rotateDeg = v, step: 15, suffix: '°'),
          ],
          select<BranchStyle>(
            l10n.treeBranchStyle,
            _branchStyle,
            [(BranchStyle.square, l10n.treeBranchSquare), (BranchStyle.rounded, l10n.treeBranchRounded), (BranchStyle.slanted, l10n.treeBranchSlanted)],
            (v) => _branchStyle = v,
          ),
          if (!_circular) ...[
            number(l10n.treeBranchWidth, _treeWidthCm, 0, 80, (v) => _treeWidthCm = v, step: 0.5, decimals: 1, suffix: 'cm', info: l10n.treeBranchWidthInfo),
            number(l10n.treeXScale, _xScale, 0.2, 10, (v) => _xScale = v, step: 0.1, decimals: 1, suffix: '×', info: l10n.treeXScaleInfo),
            number(l10n.treeYScale, _yScale, 0.5, 4, (v) => _yScale = v, step: 0.1, decimals: 1, suffix: '×', info: l10n.treeYScaleInfo),
          ],
          buttons(l10n.treeOrderLabel, info: l10n.treeRotateInfo, [
            ChipButton(label: l10n.treeLadderUp, onPressed: () => _ladderize(true)),
            ChipButton(label: l10n.treeLadderDown, onPressed: () => _ladderize(false)),
            ChipButton(label: l10n.treeFlip, onPressed: _flip),
            ChipButton(label: l10n.treeRotateClade, onPressed: canRotate ? _rotateSelected : null),
          ]),
        ],
      _Tab.branches => [
          number(l10n.treeLineWidth, _lineW, 0.25, 6, (v) => _lineW = v, step: 0.25, decimals: 2, suffix: 'pt'),
          color(l10n.treeBranchColor, _branchColor, (c) => _branchColor = c),
          check(l10n.treeBranchLengths, l10n.treeShowLengths, _lengths, () => _lengths = !_lengths),
          select<TreeSupport>(
            l10n.treeShowSupport,
            _support,
            [(TreeSupport.numbers, l10n.treeSupportValues), (TreeSupport.dots, l10n.treeSupportDots), (TreeSupport.none, l10n.treeSupportHidden)],
            (v) => _support = v,
          ),
          number(l10n.treeSupportMin, _supportMin, 0, 100, (v) => _supportMin = v, step: 5, info: l10n.treeSupportMinInfo),
          select<bool>(l10n.treeSupportPosition, _supportBelow, [(false, l10n.treeAboveBranch), (true, l10n.treeBelowBranch)], (v) => _supportBelow = v),
          if (_support == TreeSupport.numbers) ...[
            check(l10n.treeSupportArrowLabel, l10n.treeSupportArrow, _supportArrow, () => _supportArrow = !_supportArrow, info: l10n.treeSupportArrowInfo),
            select<bool>(l10n.treeArrowShape, _supportCurved, [(false, l10n.treeArrowStraight), (true, l10n.treeArrowCurved)], (v) => _supportCurved = v,
                info: l10n.treeArrowShapeInfo),
          ],
          number(l10n.treeSupportFont, _supportFont, 4, 24, (v) => _supportFont = v, step: 0.5, decimals: 1, suffix: 'pt'),
          number(l10n.treePointSize, _dot, 0.5, 12, (v) => _dot = v, step: 0.5, decimals: 1, suffix: 'pt'),
          select<MarkShape>(
            l10n.treeMarkShape,
            _markShape,
            [
              (MarkShape.circle, l10n.treeShapeCircle),
              (MarkShape.square, l10n.treeShapeSquare),
              (MarkShape.diamond, l10n.treeShapeDiamond),
              (MarkShape.triangle, l10n.treeShapeTriangle),
            ],
            (v) => _markShape = v,
          ),
          check(l10n.treePoints, l10n.treeProportional, _proportional, () => _proportional = !_proportional),
          check(l10n.treeTipDotsLabel, l10n.treeTipDots, _tipDots, () => _tipDots = !_tipDots),
          group(l10n.treeSupportClasses, _supportClassesEditor(context), info: l10n.treeSupportClassesInfo, wide: true),
          buttons(l10n.treeLongBranches, info: l10n.treeLongBranchesInfo, [
            ChipButton(
              label: l10n.treeShortenLong('${long.where((n) => !_truncated.contains(n)).length}'),
              onPressed: long.every(_truncated.contains) ? null : () => _edit(() => _truncated.addAll(long)),
            ),
            ChipButton(label: l10n.treeRestoreLengths, onPressed: _truncated.isEmpty ? null : () => _edit(_truncated.clear)),
          ]),
        ],
      _Tab.labels => [
          check(l10n.treeDisplay, l10n.treeShowLabels, _showLabels, () => _showLabels = !_showLabels),
          select<String>(
            l10n.treeLabelFormat,
            preset ?? '',
            [for (final k in _presets.keys) (k, _presetLabel(l10n, k))],
            (k) => _format = _presets[k]!,
            display: preset == null ? l10n.treeLabelCustom : null,
          ),
          select<String>(l10n.treeFontFamily, _family, [for (final f in _fonts) (f, f)], (v) => _family = v, fonts: true),
          number(l10n.treeFont, _font, 4, 32, (v) => _font = v, step: 0.5, decimals: 1, suffix: 'pt'),
          color(l10n.treeLabelColor, _labelColor, (c) => _labelColor = c),
          select<bool>(l10n.treeLabelPosition, _align, [(false, l10n.treeAtTips), (true, l10n.treeAlignLabels)], (v) => _align = v),
          number(l10n.treeLabelGap, _labelGap, 0, 40, (v) => _labelGap = v, step: 0.5, decimals: 1, suffix: 'pt', info: l10n.treeLabelGapInfo),
          if (widget.outgroup.isNotEmpty) check(l10n.treeOutgroupLegend, l10n.treeMarkOutgroup, _markOutgroup, () => _markOutgroup = !_markOutgroup),
          group(l10n.treeLabelParts, _partsEditor(context), info: l10n.treeLabelPartsInfo, wide: true),
          // SALVE (Brazilian fauna): category, endemism and biomes as
          // coloured columns beside the labels; as text, they are label
          // parts above.
          if (_hasSalve)
            buttons(l10n.treeHeatmap, info: l10n.treeHeatmapInfo, [
              for (final f in HeatField.values)
                ChipButton(
                  label: switch (f) {
                    HeatField.status => l10n.treeHeatStatus,
                    HeatField.trend => l10n.colTrend,
                    HeatField.officialList => l10n.colOfficialList,
                    HeatField.threats => l10n.colThreats,
                    HeatField.endemic => l10n.colEndemic,
                    HeatField.biomes => l10n.colBiomes,
                  },
                  icon: _heat.contains(f) ? FA.check : null,
                  keepIcon: _heat.contains(f),
                  style: _heat.contains(f) ? ChipButtonStyle.accent : ChipButtonStyle.neutral,
                  onPressed: _circular ? null : () => _set(() => _heat.contains(f) ? _heat.remove(f) : _heat.add(f)),
                ),
            ]),
          if (widget.delimitations.isNotEmpty) group(l10n.treeDelimitation, _delimButtons(context, heading: false), info: l10n.treeDelimitationInfo, wide: true),
          if ((_hasSalve && _heat.isNotEmpty) || _delims.isNotEmpty) ...[
            number(l10n.treeHeatCell, _heatCellPt, 0, 40, (v) => _heatCellPt = v, step: 0.5, decimals: 1, suffix: 'pt', info: l10n.treeHeatCellInfo),
            number(l10n.treeHeatGap, _heatGapPt, 0, 20, (v) => _heatGapPt = v, step: 0.5, decimals: 1, suffix: 'pt'),
            number(l10n.treeBranchWidth, _treeWidthCm, 0, 80, (v) => _treeWidthCm = v, step: 0.5, decimals: 1, suffix: 'cm', info: l10n.treeBranchWidthInfo),
          ],
          buttons(l10n.treeRenamed, info: l10n.treeRenamedInfo, [
            ChipButton(label: l10n.treeRenameTip, onPressed: _selected != null && _selected!.isTip ? () => _renameTip(_selected!) : null),
            ChipButton(label: l10n.treeRestoreNames('${_renamed.length}'), onPressed: _renamed.isEmpty ? null : () => _edit(_renamed.clear)),
          ]),
        ],
      _Tab.colours => [
          if (ranks.isEmpty)
            group(l10n.treeColorRows, Text(l10n.treeNoTaxonomy, style: TextStyle(fontSize: 12.5, color: t.textMuted)), wide: true)
          else ...[
            select<int>(l10n.treeColorRows, _colorBy?.index ?? -1, rankOptions, (v) => _colorBy = v < 0 ? null : TaxRank.values[v], info: l10n.treeColorRowsInfo),
            if (_colorBy != null) ...[
              check(l10n.treeColorApply, l10n.treeColorApplyRows, _groupRows, () => _groupRows = !_groupRows),
              // One heading for the three boxes (blank above the others).
              check(' ', l10n.treeColorApplyBranches, _groupBranches, () => _groupBranches = !_groupBranches),
              check(' ', l10n.treeColorApplyLabels, _groupLabels, () => _groupLabels = !_groupLabels),
            ],
            select<int>(l10n.treeBarsByRank, _barRank?.index ?? -1, rankOptions, (v) => _barRank = v < 0 ? null : TaxRank.values[v], info: l10n.treeBarsByRankInfo),
          ],
          color(l10n.treeBackground, _background, (c) => _background = c),
          number(l10n.treeHighlightOpacity, _highlightOpacity, 5, 60, (v) => _highlightOpacity = v, step: 5, suffix: '%'),
          number(l10n.treeBarWidth, _barWidthPt, 0, 20, (v) => _barWidthPt = v, step: 0.5, decimals: 1, suffix: 'pt', info: l10n.treeBarWidthInfo),
          number(l10n.treeBarFont, _barFontPt, 0, 36, (v) => _barFontPt = v, step: 0.5, decimals: 1, suffix: 'pt', info: l10n.treeBarFontInfo),
          buttons(l10n.treeCladeColors, info: l10n.treeCladeColorsInfo, [
            ChipButton(label: l10n.treeColorClade, onPressed: _selected == null ? null : () => _colorClade(_selected!)),
            ChipButton(label: l10n.treeHighlightClade, onPressed: _selected == null ? null : () => _highlightClade(_selected!)),
            ChipButton(label: l10n.treeCladeLabel, onPressed: _selected == null ? null : () => _labelClade(_selected!)),
            ChipButton(label: l10n.treeClearCladeColors('${_cladeColors.length}'), onPressed: _cladeColors.isEmpty ? null : () => _edit(_cladeColors.clear)),
            ChipButton(label: l10n.treeClearHighlights('${_highlights.length}'), onPressed: _highlights.isEmpty ? null : () => _edit(_highlights.clear)),
            ChipButton(label: l10n.treeClearCladeLabels('${_cladeLabels.length}'), onPressed: _cladeLabels.isEmpty ? null : () => _edit(_cladeLabels.clear)),
          ]),
        ],
      _Tab.legend => [
          check(l10n.treeFigureLegend, l10n.treeLegendInFigure, _figLegend, () => _figLegend = !_figLegend, info: l10n.treeFigureLegendInfo),
          if (_figLegend) ...[
            select<LegendPosition>(
              l10n.treeLegendPosition,
              _legendPos,
              [(LegendPosition.below, l10n.treeLegendBelow), (LegendPosition.right, l10n.treeLegendRight)],
              (v) => _legendPos = v,
            ),
            check(l10n.treeLegendStyle, l10n.treeLegendBox, _legendBox, () => _legendBox = !_legendBox),
            text(l10n.treeLegendTitle, _legendTitle, (v) => _legendTitle = v, hint: l10n.treeLegendTitleHint),
            number(l10n.treeLegendFont, _legendFont, 4, 24, (v) => _legendFont = v, step: 0.5, decimals: 1, suffix: 'pt'),
            // The support part follows what the tree shows (classes and
            // "show support from"); its limits are set here too.
            if (_support != TreeSupport.none) ...[
              check(l10n.treeLegendSupport, l10n.treeLegendSupportShow, _supportInLegend, () => _supportInLegend = !_supportInLegend),
              if (_supportInLegend) ...[
                text(l10n.treeLegendSupportTitle, _supportLegendTitle, (v) => _supportLegendTitle = v, hint: l10n.treeSupportLegend),
                number(l10n.treeSupportMin, _supportMin, 0, 100, (v) => _supportMin = v, step: 5, info: l10n.treeSupportMinInfo),
                group(l10n.treeSupportClasses, _supportClassesEditor(context), info: l10n.treeSupportClassesInfo, wide: true),
              ],
            ],
          ],
        ],
      _Tab.export => [
          number(l10n.treeFigureWidth, _widthCm, 4, 60, (v) => _widthCm = v, step: 0.5, decimals: 1, suffix: 'cm', info: l10n.treeFigureWidthInfo),
          if (!_circular)
            number(l10n.treeBranchWidth, _treeWidthCm, 0, 80, (v) => _treeWidthCm = v, step: 0.5, decimals: 1, suffix: 'cm', info: l10n.treeBranchWidthInfo),
          select<double>(
            l10n.treeWidthPreset,
            widthPreset ?? -1,
            [(8.5, l10n.treeWidthOneCol), (12.0, l10n.treeWidthOneHalf), (17.5, l10n.treeWidthTwoCol)],
            (v) => _widthCm = v,
            display: widthPreset == null ? l10n.treeWidthCustom : null,
          ),
          number(l10n.treeMargin, _margin, 0, 72, (v) => _margin = v, step: 2, suffix: 'pt'),
          text(l10n.treeFigureTitle, _title, (v) => _title = v, hint: l10n.treeFigureTitleHint),
          number(l10n.treeTitleFont, _titleFont, 6, 36, (v) => _titleFont = v, step: 0.5, decimals: 1, suffix: 'pt'),
          check(l10n.treeScaleBar, l10n.treeShowScaleBar, _scaleBar, () => _scaleBar = !_scaleBar),
          if (_scaleBar)
            number(l10n.treeScaleBarLength, _barLength, 0, 100, (v) => _barLength = v, step: 0.01, decimals: 3, info: l10n.treeScaleBarLengthInfo),
          number(l10n.treeDpi, _dpi, 72, 1200, (v) => _dpi = v, step: 50, suffix: 'dpi', info: l10n.treeDpiInfo),
          check(l10n.treePngBackground, l10n.treeTransparent, _transparent, () => _transparent = !_transparent),
          buttons(l10n.treeExport, info: l10n.treeExportInfo, [
            ChipButton(label: 'Newick', onPressed: () => _save('nwk', toNewick(tree))),
            ChipButton(label: 'SVG', onPressed: () => _save('svg', _svg(tree))),
            ChipButton(label: 'PNG (${_dpi.round()} dpi)', style: ChipButtonStyle.accent, onPressed: _savePng),
          ]),
        ],
      _Tab.compare => _compareFields(context, group, select, check, number, color),
    };

  }

  String _presetLabel(AppLocalizations l10n, String key) => switch (key) {
        'original' => l10n.tipFieldOriginal,
        'species' => l10n.rankSpecies,
        'speciesVoucher' => '${l10n.rankSpecies} (${l10n.tipFieldVoucher})',
        'speciesAccession' => '${l10n.rankSpecies} (${l10n.tipFieldAccession})',
        'speciesLocality' => '${l10n.rankSpecies} (${l10n.tipFieldLocality})',
        _ => '${l10n.rankFamily} · ${l10n.rankSpecies}',
      };

  /// The parts of the label in order, each with italic / bold / brackets,
  /// and a menu to add more.
  /// Support classes: a preset (automatic for the kind of support, two to
  /// five classes, or cut at this tree's own tertiles) and one row per
  /// class with where it starts and its colour; classes can be added and
  /// removed.
  Widget _supportClassesEditor(BuildContext context) {
    final t = context.tokens;
    final l10n = context.l10n;
    final cls = _classes;
    final sorted = _sortedClasses;
    // Range of each threshold as the legend shows it.
    final ranges = {
      for (final (i, label) in supportClassRanges([for (final c in sorted) c.from.round()], _supportMin.round())) sorted[i].from.round(): label,
    };
    String presetName(SupportPreset p) => switch (p) {
          SupportPreset.auto => l10n.treeClassesAuto(widget.bootstrapScale ? 'bootstrap' : 'UFBoot / SH-aLRT'),
          SupportPreset.two => l10n.treeClassesN('2'),
          SupportPreset.three => l10n.treeClassesN('3'),
          SupportPreset.four => l10n.treeClassesN('4'),
          SupportPreset.five => l10n.treeClassesN('5'),
          SupportPreset.quantiles => l10n.treeClassesTertiles,
        };
    void edit(List<SupportClass> v) => _set(() => _setClasses(v));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Wrap(spacing: 6, runSpacing: 6, children: [
        for (final p in SupportPreset.values)
          ChipButton(
            label: presetName(p),
            style: _classesCustom == null && _supportPreset == p ? ChipButtonStyle.accent : ChipButtonStyle.neutral,
            onPressed: () => _set(() {
              _supportPreset = p;
              _classesCustom = null;
            }),
          ),
      ]),
      const SizedBox(height: 8),
      for (final (i, c) in cls.indexed)
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Row(children: [
            _ColorButton(color: c.color, onPick: () async {
              final picked = await _pickColor(context, c.color);
              if (picked != null) edit([...cls]..[i] = (from: c.from, color: picked));
            }),
            const SizedBox(width: 8),
            Text('≥', style: TextStyle(fontSize: 13, color: t.textMuted)),
            const SizedBox(width: 6),
            NumberField(
              value: c.from,
              min: 0,
              max: 100,
              step: 1,
              width: 92,
              height: _fieldH,
              onChanged: (v) => edit([...cls]..[i] = (from: v, color: c.color)),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(ranges[c.from.round()] ?? l10n.treeClassHidden,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12.5, color: ranges[c.from.round()] == null ? t.textFaint : t.text)),
            ),
            IconBtn(
              icon: FA.xmark,
              tooltip: l10n.treeClassRemove,
              size: 26,
              onPressed: cls.length <= 1 ? null : () => edit([...cls]..removeAt(i)),
            ),
          ]),
        ),
      Align(
        alignment: Alignment.centerLeft,
        child: ChipButton(
          label: l10n.treeClassAdd,
          icon: FA.plus,
          onPressed: () {
            // Halfway into the widest class, with the colour between its
            // neighbours.
            var best = 0, width = -1.0;
            for (var i = 0; i < sorted.length; i++) {
              final hi = i == 0 ? 100.0 : sorted[i - 1].from;
              if (hi - sorted[i].from > width) {
                width = hi - sorted[i].from;
                best = i;
              }
            }
            final hi = best == 0 ? 100.0 : sorted[best - 1].from;
            final from = ((hi + sorted[best].from) / 2).roundToDouble();
            final color = Color.lerp(best == 0 ? sorted[0].color : sorted[best - 1].color, sorted[best].color, 0.5)!;
            edit([...sorted, (from: from, color: color)]);
          },
        ),
      ),
    ]);
  }

  Widget _partsEditor(BuildContext context) {
    final t = context.tokens;
    final l10n = context.l10n;
    Widget style(String label, bool on, String tip, TextStyle textStyle, VoidCallback onTap) => SplaceTooltip(
          message: tip,
          child: InkWell(
            borderRadius: BorderRadius.circular(5),
            onTap: onTap,
            child: Container(
              width: 26,
              height: 22,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: on ? t.accent : Colors.transparent,
                borderRadius: BorderRadius.circular(5),
                border: Border.all(color: on ? t.accent : t.border),
              ),
              child: Text(label, style: textStyle.copyWith(fontSize: 12, color: on ? Colors.white : t.textMuted)),
            ),
          ),
        );
    void update(int i, LabelPart p) => _set(() => _format = [..._format]..[i] = p);
    void moveLeft(int i) => _set(() {
          final f = [..._format];
          final p = f.removeAt(i);
          f.insert(i - 1, p);
          _format = f;
        });
    final used = {for (final p in _format) p.field};
    return Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
      for (final (i, p) in _format.indexed)
        Container(
          padding: const EdgeInsets.fromLTRB(8, 3, 2, 3),
          decoration: BoxDecoration(color: t.surface, borderRadius: BorderRadius.circular(8), border: Border.all(color: t.border)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (i > 0)
              SplaceTooltip(
                message: l10n.treeMovePart,
                child: InkWell(
                  onTap: () => moveLeft(i),
                  child: Padding(padding: const EdgeInsets.only(right: 6), child: Text('‹', style: TextStyle(fontSize: 15, color: t.textMuted))),
                ),
              ),
            Text(_fieldLabel(l10n, p.field), style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: t.text)),
            const SizedBox(width: 8),
            style('I', p.italic, l10n.treeItalic, const TextStyle(fontStyle: FontStyle.italic, fontWeight: FontWeight.w600), () => update(i, p.copyWith(italic: !p.italic))),
            const SizedBox(width: 3),
            style('B', p.bold, l10n.treeBold, const TextStyle(fontWeight: FontWeight.w800), () => update(i, p.copyWith(bold: !p.bold))),
            const SizedBox(width: 3),
            style('( )', p.parens, l10n.treeParens, const TextStyle(fontWeight: FontWeight.w600), () => update(i, p.copyWith(parens: !p.parens))),
            IconButton(
              tooltip: l10n.treeRemovePart,
              visualDensity: VisualDensity.compact,
              iconSize: 11,
              onPressed: _format.length == 1 ? null : () => _set(() => _format = [..._format]..removeAt(i)),
              icon: const Icon(FA.xmark),
            ),
          ]),
        ),
      if (used.length < TipField.values.length)
        PopupMenuButton<TipField>(
          tooltip: l10n.treeAddPart,
          onSelected: (f) => _set(() => _format = [..._format, LabelPart(f, italic: f == TipField.species || f == TipField.genus)]),
          itemBuilder: (context) => [
            for (final f in TipField.values)
              if (!used.contains(f)) PopupMenuItem(value: f, child: Text(_fieldLabel(l10n, f))),
          ],
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(8), border: Border.all(color: t.accentSoftBorder), color: t.accentSoft),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(FA.plus, size: 10, color: t.accentText),
              const SizedBox(width: 6),
              Text(l10n.treeAddPart, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: t.accentText)),
            ]),
          ),
        ),
    ]);
  }

  Widget _selectionBar(BuildContext context, TreeNode tree, TreeNode sel, {bool scroll = false}) {
    final t = context.tokens;
    final l10n = context.l10n;
    final truncated = _truncated.contains(sel);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(color: t.accentSoft, borderRadius: BorderRadius.circular(10), border: Border.all(color: t.accentSoftBorder), boxShadow: shadowMd),
      child: _TreeViewerState._bar(scroll, [
        Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(FA.circleCheck, size: 13, color: t.accent),
          const SizedBox(width: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Text(
              sel.isTip ? _plain(sel.name) : '${l10n.treeClade(sel.tipCount.toString())}${sel.label == null ? '' : ' · ${l10n.treeSupportValue(sel.label!)}'}',
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: t.accentText),
            ),
          ),
          const SizedBox(width: 8),
        ]),
        ChipButton(label: l10n.treeRootHere, style: ChipButtonStyle.accent, onPressed: identical(sel, tree) ? null : _rootOnSelected),
        if (sel.parent != null) ChipButton(label: l10n.treeSelectParent, onPressed: () => _set(() => _selected = sel.parent)),
        if (!sel.isTip) ChipButton(label: l10n.treeRotateClade, onPressed: _rotateSelected),
        if (!sel.isTip) ChipButton(label: _collapsed.contains(sel) ? l10n.treeExpand : l10n.treeCollapse, onPressed: () => _toggleCollapse(sel)),
        ChipButton(label: l10n.treeColorClade, onPressed: () => _colorClade(sel)),
        if (_cladeColors.containsKey(sel)) ChipButton(label: l10n.treeRemoveColor, onPressed: () => _edit(() => _cladeColors.remove(sel))),
        ChipButton(label: l10n.treeHighlightClade, onPressed: () => _highlightClade(sel)),
        if (_highlights.containsKey(sel)) ChipButton(label: l10n.treeRemoveHighlight, onPressed: () => _edit(() => _highlights.remove(sel))),
        ChipButton(label: l10n.treeCladeLabel, onPressed: () => _labelClade(sel)),
        if (sel.isTip) ChipButton(label: l10n.treeRenameTip, onPressed: () => _renameTip(sel)),
        if (widget.onIdentify != null) ChipButton(label: l10n.treeIdentify, icon: FA.magnifyingGlass, onPressed: () => _identify(sel)),
        if (sel.parent != null && (sel.length ?? 0) > 0)
          ChipButton(label: truncated ? l10n.treeRestoreBranch : l10n.treeShortenBranch, onPressed: () => _toggleTruncate(sel)),
        if (sel.parent != null && tree.tipCount - sel.tipCount >= 2)
          ChipButton(label: l10n.treeRemoveFromFigure, style: ChipButtonStyle.danger, onPressed: () => _prune(sel)),
        ChipButton(label: l10n.treeClearSelection, onPressed: () => _set(() => _selected = null)),
      ]),
    );
  }

  Widget _statsRow(BuildContext context, TreeNode tree, Size figure) {
    final t = context.tokens;
    final l10n = context.l10n;
    final total = tree.nodes.fold<double>(0, (a, n) => a + (n.length ?? 0));
    final (pw, ph) = _pngSize(figure);
    return Wrap(spacing: 14, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
      Text(l10n.treeStats('${tree.tipCount}', total.toStringAsFixed(3)), style: TextStyle(fontSize: 12, color: t.textMuted)),
      Text(
        l10n.treeFigureSize((figure.width / _pxPerCm).toStringAsFixed(1), (figure.height / _pxPerCm).toStringAsFixed(1), '$pw', '$ph', '${_dpi.round()}'),
        style: TextStyle(fontSize: 12, color: t.textMuted),
      ),
      if (_rooting == TreeRooting.manual) TagChip(l10n.treeRootManual, color: t.accent),
      SplaceTooltip(
        message: widget.bootstrapScale ? l10n.treeSupportInfoBootstrap : l10n.treeSupportInfoUfboot,
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Text(l10n.treeSupportLegend, style: TextStyle(fontSize: 12, color: t.textMuted)),
          const SizedBox(width: 4),
          Icon(FA.circleInfo, size: 12, color: t.textFaint),
        ]),
      ),
    ]);
  }

  /// Info bar text: the hovered tip or clade, or the hint.
  String _describe(TreeNode? n, AppLocalizations l10n) {
    if (n == null) return l10n.treeHint;
    var length = n.length == null ? '—' : n.length!.toStringAsFixed(5);
    if (_truncated.contains(n)) length = '$length (${l10n.treeShortenedLegend})';
    if (n.isTip) {
      final i = _info(n.name);
      final extra = [
        if (i.family.isNotEmpty) i.family,
        if (i.accession.isNotEmpty) i.accession,
        if (i.voucher.isNotEmpty) i.voucher,
        if (i.locality.isNotEmpty) i.locality,
        if (i.latLon.isNotEmpty) i.latLon,
      ].join(' · ');
      return '${l10n.treeHoverTip(_display(n.name), length)}${extra.isEmpty ? '' : '  ·  $extra'}';
    }
    return l10n.treeHoverClade('${n.tipCount}', n.label ?? '—', length);
  }
}
