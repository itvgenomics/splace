part of 'tree_viewer.dart';

/// Edits of the tree (root, rotate, collapse, colours, labels, prune)
/// and their undo/redo history.
extension _TreeEditing on _TreeViewerState {
  void _toggleDelim(String id) => _set(() => _delims.contains(id) ? _delims.remove(id) : _delims.add(id));

  /// Edits the classes (switching from the preset to the user's own). The
  /// rows keep their order while being typed in; the figure sorts them.
  void _setClasses(List<SupportClass> v) => _classesCustom = v;

  void _figureChanged() {
    if (widget.onFigureChanged == null) return;
    _figureTimer?.cancel();
    _figureTimer = Timer(const Duration(milliseconds: 600), _reportFigure);
  }

  void _reportFigure() {
    _figureTimer?.cancel();
    _figureTimer = null;
    final report = widget.onFigureChanged;
    if (report == null || _tree == null) return;
    final j = _figureJson();
    final text = jsonEncode(j);
    if (text == _lastFigure) return;
    _lastFigure = text;
    report(j);
  }


  /// Parses the Newick and roots it as chosen (edits start over).
  void _build() {
    try {
      var t = parseNewick(widget.newick);
      t = switch (_rooting) {
        TreeRooting.outgroup => rootOnOutgroup(t, widget.outgroup),
        TreeRooting.midpoint => midpointRoot(t),
        _ => t,
      };
      // The outgroup always at the bottom.
      ladderize(t, outgroup: widget.outgroup);
      _tree = t;
      _error = null;
    } catch (e) {
      _tree = null;
      _error = '$e';
    }
    _selected = null;
    _hover = null;
    _collapsed.clear();
    _truncated.clear();
    _cladeColors.clear();
    _highlights.clear();
    _cladeLabels.clear();
  }

  _Snap _snap() {
    final map = <TreeNode, TreeNode>{};
    TreeNode copy(TreeNode n) {
      final c = TreeNode(name: n.name, length: n.length, label: n.label);
      map[n] = c;
      for (final k in n.children) {
        c.add(copy(k));
      }
      return c;
    }

    final t = copy(_tree!);
    return _Snap(
      t,
      {for (final n in _collapsed) ?map[n]},
      {for (final n in _truncated) ?map[n]},
      {for (final e in _cladeColors.entries) if (map[e.key] != null) map[e.key]!: e.value},
      {for (final e in _highlights.entries) if (map[e.key] != null) map[e.key]!: e.value},
      {for (final e in _cladeLabels.entries) if (map[e.key] != null) map[e.key]!: e.value},
      Map.of(_renamed),
      _rooting,
    );
  }

  void _restore(_Snap s) {
    _tree = s.tree;
    _collapsed
      ..clear()
      ..addAll(s.collapsed);
    _truncated
      ..clear()
      ..addAll(s.truncated);
    _cladeColors
      ..clear()
      ..addAll(s.cladeColors);
    _highlights
      ..clear()
      ..addAll(s.highlights);
    _cladeLabels
      ..clear()
      ..addAll(s.cladeLabels);
    _renamed
      ..clear()
      ..addAll(s.renamed);
    _rooting = s.rooting;
    _selected = null;
    _hover = null;
  }

  /// Applies [change] to the tree, keeping the state before it for undo.
  void _edit(VoidCallback change) {
    if (_tree == null) return;
    _set(() {
      _undo.add(_snap());
      if (_undo.length > 60) _undo.removeAt(0);
      _redo.clear();
      change();
    });
  }

  void _undoEdit() {
    if (_undo.isEmpty) return;
    _set(() {
      _redo.add(_snap());
      _restore(_undo.removeLast());
    });
  }

  void _redoEdit() {
    if (_redo.isEmpty) return;
    _set(() {
      _undo.add(_snap());
      _restore(_redo.removeLast());
    });
  }

  void _setRooting(TreeRooting v) => _edit(() {
        _rooting = v;
        _build();
      });

  void _rootOnSelected() {
    final s = _selected;
    if (s == null) return;
    _edit(() {
      final t = rerootAbove(_tree!, s);
      ladderize(t, outgroup: widget.outgroup);
      _tree = t;
      _rooting = TreeRooting.manual;
      _selected = null;
      _collapsed.clear();
    });
  }

  /// Swaps the order of the selected clade's children.
  void _rotateSelected() {
    final s = _selected;
    if (s == null || s.isTip) return;
    _edit(() => _TreeViewerState._reverse(s));
  }

  /// Mirrors the whole tree top to bottom.
  void _flip() => _edit(() {
        for (final n in _tree!.nodes) {
          _TreeViewerState._reverse(n);
        }
      });

  void _ladderize(bool up) => _edit(() => ladderize(_tree!, up: up, outgroup: widget.outgroup));

  void _toggleCollapse(TreeNode n) => _edit(() => _collapsed.contains(n) ? _collapsed.remove(n) : _collapsed.add(n));

  void _toggleTruncate(TreeNode n) => _edit(() => _truncated.contains(n) ? _truncated.remove(n) : _truncated.add(n));

  Future<void> _colorClade(TreeNode n) async {
    final c = await _pickColor(context, _cladeColors[n] ?? SplacePalette.categoricalAt(_cladeColors.length));
    if (c != null) _edit(() => _cladeColors[n] = c);
  }

  Future<void> _highlightClade(TreeNode n) async {
    final c = await _pickColor(context, _highlights[n] ?? SplacePalette.categoricalAt(_highlights.length + 2));
    if (c != null) _edit(() => _highlights[n] = c);
  }

  /// Name and colour of the bar beside clade [n].
  Future<void> _labelClade(TreeNode n) async {
    final current = _cladeLabels[n];
    final guess = current?.text ?? _commonTaxon(n) ?? '';
    final r = await _textDialog(
      context,
      title: context.l10n.treeCladeLabel,
      initial: guess,
      italic: current?.italic ?? false,
      color: current?.color ?? const Color(0xFF111827),
    );
    if (r == null) return;
    _edit(() => r.text.trim().isEmpty ? _cladeLabels.remove(n) : _cladeLabels[n] = (text: r.text.trim(), color: r.color!, italic: r.italic));
  }

  /// Own text for tip [n] (empty restores the built label).
  Future<void> _renameTip(TreeNode n) async {
    final current = _renamed[n.name];
    final r = await _textDialog(
      context,
      title: context.l10n.treeRenameTip,
      initial: current?.text ?? _plain(n.name),
      italic: current?.italic ?? false,
      bold: current?.bold ?? false,
    );
    if (r == null) return;
    _edit(() => r.text.trim().isEmpty ? _renamed.remove(n.name) : _renamed[n.name] = (text: r.text.trim(), italic: r.italic, bold: r.bold));
  }

  /// Sends the tips of [n] to [TreeViewer.onIdentify]; the names it gives
  /// back rename the tips in the figure (one undoable edit).
  Future<void> _identify(TreeNode n) async {
    final f = widget.onIdentify;
    if (f == null) return;
    final renames = await f(context, [for (final tip in n.tips) tip.name]);
    if (renames == null || renames.isEmpty || !mounted) return;
    _edit(() {
      for (final e in renames.entries) {
        _renamed[e.key] = (text: e.value, italic: true, bold: false);
      }
    });
  }

  /// Removes tip or clade [n] from the figure (undoable).
  void _prune(TreeNode n) => _edit(() {
        for (final k in n.nodes) {
          _collapsed.remove(k);
          _truncated.remove(k);
          _cladeColors.remove(k);
          _highlights.remove(k);
          _cladeLabels.remove(k);
        }
        _tree = pruneNode(_tree!, n);
        _selected = null;
        _hover = null;
      });
}
