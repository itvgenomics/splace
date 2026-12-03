import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../l10n/app_localizations.dart';
import '../../core/newick.dart';
import '../../core/tree_compare.dart';
import '../common.dart';
import '../fa.dart';
import '../theme.dart';
import 'kit.dart';
import 'alignment_viewer.dart' show residueInk;
import 'salve_widgets.dart' show iucnColors;
import 'splace_tooltip.dart';

part 'tree_circular.dart';
part 'tree_figure_state.dart';
part 'tree_tangle.dart';
part 'tree_dialogs.dart';
part 'tree_layout.dart';
part 'tree_painter.dart';
part 'tree_viewer_edit.dart';
part 'tree_viewer_figure.dart';
part 'tree_viewer_panel.dart';
part 'tree_viewer_export.dart';

enum TreeRooting { asIs, outgroup, midpoint, manual }

enum TreeShape { phylogram, cladogram }

/// How branch support is drawn: numbers (with a coloured dot), only the
/// coloured dots (values in the info bar), or nothing.
enum TreeSupport { numbers, dots, none }

/// Parts a tip label can be built from.
enum TipField { label, species, genus, family, order, klass, phylum, accession, voucher, country, locality, conservation, commonName, endemic, biomes, trend, officialList }

/// Heatmap columns beside the tip labels, from the SALVE sheets.
enum HeatField { status, trend, officialList, threats, endemic, biomes }

/// Colours of the Brazilian biomes (SALVE's names).
const biomeColors = {
  'Amazônia': SplacePalette.blue900,
  'Caatinga': SplacePalette.orange,
  'Cerrado': SplacePalette.red500,
  'Mata Atlântica': SplacePalette.blue600,
  'Pampa': SplacePalette.yellow,
  'Pantanal': SplacePalette.sky500,
  'Marinho': SplaceBlue.c300,
};

/// Population trend (SALVE) on the app scale: declining red, stable
/// yellow, increasing blue; null when unknown.
Color? trendColor(String trend) {
  final v = trend.toLowerCase();
  if (v.startsWith('declin') || v.startsWith('decreas')) return SplacePalette.red700;
  if (v.startsWith('estáv') || v.startsWith('estav') || v.startsWith('stable')) return SplacePalette.yellow;
  if (v.startsWith('aument') || v.startsWith('cresc') || v.startsWith('increas')) return SplacePalette.blue600;
  if (v.startsWith('descon') || v.startsWith('unknown')) return const Color(0xFF9CA3AF);
  return null;
}

/// "Sim"/"Não" as a blue / grey cell.
_HeatCell _yesNo(String v) => switch (v.toLowerCase()) {
      'sim' || 'yes' || 's' => const _HeatCell(Color(0xFF3A47AB)),
      'não' || 'nao' || 'no' || 'n' => const _HeatCell(Color(0xFFD1D5DB)),
      _ => const _HeatCell(null),
    };

/// One cell of the heatmap: its colour (null: empty) and a short text.
class _HeatCell {
  const _HeatCell(this.fill, [this.text = '', this.ink = Colors.white, this.group]);
  final Color? fill;
  final String text;
  final Color ink;

  /// Joined columns: consecutive rows with the same group form one bar.
  final String? group;
}

/// The heatmap: column titles and the cells of each tip (by tip name).
class _Heat {
  const _Heat(this.titles, this.cells, this.cell, this.headerH, [this.gap = 2, this.joined = const {}]);
  final List<String> titles;

  /// Columns drawn as one bar per run of rows of the same group (species
  /// delimitation) instead of a square per row.
  final Set<int> joined;
  final Map<String, List<_HeatCell>> cells;

  /// Side of a cell and height of the turned titles above the columns.
  final double cell, headerH;
  /// Space between the columns.
  final double gap;
  double get width => titles.isEmpty ? 0 : titles.length * (cell + gap) + 6;
}

/// A species delimitation that can be drawn beside the tips: [label] on
/// its button, [title] above its column, the tips of each species.
class TreeDelimitation {
  const TreeDelimitation({required this.id, required this.label, required this.title, required this.species});
  final String id, label, title;
  final List<List<String>> species;
}

/// Colours of the delimitation bars: consecutive species alternate.
const delimitationColors = [SplaceBlue.c700, SplaceBlue.c300];

/// Ranks the rows can be coloured by.
enum TaxRank { species, genus, family, order, klass, phylum, kingdom }

/// One support class: values from [from] up to the next class.
typedef SupportClass = ({double from, Color color});

/// Legend ranges of support classes starting at [froms] (highest first; the
/// last may be 0, "below the previous one"), as (class index, label). Only
/// values at or above [min] ("show support from") get a mark on the tree,
/// so classes below it are left out and the lowest one starts there.
List<(int, String)> supportClassRanges(List<int> froms, int min) {
  String range(int lo, int hi) => lo >= hi ? '$lo' : '$lo–$hi';
  final out = <(int, String)>[];
  for (var i = 0; i < froms.length; i++) {
    final lo = math.max(froms[i], min);
    if (i == 0) {
      out.add((0, '≥ $lo'));
      continue;
    }
    final hi = froms[i - 1] - 1;
    if (lo > hi) continue;
    out.add((i, froms[i] == 0 && min == 0 ? '< ${froms[i - 1]}' : range(lo, hi)));
  }
  return out;
}

/// The three classic classes (strong, moderate, weak) of [supportClassRanges].
List<(int, String)> supportClassLabels(int strong, int moderate, int min) => supportClassRanges([strong, moderate, 0], min);

/// Colours of support classes, strongest first (the app's red-to-blue
/// scale, read from blue).
const supportPalette = [SplacePalette.blue900, SplaceBlue.c400, SplacePalette.sky500, SplacePalette.orange, SplacePalette.red500, SplacePalette.red900];

/// [k] colours spread over [supportPalette].
List<Color> supportColors(int k) => [
      for (var i = 0; i < k; i++) supportPalette[k == 1 ? 0 : (i * (supportPalette.length - 1) / (k - 1)).round()],
    ];

/// Ready-made classes: thresholds for UFBoot/SH-aLRT (0–100, high values
/// mean more) and for the standard bootstrap.
enum SupportPreset { auto, two, three, four, five, quantiles }

/// Where the figure legend goes.
enum LegendPosition { below, right }

/// Shape of the support marks on the nodes.
enum MarkShape { circle, square, diamond, triangle }

/// How a branch joins its parent: right angles, right angles with rounded
/// corners, or a straight diagonal line.
enum BranchStyle { square, rounded, slanted }

/// Pixels (1/96 in) per typographic point: sizes are set in points and the
/// figure width in centimetres, so the exported figure has its real size.
const _pt = 96 / 72;
const _pxPerCm = 96 / 2.54;

/// Usual figure widths of journals (cm): one column, 1.5 columns, full page.
const _widthPresets = [8.5, 12.0, 17.5];

/// Same width and height for every field of the editing panel.
const _fieldW = 176.0, _fieldH = 36.0;

/// Width of the editor's option panel: two fields side by side.
const _panelW = 2 * _fieldW + 14;

/// Text given to a tip in place of its built label.
typedef _Rename = ({String text, bool italic, bool bold});

/// Label drawn as a bar beside a clade (manual, or one per taxon of a rank).
typedef _CladeMark = ({String text, Color color, bool italic});

/// One part of a tip label and its style.
class LabelPart {
  const LabelPart(this.field, {this.italic = false, this.bold = false, this.parens = false});
  final TipField field;
  final bool italic, bold, parens;

  LabelPart copyWith({bool? italic, bool? bold, bool? parens}) =>
      LabelPart(field, italic: italic ?? this.italic, bold: bold ?? this.bold, parens: parens ?? this.parens);
}

/// Ready-made label formats.
const _presets = <String, List<LabelPart>>{
  'original': [LabelPart(TipField.label, italic: true)],
  'species': [LabelPart(TipField.species, italic: true)],
  'speciesVoucher': [LabelPart(TipField.species, italic: true), LabelPart(TipField.voucher, bold: true, parens: true)],
  'speciesAccession': [LabelPart(TipField.species, italic: true), LabelPart(TipField.accession, bold: true, parens: true)],
  // Tips without a locality show the species alone.
  'speciesLocality': [LabelPart(TipField.species, italic: true), LabelPart(TipField.locality, parens: true)],
  'familySpecies': [LabelPart(TipField.family, bold: true), LabelPart(TipField.species, italic: true), LabelPart(TipField.accession, parens: true)],
};

/// Fonts of the figure: the app's font and the usual figure fonts of the
/// system.
const _fonts = ['Montserrat', 'Arial', 'Calibri', 'Times New Roman', 'Georgia', 'Courier New'];

/// Colours of the row groups (one per taxon, in order down the tree).

/// Swatches of the colour picker.
const _swatches = [
  Color(0xFF111827), Color(0xFF374151), Color(0xFF6B7280), Color(0xFF9CA3AF), Color(0xFFD1D5DB), Color(0xFFFFFFFF),
  SplaceBlue.c900, SplaceBlue.c700, SplaceBlue.c500, SplaceBlue.c400, SplaceBlue.c300, SplaceBlue.c100,
  SplacePalette.blue900, SplacePalette.blue600, SplacePalette.sky500, SplacePalette.sky300, SplacePalette.sky100, SplacePalette.yellow,
  SplacePalette.orange, SplacePalette.red500, SplacePalette.red700, SplacePalette.red900, SplaceRed.c700, SplaceRed.c50,
];

enum _Tab { tree, branches, labels, colours, legend, export, compare }

/// Copy of the editable state, for undo and redo.
class _Snap {
  _Snap(this.tree, this.collapsed, this.truncated, this.cladeColors, this.highlights, this.cladeLabels, this.renamed, this.rooting);
  final TreeNode tree;
  final Set<TreeNode> collapsed, truncated;
  final Map<TreeNode, Color> cladeColors, highlights;
  final Map<TreeNode, _CladeMark> cladeLabels;
  final Map<String, _Rename> renamed;
  final TreeRooting rooting;
}

/// Look of the figure: what the painter and the SVG writer need besides the
/// layout. The figure has its own colours (white background by default),
/// so the drawing on screen is what gets exported.
class _Style {
  const _Style({
    required this.family,
    required this.font,
    required this.supportFont,
    required this.legendFont,
    required this.lineW,
    required this.dot,
    required this.branch,
    required this.label,
    required this.background,
    required this.classes,
    required this.support,
    required this.supportMin,
    required this.supportBelow,
    this.supportArrow = false,
    this.supportCurved = false,
    this.markShape = MarkShape.circle,
    this.barWidth = 0,
    this.barFont = 0,
    this.heatGap = 2,
    required this.proportional,
    required this.tipDots,
    required this.lengths,
    required this.showLabels,
    required this.align,
    required this.labelGap,
    required this.groupRows,
    required this.groupLabels,
    required this.legendBox,
    required this.legendTitle,
    required this.title,
    required this.titleFont,
    required this.margin,
    required this.branchStyle,
    required this.markOutgroup,
    required this.highlightAlpha,
  });

  final String family, legendTitle, title;

  /// Sizes in pixels (1/96 in).
  final double font, supportFont, legendFont, titleFont, lineW, dot, supportMin, labelGap, margin, highlightAlpha;
  final Color branch, label, background;

  /// Support classes, highest first.
  final List<SupportClass> classes;

  /// Shape of the support marks.
  final MarkShape markShape;

  /// Clade bars: line width and label size in px (0: from the branches and
  /// the tip labels); gap between heatmap columns in px.
  final double barWidth, barFont, heatGap;

  double get barStroke => barWidth > 0 ? barWidth : math.max(2, lineW * 1.6);
  double get barText => barFont > 0 ? barFont : font;
  final TreeSupport support;
  final BranchStyle branchStyle;
  final bool supportBelow, supportArrow, supportCurved, proportional, tipDots, lengths, showLabels, align, groupRows, groupLabels, legendBox, markOutgroup;

  static const muted = Color(0xFF6B7280);
  static const guide = Color(0xFF9CA3AF);
  static const outgroup = Color(0xFFE5E7EB);

  Color supportColor(double? v) {
    if (v == null || classes.isEmpty) return muted;
    for (final c in classes) {
      if (v >= c.from) return c.color;
    }
    return classes.last.color;
  }

  double radius(double? v) {
    if (proportional) return math.max(1.0, dot * (0.35 + 0.65 * ((v ?? 0) / 100).clamp(0.0, 1.0)));
    return support == TreeSupport.dots ? dot : dot * 0.7;
  }

  /// Title height on top of the figure.
  double get titleH => title.trim().isEmpty ? 0 : titleFont * 1.35 + 8;
}

/// Rectangular tree drawing of a Newick tree: phylogram or cladogram,
/// rooted as inferred, on the outgroup, at the midpoint or on a branch the
/// user picks. Clades can be rotated, collapsed, coloured and used as root;
/// long branches can be shortened (marked `//`); every edit can be undone.
/// Tip labels are built from the taxonomy of the records (species in
/// italic, voucher in bold…), rows, branches and labels can be coloured by
/// any rank, and the legend is drawn in the figure. Exports Newick, SVG
/// and PNG at the chosen DPI.
class TreeViewer extends StatefulWidget {
  const TreeViewer({
    super.key,
    required this.newick,
    this.outgroup = const [],
    this.fileName = 'tree',
    this.bootstrapScale = false,
    this.tipInfo = const {},
    this.title = '',
    this.compareWith = const [],
    this.delimitations = const [],
    this.figure,
    this.onFigureChanged,
    this.onIdentify,
  });

  final String newick;

  /// Figure saved before (options and edits, see [treeFigureVersion]): the
  /// viewer opens as it was left.
  final Map<String, dynamic>? figure;

  /// Called (shortly after the edits stop) with the figure as JSON, so the
  /// project keeps it and saves it in the project file.
  final ValueChanged<Map<String, dynamic>>? onFigureChanged;

  /// "Identify by BLAST" of a tip or clade: gets its tips (names as in
  /// the tree) and gives back the tips to rename in the figure (tip → new
  /// name, in italic), or null.
  final Future<Map<String, String>?> Function(BuildContext context, List<String> tips)? onIdentify;

  /// Species delimitations (mPTP…) that can be shown as bars beside the
  /// tips, each with its own button; tips are matched by name.
  final List<TreeDelimitation> delimitations;

  /// Name of the tree (editor header, comparison heading).
  final String title;

  /// Other trees it can be compared with, face to face.
  final List<TreeOption> compareWith;
  final List<String> outgroup;
  final String fileName;

  /// Standard bootstrap (strong ≥ 70) instead of UFBoot (strong ≥ 95).
  final bool bootstrapScale;

  /// Taxonomy and identifiers by tip name.
  final Map<String, TipInfo> tipInfo;

  @override
  State<TreeViewer> createState() => _TreeViewerState();
}

class _TreeViewerState extends State<TreeViewer> {
  /// For the extensions (part files): `setState` is protected.
  void _set(VoidCallback fn) => setState(fn);

  TreeNode? _tree;
  String? _error;
  late TreeRooting _rooting = widget.outgroup.isNotEmpty ? TreeRooting.outgroup : TreeRooting.midpoint;
  TreeShape _shape = TreeShape.phylogram;

  /// Circular drawing: the opening of the circle and where it starts
  /// (degrees, 0 = the first row at the top).
  bool _circular = false;
  double _arcDeg = 350, _rotateDeg = 0;
  TreeSupport _support = TreeSupport.numbers;
  _Tab _tab = _Tab.tree;

  // Figure.
  String _family = 'Montserrat', _title = '', _legendTitle = '';
  bool _align = false, _tipDots = false, _showLabels = true, _lengths = false, _scaleBar = true, _figLegend = true, _proportional = false;
  bool _supportBelow = false, _supportArrow = false, _supportCurved = false, _legendBox = true, _transparent = false, _markOutgroup = true;
  bool _groupRows = true, _groupBranches = false, _groupLabels = false;
  BranchStyle _branchStyle = BranchStyle.square;

  /// Sizes in points (converted to pixels for the drawing).
  double _font = 9, _supportFont = 7, _legendFont = 8, _titleFont = 12, _lineW = 1, _dot = 2.5, _labelGap = 4, _margin = 10;
  double _xScale = 1, _yScale = 1, _dpi = 300, _highlightOpacity = 18;

  /// Width of the figure in centimetres (the same on any screen); its
  /// height follows from the number of rows.
  double _widthCm = 17.5;

  /// Width of the branches in cm (0: automatic, at least 45 % of the
  /// figure) and side of the heatmap cells in pt (0: from the row height).
  double _treeWidthCm = 0, _heatCellPt = 0;

  /// Support mark shape; clade bar width and label size and heatmap column
  /// gap in pt (0: automatic).
  MarkShape _markShape = MarkShape.circle;
  double _barWidthPt = 0, _barFontPt = 0, _heatGapPt = 1.5;

  Color _branchColor = const Color(0xFF111827), _labelColor = const Color(0xFF111827), _background = const Color(0xFFFFFFFF);
  LegendPosition _legendPos = LegendPosition.below;

  /// Length of the scale bar in substitutions per site (0 = automatic).
  double _barLength = 0;

  /// Support below this is not drawn (0 = all).
  double _supportMin = 0;

  /// Support classes: a preset (automatic: 95/80 for UFBoot and SH-aLRT,
  /// 70/50 for the bootstrap) until the user edits them; then their own.
  SupportPreset _supportPreset = SupportPreset.auto;
  List<SupportClass>? _classesCustom;
  bool _supportInLegend = true;
  String _supportLegendTitle = '';
  List<LabelPart> _format = _presets['original']!;
  TaxRank? _colorBy;

  /// SALVE heatmap columns beside the labels.
  final Set<HeatField> _heat = {};

  /// Delimitations shown as bars beside the labels (ids, in the order
  /// they were turned on).
  final List<String> _delims = [];

  String _query = '';
  TreeNode? _selected, _hover;
  final Set<TreeNode> _collapsed = {};

  /// Branches drawn shorter than they are (marked `//`).
  final Set<TreeNode> _truncated = {};

  /// Colours given to clades (their branches).
  final Map<TreeNode, Color> _cladeColors = {};

  /// Coloured boxes behind clades.
  final Map<TreeNode, Color> _highlights = {};

  /// Bars with a name beside clades.
  final Map<TreeNode, _CladeMark> _cladeLabels = {};

  /// Tips given their own text (by tip name).
  final Map<String, _Rename> _renamed = {};

  /// Rank whose taxa get a bar beside their clades (null = none).
  TaxRank? _barRank;

  /// The full-window editor is a route of its own, rebuilt on every change.
  final _changes = ValueNotifier(0);
  Route<void>? _editor;
  final _editorFocus = FocusNode();

  /// Editor canvas: where the figure's corner is on screen and its scale
  /// (screen only; the figure keeps its size in cm).
  Offset _pan = Offset.zero;
  double _scale = 1;
  bool _fitPending = true, _fitPage = false;
  Size _viewport = Size.zero;

  // Comparison with another tree (tanglegram).
  bool _comparing = false;
  int _otherIndex = 0;
  int? _otherLoaded;
  TreeNode? _otherTree;
  String? _otherError;
  bool _untangle = true, _markConflicts = true, _groupConnectors = true;

  /// The tree being edited on the right, the other one on the left.
  bool _swapSides = false;
  Color _conflictColor = SplacePalette.red500;
  double _gapPct = 14;
  String? _tangleHover;
  final List<_Snap> _undo = [], _redo = [];
  final _scroll = ScrollController();
  final _tipCache = <String, TipInfo>{};
  late Map<String, TipInfo> _byKey = _keyed(widget.tipInfo);

  /// Background of the searched text inside the labels.
  static const _markColor = SplacePalette.yellow;

  @override
  void initState() {
    super.initState();
    // Records give species and vouchers: start with "Species (voucher)".
    if (widget.tipInfo.values.any((i) => i.voucher.isNotEmpty)) {
      _format = _presets['speciesVoucher']!;
    } else if (widget.tipInfo.isNotEmpty) {
      _format = _presets['speciesAccession']!;
    }
    _build();
    final saved = widget.figure;
    if (saved != null) {
      try {
        _applyFigure(saved);
        _lastFigure = jsonEncode(saved);
      } catch (_) {
        // A figure that cannot be read: the defaults stay.
      }
    }
    _changes.addListener(_figureChanged);
  }

  /// The figure as last reported to [TreeViewer.onFigureChanged].
  String? _lastFigure;
  Timer? _figureTimer;

  @override
  void didUpdateWidget(TreeViewer old) {
    super.didUpdateWidget(old);
    if (!identical(old.tipInfo, widget.tipInfo)) {
      _byKey = _keyed(widget.tipInfo);
      _tipCache.clear();
    }
    if (old.newick != widget.newick) {
      _undo.clear();
      _redo.clear();
      _build();
    }
  }

  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    _changes.value++;
  }

  @override
  void dispose() {
    // Edits made in the last moment are kept too.
    if (_figureTimer != null) _reportFigure();
    _changes.removeListener(_figureChanged);
    final editor = _editor;
    final changes = _changes;
    if (editor != null && editor.isActive) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (editor.isActive) editor.navigator?.removeRoute(editor);
        changes.dispose();
      });
    } else {
      changes.dispose();
    }
    _scroll.dispose();
    _editorFocus.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------------
  // Tree and edits
  // ---------------------------------------------------------------------

  static void _reverse(TreeNode n) {
    final r = n.children.reversed.toList();
    n.children
      ..clear()
      ..addAll(r);
  }

  // ---------------------------------------------------------------------
  // Labels and groups
  // ---------------------------------------------------------------------

  static String _key(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_');

  static Map<String, TipInfo> _keyed(Map<String, TipInfo> m) => {for (final e in m.entries) _key(e.key): e.value};

  // ---------------------------------------------------------------------
  // Figure
  // ---------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final l10n = context.l10n;
    if (_error != null || _tree == null) {
      return TonePanel(tone: PanelTone.danger, child: Text(l10n.treeParseError(_error ?? ''), style: const TextStyle(fontSize: 13)));
    }
    final tree = _tree!;
    final rows = _rows(tree);
    final (groupOf, groupColors) = _groups(rows);
    final circle = _circular ? _circle(tree, groupOf, groupColors) : null;
    final layout = circle == null ? _layout(tree, _width, groupOf, groupColors) : null;
    final figure = circle?.size ?? layout!.size;

    // On the page: the figure as it will be exported, and the way into the
    // full-window editor.
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
        PrimaryButton(label: l10n.treeOpenEditor, icon: FA.penToSquare, onPressed: _openEditor),
        if (widget.compareWith.isNotEmpty) ChipButton(label: l10n.treeCompare, icon: FA.clone, keepIcon: true, onPressed: () => _openEditor(compare: true)),
        const SizedBox(width: 8),
        ChipButton(label: 'Newick', onPressed: () => _save('nwk', toNewick(tree))),
        ChipButton(label: 'SVG', onPressed: () => _save('svg', _svg(tree))),
        ChipButton(label: 'PNG (${_dpi.round()} dpi)', onPressed: _savePng),
      ]),
      if (widget.delimitations.isNotEmpty) ...[
        const SizedBox(height: 10),
        _delimButtons(context),
      ],
      const SizedBox(height: 12),
      Container(
        decoration: BoxDecoration(color: t.surface2, borderRadius: BorderRadius.circular(12), border: Border.all(color: t.border)),
        clipBehavior: Clip.antiAlias,
        child: LayoutBuilder(builder: (context, box) {
          // Fits the width of the page (the figure keeps its own size).
          final zoom = ((box.maxWidth - 32) / figure.width).clamp(0.25, 2.0);
          final shown = figure * zoom;
          final height = math.min(shown.height + 32, math.max(320.0, MediaQuery.sizeOf(context).height * 0.6));
          return SizedBox(
            height: height,
            child: Scrollbar(
              controller: _scroll,
              thumbVisibility: shown.height + 32 > height,
              child: SingleChildScrollView(
                controller: _scroll,
                padding: const EdgeInsets.all(16),
                child: Center(
                  child: MouseRegion(
                    cursor: SystemMouseCursors.click,
                    child: GestureDetector(
                      onTap: _openEditor,
                      child: DecoratedBox(
                        decoration: const BoxDecoration(boxShadow: shadowMd),
                        child: CustomPaint(
                          size: shown,
                          painter: circle != null
                              ? _FnPainter((canvas, _) {
                                  canvas.scale(zoom);
                                  _drawCircle(_CanvasPen(canvas), circle, groupOf, groupColors, export: true);
                                })
                              : _painter(layout!, groupOf, groupColors, export: true, zoom: zoom),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        }),
      ),
      const SizedBox(height: 6),
      Text(l10n.treeEditorHint, style: TextStyle(fontSize: 12, color: t.textMuted)),
      const SizedBox(height: 4),
      _statsRow(context, tree, figure),
    ]);
  }

  // ---------------------------------------------------------------------
  // Full-window editor
  // ---------------------------------------------------------------------

  static bool _sameFormat(List<LabelPart> a, List<LabelPart> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].field != b[i].field || a[i].italic != b[i].italic || a[i].bold != b[i].bold || a[i].parens != b[i].parens) return false;
    }
    return true;
  }

  /// Buttons in one scrolling row ([scroll]) or wrapped in lines.
  static Widget _bar(bool scroll, List<Widget> children) => scroll
      ? SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(children: [for (final (i, w) in children.indexed) ...[if (i > 0) const SizedBox(width: 8), w]]),
        )
      : Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: children);

}
