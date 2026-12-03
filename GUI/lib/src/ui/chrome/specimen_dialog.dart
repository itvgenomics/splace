import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/genbank.dart';
import '../../core/locus_organizer.dart' show naturalCompare;
import '../../core/specimens.dart';
import '../common.dart';
import '../fa.dart';
import '../theme.dart';
import '../widgets/dialogs.dart';
import '../widgets/kit.dart';
import '../widgets/splace_tooltip.dart';

/// "Link markers by specimen": records of different markers from the same
/// specimen become one row of the matrix. A checked row is linked: links
/// found by voucher, sample code or haplotype come checked, and unchecking
/// keeps the records apart. Suggestions (specimens of one species whose
/// markers complement each other) and doubtful links come first,
/// unchecked; the header box checks everything shown. "Link to…" joins a
/// row to another specimen of its species. Applying makes the samples
/// specimens.
Future<void> showSpecimenDialog(BuildContext context) => showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => ProjectScope(controller: ProjectScope.read(context), child: const _SpecimenDialog()),
    );

/// A row: one specimen as linked now, its records and the record of each
/// marker.
class _Row {
  _Row(this.specimen, this.records, this.genes);
  final Specimen specimen;
  final List<GbRecord> records;

  /// marker → records that carry it.
  final Map<String, List<GbRecord>> genes;

  /// Everything that joined its records: the identifiers two of them share
  /// and the user's links (the "Linked by" column).
  final Set<SpecimenLink> how = {};

  /// The suggestion it heads or joins (null: none).
  _Suggestion? suggestion;

  String get id => specimen.keys.first;
  String get species => specimen.species.toLowerCase();

  /// No identifier at all: only a person can tell which specimen it is.
  bool get unidentified => records.every((r) => !SpecimenIds.fromRecord(r).usable);

  /// Without identifier and linked to nothing.
  bool get loose => unidentified && specimen.link == SpecimenLink.none;

  /// Joined only by a haplotype name: to confirm.
  bool get doubtful => how.contains(SpecimenLink.haplotype) && !how.any((l) => l.index < SpecimenLink.haplotype.index);

  bool get member => suggestion != null && suggestion!.head != this;
}

/// Rows of one species whose markers do not repeat: the most complete
/// ([head]) and the ones that would join it.
class _Suggestion {
  _Suggestion(this.head, this.members);
  final _Row head;
  final List<_Row> members;
}

class _SpecimenDialog extends StatefulWidget {
  const _SpecimenDialog();

  @override
  State<_SpecimenDialog> createState() => _SpecimenDialogState();
}

class _SpecimenDialogState extends State<_SpecimenDialog> {
  /// The links made with "Link to…" (and kept from earlier), by record.
  late Map<String, String> _manual = Map.of(ProjectScope.read(context).manualSpecimens);

  /// Boxes the user changed, by row; the others keep their default.
  final _checked = <String, bool>{};
  final _filter = TextEditingController();
  bool _onlyToCheck = false;

  /// Columns beyond this many markers go to "Other markers".
  static const _maxGeneColumns = 7;

  @override
  void dispose() {
    _filter.dispose();
    super.dispose();
  }

  /// Joins [row] to [target] at once (a new specimen made by hand).
  void _linkTo(_Row row, _Row target) => setState(() {
        final existing = _manual[target.records.first.accession];
        final token = existing != null && !existing.startsWith('~solo:') ? existing : '~link:${target.records.first.accession}';
        for (final x in [...target.records, ...row.records]) {
          _manual[x.accession] = token;
        }
        _checked
          ..remove(row.id)
          ..remove(target.id);
      });

  @override
  Widget build(BuildContext context) {
    final c = ProjectScope.of(context);
    final l10n = context.l10n;
    final t = context.tokens;
    final index = {for (final (i, r) in c.records.indexed) r.accession: i};
    final specimens = linkSpecimens([
      for (final r in c.records) SpecimenItem(r.accession, r.organismName, SpecimenIds.fromRecord(r), manual: _manual[r.accession]),
    ]);

    // Markers, most frequent first.
    final count = <String, int>{};
    final genesOf = <String, List<String>>{};
    for (final r in c.records) {
      final g = genesOf[r.accession] = c.markerGenesOf(index[r.accession]!);
      for (final x in g) {
        count.update(x, (v) => v + 1, ifAbsent: () => 1);
      }
    }
    final genes = count.keys.toList()..sort((a, b) => count[b] != count[a] ? count[b]! - count[a]! : naturalCompare(a, b));
    final shown = genes.take(_maxGeneColumns).toList();
    final other = genes.length > shown.length;

    final rows = [
      for (final s in specimens)
        () {
          final recs = [for (final k in s.keys) c.records[index[k]!]];
          final byGene = <String, List<GbRecord>>{};
          for (final r in recs) {
            for (final g in genesOf[r.accession]!) {
              (byGene[g] ??= []).add(r);
            }
          }
          return _Row(s, recs, byGene);
        }(),
    ];

    // What the identifiers alone would join: an automatic link counts in a
    // row when at least two of its records are in it.
    final auto = {
      for (final s in linkSpecimens([for (final r in c.records) SpecimenItem(r.accession, r.organismName, SpecimenIds.fromRecord(r))]))
        for (final k in s.keys) k: s,
    };
    for (final r in rows) {
      final keys = r.specimen.keys.toSet();
      for (final k in keys) {
        final a = auto[k]!;
        if (a.link != SpecimenLink.none && a.keys.where(keys.contains).length > 1) r.how.add(a.link);
      }
      if (r.specimen.link == SpecimenLink.manual || r.specimen.link == SpecimenLink.species) r.how.add(r.specimen.link);
    }
    final bySpecies = <String, List<_Row>>{};
    for (final r in rows) {
      (bySpecies[r.species] ??= []).add(r);
    }

    // Suggestions: in each species, rows whose markers do not repeat, the
    // most complete first; rows without identifier join first (they may be
    // the same specimen). Two rows with the same marker never join (no
    // sequence is dropped); rows split by hand are left alone.
    final suggestions = <_Suggestion>[];
    int byMarkers(_Row a, _Row b) => b.genes.length != a.genes.length ? b.genes.length - a.genes.length : naturalCompare(a.specimen.label, b.specimen.label);
    for (final all in bySpecies.values) {
      final rs = [
        for (final r in all)
          if (r.genes.isNotEmpty && !r.records.any((x) => _manual[x.accession]?.startsWith('~solo:') ?? false)) r,
      ];
      if (rs.length < 2) continue;
      final used = <_Row>{};
      for (final seed in rs.toList()..sort(byMarkers)) {
        if (!used.add(seed)) continue;
        final markers = {...seed.genes.keys};
        final members = <_Row>[];
        final others = rs.where((r) => !used.contains(r)).toList()
          ..sort((a, b) => a.unidentified != b.unidentified ? (a.unidentified ? -1 : 1) : byMarkers(a, b));
        for (final r in others) {
          if (r.genes.keys.any(markers.contains)) continue;
          members.add(r);
          used.add(r);
          markers.addAll(r.genes.keys);
        }
        if (members.isEmpty) continue;
        final s = _Suggestion(seed, members);
        suggestions.add(s);
        for (final r in [seed, ...members]) {
          r.suggestion = s;
        }
      }
    }

    // The boxes. A linked row is checked unless only a haplotype joins it;
    // a suggested row is unchecked; a row of one record has nothing to
    // link (unless suggested).
    bool checkable(_Row r) => r.member || r.records.length > 1;
    bool isChecked(_Row r) => _checked[r.id] ?? (!r.member && !r.doubtful);
    // A suggestion cannot join a head whose own records are being split.
    bool blocked(_Row r) => r.member && r.suggestion!.head.records.length > 1 && !isChecked(r.suggestion!.head);

    // To check, shown first: suggestions, haplotype-only links, and lone
    // records without identifier in species with other specimens.
    bool toCheck(_Row r) => r.suggestion != null || r.doubtful || (r.loose && bySpecies[r.species]!.length > 1);
    int byName(_Row a, _Row b) {
      final sp = a.species.compareTo(b.species);
      return sp != 0 ? sp : naturalCompare(a.specimen.label, b.specimen.label);
    }

    final ordered = <_Row>[
      // Each suggestion with its head right above its members.
      for (final s in suggestions.toList()..sort((a, b) => byName(a.head, b.head))) ...[s.head, ...s.members],
      ...rows.where((r) => r.suggestion == null && toCheck(r)).toList()..sort(byName),
      ...rows.where((r) => !toCheck(r)).toList()..sort(byName),
    ];
    final checkCount = rows.where(toCheck).length;
    final query = _filter.text.trim().toLowerCase();
    final visible = [
      for (final r in ordered)
        if ((!_onlyToCheck || toCheck(r)) &&
            (query.isEmpty ||
                '${r.specimen.species} ${r.specimen.label} ${r.records.map((x) => x.accession).join(' ')}'.toLowerCase().contains(query)))
          r,
    ];

    // Header box: every row shown that can be checked.
    final boxes = visible.where((r) => checkable(r) && !blocked(r)).toList();
    final allChecked = boxes.isNotEmpty && boxes.every(isChecked);
    final noneChecked = boxes.every((r) => !isChecked(r));
    void checkAll(bool v) => setState(() {
          for (final r in visible.where(checkable)) {
            _checked[r.id] = v;
          }
        });

    // What applying gives.
    final split = rows.where((r) => r.records.length > 1 && !r.member && !isChecked(r)).toList();
    final joining = rows.where((r) => r.member && isChecked(r) && !blocked(r)).length;
    final result = rows.length + split.fold<int>(0, (a, r) => a + r.records.length - 1) - joining;

    void apply() {
      final m = Map.of(_manual);
      for (final r in split) {
        for (final x in r.records) {
          m[x.accession] = '~solo:${x.accession}';
        }
      }
      for (final s in suggestions) {
        final join = s.members.where((r) => isChecked(r) && !blocked(r)).toList();
        if (join.isEmpty) continue;
        final token = '$speciesLinkPrefix${s.head.records.first.accession}';
        for (final r in [s.head, ...join]) {
          for (final x in r.records) {
            m[x.accession] = token;
          }
        }
      }
      c.applySpecimenLinks(m);
      Navigator.pop(context);
    }

    final complete = rows.where((r) => shown.every(r.genes.containsKey) && !other).length;
    int by(SpecimenLink l) => rows.where((r) => r.how.contains(l)).length;
    final unidentified = rows.where((r) => r.loose).fold<int>(0, (a, r) => a + r.records.length);

    (String, Color) tagOf(SpecimenLink l) => switch (l) {
          SpecimenLink.voucher => (l10n.specimenByVoucher, t.accent),
          SpecimenLink.sampleCode => (l10n.specimenBySampleCode, t.accent),
          SpecimenLink.haplotype => (l10n.specimenByHaplotype, SplaceTokens.warn),
          SpecimenLink.manual => (l10n.specimenByHand, SplaceTokens.success),
          SpecimenLink.species => (l10n.specimenBySpecies, SplacePalette.blue600),
          SpecimenLink.none => (l10n.specimenSingle, t.textMuted),
        };

    /// The tags of the "Linked by" column.
    List<(String, Color)> tagsOf(_Row r) {
      final tags = [
        for (final l in SpecimenLink.values)
          if (r.how.contains(l)) tagOf(l),
      ];
      if (r.member) tags.add((l10n.specimenSuggestedWith(r.suggestion!.head.specimen.label), SplaceTokens.warn));
      if (tags.isEmpty) tags.add(r.loose ? (l10n.specimenNoId, SplaceTokens.warn) : tagOf(SpecimenLink.none));
      return tags;
    }

    String idsOf(GbRecord r) {
      final ids = SpecimenIds.fromRecord(r);
      return '${r.accession}: ${ids.isEmpty ? l10n.specimenNoIdLong : ids.describe(voucherWord: l10n.specimenVoucher, sampleWord: l10n.specimenSampleCode, haplotypeWord: l10n.specimenHaplotype)}';
    }

    String markersOf(_Row r) => [for (final g in genes) if (r.genes.containsKey(g)) g].join(', ');

    Widget geneCell(List<GbRecord> recs) {
      if (recs.isEmpty) return Text('—', style: TextStyle(color: t.textFaint));
      if (recs.length == 1) return Text(recs.first.accession, style: const TextStyle(fontFamily: monoFont, fontSize: 12));
      // Two records of one marker in a specimen: the longest is used.
      return SplaceTooltip(
        message: l10n.specimenSeveral(recs.map((x) => x.accession).join(', ')),
        child: Text(l10n.specimenNRecords('${recs.length}'), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: SplaceTokens.warn)),
      );
    }

    // "Link to…": the other specimens of the species, with a search (a
    // species can have hundreds); the suggested one first, with a star.
    Widget linkTo(_Row r) {
      final targets = bySpecies[r.species]!.where((o) => o != r).toList()
        ..sort((a, b) {
          final sa = r.suggestion != null && r.suggestion == a.suggestion, sb = r.suggestion != null && r.suggestion == b.suggestion;
          return sa != sb ? (sa ? -1 : 1) : byName(a, b);
        });
      if (targets.isEmpty) return const SizedBox.shrink();
      return Align(
        alignment: Alignment.centerLeft,
        child: SearchAnchor(
          isFullScreen: false,
          viewHintText: l10n.specimenLinkToSearch,
          viewConstraints: const BoxConstraints(minWidth: 340, maxWidth: 460, maxHeight: 380),
          builder: (context, search) => SplaceTooltip(
            message: l10n.specimenLinkToInfo,
            child: ChipButton(label: l10n.specimenLinkTo, icon: FA.link, style: ChipButtonStyle.soft, onPressed: search.openView),
          ),
          suggestionsBuilder: (context, search) {
            final q = search.text.trim().toLowerCase();
            return [
              for (final o in targets)
                if (q.isEmpty ||
                    '${o.specimen.label} ${markersOf(o)} ${o.records.map((x) => x.accession).join(' ')}'.toLowerCase().contains(q))
                  ListTile(
                    key: ValueKey('link-to-${o.id}'),
                    dense: true,
                    leading: r.suggestion != null && r.suggestion == o.suggestion ? const Icon(FA.link, size: 13, color: SplaceTokens.warn) : null,
                    title: Text(o.specimen.label, style: const TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: Text(markersOf(o), style: TextStyle(color: t.textMuted)),
                    onTap: () {
                      search.closeView(null);
                      _linkTo(r, o);
                    },
                  ),
            ];
          },
        ),
      );
    }

    // Column widths: species and specimen names are never cut (the table
    // scrolls sideways when they do not fit).
    final measure = TextMeasure(context);
    double width(String text, TextStyle style) => measure.width(text, style);
    double widest(Iterable<String> texts, TextStyle style) => measure.widest(texts, style);

    const cellPad = 28.0;
    const tagStyle = TextStyle(fontSize: 12, fontWeight: FontWeight.w600);
    final headStyle = TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: t.textMuted);
    double tagsWidth(_Row r) => tagsOf(r).fold<double>(0, (a, tag) => a + width(tag.$1, tagStyle) + 22 + 6);
    final columns = [
      '',
      l10n.colSpecies,
      l10n.colSpecimen,
      l10n.colLinkedBy,
      l10n.specimenLinkToHeader,
      ...shown,
      if (other) l10n.specimenOtherMarkers,
    ];
    final minWidths = [
      48.0,
      math.max(widest(rows.map((r) => r.specimen.species), const TextStyle(fontSize: 13, fontStyle: FontStyle.italic, fontWeight: FontWeight.w600)),
              width(l10n.colSpecies, headStyle)) +
          cellPad,
      math.max(
            (rows.any((r) => r.member) ? 20.0 : 0.0) +
                widest(rows.map((r) => r.specimen.label), const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
            width(l10n.colSpecimen, headStyle),
          ) +
          cellPad,
      math.max(rows.fold<double>(0, (m, r) => math.max(m, tagsWidth(r))), width(l10n.colLinkedBy, headStyle)) + cellPad,
      math.max(width(l10n.specimenLinkTo, const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)) + 50, width(l10n.specimenLinkToHeader, headStyle)) +
          cellPad,
      for (final g in shown) math.max(width('XX000000.0', const TextStyle(fontFamily: monoFont, fontSize: 12)), width(g, headStyle)) + cellPad,
      if (other) 160.0,
    ];

    Widget box({required bool? value, required ValueChanged<bool?>? onChanged, bool tristate = false}) =>
        SmallSwitch(value: value, onChanged: onChanged == null ? null : (v) => onChanged(v));

    return SplaceDialog(
      icon: FA.vial,
      title: l10n.specimenTitle,
      subtitle: l10n.specimenSubtitle,
      size: DialogSize.full,
      scroll: false,
      footerLeading: Text(l10n.specimenFooter('${c.records.length}', '$result'), style: TextStyle(fontSize: 13, color: t.textMuted)),
      actions: [
        DialogCancelButton(onPressed: () => Navigator.pop(context)),
        FilledButton(onPressed: apply, child: Text(l10n.specimenApply)),
      ],
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        TonePanel(
          tone: PanelTone.info,
          icon: FA.circleInfo,
          title: l10n.specimenHowTitle,
          child: Text(l10n.specimenHow, style: const TextStyle(fontSize: 13, height: 1.5)),
        ),
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 6, children: [
          TagChip(l10n.specimenCount('${rows.length}'), icon: FA.vial),
          TagChip(l10n.specimenComplete('$complete', '${genes.length}'), icon: FA.circleCheck, color: SplaceTokens.success),
          for (final l in SpecimenLink.values.where((l) => l != SpecimenLink.none))
            if (by(l) > 0) TagChip('${by(l)} · ${tagOf(l).$1}', color: tagOf(l).$2),
          if (suggestions.isNotEmpty) TagChip(l10n.specimenSuggestions('${suggestions.length}'), icon: FA.link, color: SplaceTokens.warn),
          if (unidentified > 0) TagChip(l10n.specimenUnidentified('$unidentified'), icon: FA.triangleExclamation, color: SplaceTokens.warn),
        ]),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(
            child: SmallInput(
              controller: _filter,
              hint: l10n.specimenSearch,
              icon: FA.magnifyingGlass,
              info: l10n.specimenSearchInfo,
              onChanged: (_) => setState(() {}),
            ),
          ),
          const SizedBox(width: 12),
          SplaceTooltip(
            message: l10n.specimenToCheckInfo,
            child: ChipButton(
              label: l10n.specimenToCheck('$checkCount'),
              icon: FA.filter,
              style: _onlyToCheck ? ChipButtonStyle.accent : ChipButtonStyle.neutral,
              onPressed: () => setState(() => _onlyToCheck = !_onlyToCheck),
            ),
          ),
          const SizedBox(width: 8),
          SplaceTooltip(
            message: l10n.specimenResetInfo,
            child: ChipButton(
              label: l10n.specimenReset,
              icon: FA.rotateLeft,
              onPressed: _manual.isEmpty && _checked.isEmpty
                  ? null
                  : () => setState(() {
                        _manual = {};
                        _checked.clear();
                      }),
            ),
          ),
        ]),
        const SizedBox(height: 12),
        Expanded(
          child: visible.isEmpty
              ? Center(child: Text(l10n.reviewNoMatch, style: TextStyle(color: t.textMuted)))
              : RecordsTable(
                  fill: true,
                  resizable: true,
                  columns: columns,
                  minWidths: minWidths,
                  flex: [for (final w in minWidths) w.round()],
                  headerCells: [
                    SplaceTooltip(
                      message: l10n.specimenCheckAll,
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: box(
                          tristate: true,
                          value: allChecked ? true : (noneChecked ? false : null),
                          onChanged: boxes.isEmpty ? null : (_) => checkAll(!allChecked),
                        ),
                      ),
                    ),
                    for (var i = 1; i < columns.length; i++) null,
                  ],
                  rowCount: visible.length,
                  rowHeight: 44,
                  // Two colours only: what needs a decision, and the rest.
                  rowColor: (i) => toCheck(visible[i]) ? Color.alphaBlend(SplaceTokens.warn.withValues(alpha: 0.06), t.surface) : t.surface,
                  onRowTap: (i) {
                    final r = visible[i];
                    if (checkable(r) && !blocked(r)) setState(() => _checked[r.id] = !isChecked(r));
                  },
                  cellBuilder: (context, i, col) {
                    final r = visible[i];
                    switch (col) {
                      case 0:
                        if (!checkable(r)) {
                          return SplaceTooltip(
                            message: l10n.specimenNothingToLink,
                            child: Padding(padding: const EdgeInsets.only(left: 10), child: Text('—', style: TextStyle(color: t.textFaint))),
                          );
                        }
                        return SplaceTooltip(
                          message: blocked(r) ? l10n.specimenBlocked : (r.member ? l10n.specimenCheckSuggestion : l10n.specimenCheckLinked),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: box(
                              value: isChecked(r) && !blocked(r),
                              onChanged: blocked(r) ? null : (v) => setState(() => _checked[r.id] = v ?? false),
                            ),
                          ),
                        );
                      case 1:
                        return Text(r.specimen.species, style: const TextStyle(fontStyle: FontStyle.italic, fontWeight: FontWeight.w600));
                      case 2:
                        // A suggested row hangs under the specimen it would join.
                        return SplaceTooltip(
                          message: r.records.map(idsOf).join('\n'),
                          child: Row(children: [
                            if (r.member) ...[
                              Transform.rotate(angle: math.pi / 2, child: Icon(FA.arrowTurnUp, size: 11, color: SplaceTokens.warn)),
                              const SizedBox(width: 8),
                            ],
                            Text(r.specimen.label, style: const TextStyle(fontWeight: FontWeight.w700)),
                          ]),
                        );
                      case 3:
                        return Row(children: [
                          for (final (j, (label, color)) in tagsOf(r).indexed) ...[
                            if (j > 0) const SizedBox(width: 6),
                            TagChip(label, color: color),
                          ],
                        ]);
                      case 4:
                        return linkTo(r);
                    }
                    if (col - 5 < shown.length) return geneCell(r.genes[shown[col - 5]] ?? const []);
                    final rest = [for (final g in genes.skip(shown.length)) if (r.genes.containsKey(g)) g];
                    return Text(rest.isEmpty ? '—' : rest.join(', '), style: TextStyle(fontSize: 12, color: rest.isEmpty ? t.textFaint : t.text));
                  },
                ),
        ),
      ]),
    );
  }
}
