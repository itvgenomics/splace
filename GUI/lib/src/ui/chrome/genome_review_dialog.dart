import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/marker_search.dart';
import '../../core/specimens.dart';
import '../../core/syngenes.dart';
import '../../services/ncbi.dart';
import '../common.dart';
import '../fa.dart';
import '../theme.dart';
import '../widgets/dialogs.dart';
import '../widgets/kit.dart';
import '../widgets/splace_tooltip.dart';

/// Colours of the HTML review modal (`.taxonomy-stacked-bar-segment`):
/// SPLACE blue for complete, yellow for partial, SPLACE red for UNVERIFIED.
const _completeColor = SplaceBlue.c600;
const _partialColor = SplacePalette.yellow;
const _partialText = Color(0xFF1F2937);
const _unverifiedColor = SplaceRed.c600;
const _otherColor = Color(0xFF9CA3AF);

/// "Shared only": cells of the markers a specimen has, and of those it
/// lacks.
final _presentCell = SplaceTokens.success.withValues(alpha: 0.16);
final _missingCell = SplaceTokens.danger.withValues(alpha: 0.10);

/// "Review genomes before importing" (Option 1), laid out like the HTML
/// modal: almost the whole window, a stacked bar of complete / partial /
/// UNVERIFIED genomes (all and selected), the selection shortcuts, a search
/// that highlights its matches and one switch per genome. Returns the
/// genomes to import, or null when cancelled.
Future<List<GenomeCandidate>?> showGenomeReviewDialog(BuildContext context, GenomeSearch search, List<GenomeCandidate> candidates,
        {MarkerSearch? markers, Map<String, int> truncated = const {}}) =>
    showDialog<List<GenomeCandidate>>(
      context: context,
      builder: (_) => _GenomeReviewDialog(search: search, candidates: candidates, markers: markers, truncated: truncated),
    );

/// The same review for records that did not come from a taxon search:
/// accessions looked up at NCBI (option 1b) and the records of GenBank
/// files (option 1c). Returns the records chosen, or null when cancelled.
Future<List<GenomeCandidate>?> showRecordsReviewDialog(BuildContext context, List<GenomeCandidate> candidates,
        {required String title, required String subtitle}) =>
    showDialog<List<GenomeCandidate>>(
      context: context,
      builder: (_) => _GenomeReviewDialog(candidates: candidates, title: title, subtitle: subtitle),
    );

/// Option 1c: reads the GenBank files of [paths], shows their records for
/// review and adds the ones chosen.
Future<void> reviewGenBankFiles(BuildContext context, List<String> paths) async {
  if (paths.isEmpty) return;
  final c = ProjectScope.read(context);
  final records = await c.readGenBankFiles(paths);
  if (!context.mounted || records == null || records.isEmpty) return;
  final l10n = context.l10n;
  final selected = await showRecordsReviewDialog(
    context,
    [for (final r in records) GenomeCandidate.fromRecord(r)],
    title: l10n.reviewTitleFiles,
    subtitle: l10n.reviewFoundFiles('${records.length}', '${paths.length}'),
  );
  if (selected == null || selected.isEmpty) {
    c.log(l10n.reviewCancelled);
    return;
  }
  c.addGenBankRecords([for (final s in selected) ?s.fileRecord], files: paths.length);
}

/// The specimens of search results (voucher, sample code, haplotype).
List<Specimen> candidateSpecimens(List<GenomeCandidate> cs) =>
    linkSpecimens([for (final c in cs) SpecimenItem(c.id, c.species.isEmpty ? c.accession : c.species, c.ids)]);

/// Marker searches: for each species, the specimen with most of the
/// searched markers (then more verified records, then more bases) and its
/// record of each marker. A marker that specimen lacks comes from a record
/// without voucher, sample code or haplotype (it may be the same specimen),
/// else from the next most complete specimen; either stays a separate row
/// until the user links it by hand, so no row mixes specimens without the
/// user deciding. Species without identified records keep the longest
/// record of each marker (verified records first).
void selectOnePerSpecies(List<GenomeCandidate> all) {
  bool better(GenomeCandidate x, GenomeCandidate y) => x.unverified != y.unverified ? !x.unverified : (x.length ?? 0) > (y.length ?? 0);
  GenomeCandidate? pick(Iterable<GenomeCandidate> cs, String marker) {
    GenomeCandidate? b;
    for (final c in cs) {
      if (c.markers.contains(marker) && (b == null || better(c, b))) b = c;
    }
    return b;
  }

  final byId = {for (final c in all) c.id: c};
  final bySpecies = <String, List<List<GenomeCandidate>>>{};
  for (final s in candidateSpecimens(all)) {
    (bySpecies[s.species.toLowerCase()] ??= []).add([for (final k in s.keys) byId[k]!]);
  }
  final keep = <GenomeCandidate>{};
  for (final group in bySpecies.values) {
    final identified = group.where((m) => m.any((c) => c.ids.usable)).toList();
    final loose = [for (final m in group) if (!identified.contains(m)) ...m];
    (int, int, int) score(List<GenomeCandidate> m) =>
        ({for (final c in m) ...c.markers}.length, m.where((c) => !c.unverified).length, m.fold(0, (a, c) => a + (c.length ?? 0)));
    // Most complete specimen first.
    final ranked = identified.toList()
      ..sort((p, q) {
        final (a, b, c) = score(p);
        final (x, y, z) = score(q);
        return a != x ? x - a : (b != y ? y - b : z - c);
      });
    for (final marker in {for (final m in group) for (final c in m) ...c.markers}) {
      GenomeCandidate? chosen = ranked.isEmpty ? null : pick(ranked.first, marker);
      chosen ??= pick(loose, marker);
      for (final m in ranked.skip(1)) {
        chosen ??= pick(m, marker);
      }
      if (chosen != null) keep.add(chosen);
    }
  }
  for (final c in all) {
    c.selected = keep.contains(c);
  }
}

/// A specimen whose records of different searched markers share a
/// voucher, sample code or haplotype.
bool groupedSpecimen(Specimen s, Map<String, GenomeCandidate> byId) =>
    s.link != SpecimenLink.none && {for (final k in s.keys) ...byId[k]!.markers}.length > 1;

/// Marker searches: the grouped specimens ([groupedSpecimen]) checked, the
/// rest not. False when no specimen is grouped.
bool selectGroupedSpecimens(List<GenomeCandidate> all) {
  final byId = {for (final c in all) c.id: c};
  final keep = <String>{};
  for (final s in candidateSpecimens(all)) {
    if (groupedSpecimen(s, byId)) keep.addAll(s.keys);
  }
  for (final c in all) {
    c.selected = keep.contains(c.id);
  }
  return keep.isNotEmpty;
}

/// A row of the marker review: one specimen and its records.
class _SpecimenRow {
  _SpecimenRow(this.specimen, this.members, {required this.grouped});
  final Specimen specimen;
  final List<GenomeCandidate> members;
  final bool grouped;

  String get species => specimen.species;
  bool get identified => members.any((c) => c.ids.usable);

  /// Its voucher (or sample code, haplotype), else its accession.
  String get label => identified ? specimen.label : members.first.accession;
  List<GenomeCandidate> of(String gene) => [for (final c in members) if (c.markers.contains(gene)) c];
  String? get locality => members.map((c) => c.country).whereType<String>().firstOrNull;

  /// true all checked, false none, null some.
  bool? get checked => members.every((c) => c.selected) ? true : (members.any((c) => c.selected) ? null : false);
}

class _GenomeReviewDialog extends StatefulWidget {
  const _GenomeReviewDialog({this.search, required this.candidates, this.markers, this.truncated = const {}, this.title, this.subtitle});

  /// The taxon search (null for accessions and GenBank files, which give
  /// their own [title] and [subtitle]).
  final GenomeSearch? search;
  final String? title, subtitle;
  final List<GenomeCandidate> candidates;

  /// Markers whose search was cut at the limit → records NCBI has.
  final Map<String, int> truncated;

  /// Set for a search of individual markers.
  final MarkerSearch? markers;

  @override
  State<_GenomeReviewDialog> createState() => _GenomeReviewDialogState();
}

enum _Kind { complete, partial, unverified, other }

_Kind _kindOf(GenomeCandidate c) => c.unverified
    ? _Kind.unverified
    : switch (c.classification) {
        GenomeClass.complete => _Kind.complete,
        GenomeClass.partial => _Kind.partial,
        _ => _Kind.other,
      };

class _GenomeReviewDialogState extends State<_GenomeReviewDialog> {
  final _filter = TextEditingController();

  /// No specimen grouped: the review started with one per species.
  bool _noGroups = false;

  /// Marker searches: only the shared specimens (records of several
  /// markers with one voucher, sample code or haplotype), and the view by
  /// species instead of by specimen.
  bool _sharedOnly = false;
  bool _bySpecies = false;

  @override
  void initState() {
    super.initState();
    // Marker searches start with the specimens whose markers are grouped
    // by voucher, sample code or haplotype.
    if (widget.markers != null) {
      _noGroups = !selectGroupedSpecimens(widget.candidates);
      if (_noGroups) selectOnePerSpecies(widget.candidates);
    }
  }

  @override
  void dispose() {
    _filter.dispose();
    super.dispose();
  }

  /// Marker searches by species: how many specimens each species has, how
  /// many are shared across markers (same voucher, sample code or
  /// haplotype), how many have every marker and how many are checked; the
  /// box checks the whole species, a click shows its specimens.
  Widget _speciesTable(BuildContext context, List<String> genes, List<_SpecimenRow> all, List<_SpecimenRow> rows) {
    final l10n = context.l10n;
    final t = context.tokens;
    final bySpecies = <String, List<_SpecimenRow>>{};
    for (final r in rows) {
      (bySpecies[r.species] ??= []).add(r);
    }
    final species = bySpecies.keys.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    if (species.isEmpty) return Center(child: Text(l10n.reviewNoMatch, style: TextStyle(color: t.textMuted)));
    bool complete(_SpecimenRow r) => genes.every((g) => r.of(g).isNotEmpty);
    bool? checked(List<_SpecimenRow> rs) {
      final all = [for (final r in rs) ...r.members];
      return all.every((c) => c.selected) ? true : (all.any((c) => c.selected) ? null : false);
    }

    void toggle(List<_SpecimenRow> rs) => setState(() {
          final on = checked(rs) != true;
          for (final r in rs) {
            for (final c in r.members) {
              c.selected = on;
            }
          }
        });

    final measure = TextMeasure(context);
    const pad = 28.0;
    final head = TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: t.textMuted);
    const name = TextStyle(fontSize: 13, fontStyle: FontStyle.italic, fontWeight: FontWeight.w700);
    const number = TextStyle(fontSize: 13, fontWeight: FontWeight.w600);
    double fit(String title, [double content = 40]) => math.max(content, measure.width(title, head)) + pad;
    final columns = ['', l10n.colSpecies, l10n.reviewColSpecimens, l10n.reviewColShared, l10n.reviewColComplete, ...genes, l10n.reviewColChecked];
    final minWidths = [
      48.0,
      fit(l10n.colSpecies, measure.widest(all.map((r) => r.species), name)),
      fit(l10n.reviewColSpecimens),
      fit(l10n.reviewColShared),
      fit(l10n.reviewColComplete),
      for (final g in genes) fit(g),
      fit(l10n.reviewColChecked, 60),
    ];
    final allOn = species.every((s) => checked(bySpecies[s]!) == true);
    final allOff = species.every((s) => checked(bySpecies[s]!) == false);
    Widget box(bool? v, VoidCallback onTap) => SmallSwitch(value: v, onChanged: (_) => onTap());
    Widget count(int n, {Color? color}) => Text('$n', style: number.copyWith(color: n == 0 ? t.textFaint : (color ?? t.text)));

    return RecordsTable(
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
            child: box(allOn ? true : (allOff ? false : null), () => setState(() {
                  for (final r in rows) {
                    for (final c in r.members) {
                      c.selected = !allOn;
                    }
                  }
                })),
          ),
        ),
        for (var i = 1; i < columns.length; i++) null,
      ],
      rowCount: species.length,
      rowHeight: 44,
      rowColor: (_) => t.surface,
      // A click shows the species' specimens.
      onRowTap: (i) => setState(() {
        _filter.text = species[i];
        _bySpecies = false;
      }),
      cellBuilder: (context, i, col) {
        final rs = bySpecies[species[i]]!;
        switch (col) {
          case 0:
            return Align(alignment: Alignment.centerLeft, child: box(checked(rs), () => toggle(rs)));
          case 1:
            return Text(species[i], style: name);
          case 2:
            return count(rs.length);
          case 3:
            return count(rs.where((r) => r.grouped).length, color: t.accent);
          case 4:
            return count(rs.where(complete).length, color: SplaceTokens.success);
        }
        if (col - 5 < genes.length) return count(rs.where((r) => r.of(genes[col - 5]).isNotEmpty).length);
        final on = rs.where((r) => r.checked != false).length;
        return Text('$on/${rs.length}', style: number.copyWith(color: on == 0 ? t.textFaint : t.text));
      },
    );
  }

  /// A selection shortcut under the search; [detail] (what it does) is its
  /// tooltip.
  Widget _selectButton(String label, String? detail, VoidCallback onPressed) {
    final button = ChipButton(label: label, onPressed: onPressed);
    return detail == null ? button : SplaceTooltip(message: detail, child: button);
  }

  void _select(bool Function(GenomeCandidate) on) => setState(() {
        for (final c in widget.candidates) {
          c.selected = on(c);
        }
      });

  /// Marker searches: one row per specimen (records grouped by voucher,
  /// sample code or haplotype), a column per marker with the record's
  /// accession and length; a box checks the specimen's records. Columns fit
  /// the names (the table scrolls sideways when needed).
  Widget _specimenTable(BuildContext context, List<String> genes, List<_SpecimenRow> all, List<_SpecimenRow> rows) {
    final l10n = context.l10n;
    final t = context.tokens;
    if (rows.isEmpty) return Center(child: Text(l10n.reviewNoMatch, style: TextStyle(color: t.textMuted)));

    String cellText(GenomeCandidate c) =>
        [c.accession, if (c.length != null) '${c.length} bp', if (!c.sources.contains('NCBI')) 'BOLD'].join(' · ');
    (String, Color) tag(_SpecimenRow r) => switch (r.specimen.link) {
          SpecimenLink.voucher => (l10n.specimenByVoucher, t.accent),
          SpecimenLink.sampleCode => (l10n.specimenBySampleCode, t.accent),
          SpecimenLink.haplotype => (l10n.specimenByHaplotype, SplaceTokens.warn),
          _ => r.identified ? (l10n.specimenSingle, t.textMuted) : (l10n.specimenNoId, SplaceTokens.warn),
        };

    final measure = TextMeasure(context);
    const pad = 28.0;
    final head = TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: t.textMuted);
    const species = TextStyle(fontSize: 13, fontStyle: FontStyle.italic, fontWeight: FontWeight.w700);
    const label = TextStyle(fontSize: 13, fontWeight: FontWeight.w700);
    const mono = TextStyle(fontFamily: monoFont, fontSize: 12);
    const tagText = TextStyle(fontSize: 12, fontWeight: FontWeight.w600);
    double fit(String title, double content) => math.max(content, measure.width(title, head)) + pad;
    final columns = ['', l10n.colSpecies, l10n.colSpecimen, l10n.colLinkedBy, ...genes, l10n.reviewColLocality];
    final minWidths = [
      48.0,
      fit(l10n.colSpecies, measure.widest(all.map((r) => r.species), species)),
      fit(l10n.colSpecimen, measure.widest(all.map((r) => r.label), label)),
      fit(l10n.colLinkedBy, measure.widest(all.map((r) => tag(r).$1), tagText) + 22),
      for (final g in genes) fit(g, measure.widest([for (final r in all) for (final c in r.of(g)) cellText(c)], mono)),
      math.min(320.0, fit(l10n.reviewColLocality, measure.widest(all.map((r) => r.locality ?? ''), const TextStyle(fontSize: 12.5)))),
    ];

    Widget box(bool? value, VoidCallback? onTap) => SmallSwitch(value: value, onChanged: onTap == null ? null : (_) => onTap());
    void toggle(_SpecimenRow r) => setState(() {
          final on = r.checked != true;
          for (final c in r.members) {
            c.selected = on;
          }
        });
    final allOn = rows.every((r) => r.checked == true);
    final allOff = rows.every((r) => r.checked == false);

    return RecordsTable(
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
              allOn ? true : (allOff ? false : null),
              () => setState(() {
                for (final r in rows) {
                  for (final c in r.members) {
                    c.selected = !allOn;
                  }
                }
              }),
            ),
          ),
        ),
        for (var i = 1; i < columns.length; i++) null,
      ],
      rowCount: rows.length,
      rowHeight: 44,
      // One colour for every row: the box says what is checked.
      rowColor: (_) => t.surface,
      // Shared only: the markers each specimen has in one colour, the ones
      // it lacks (—) in another, so the gaps stand out.
      cellColor: _sharedOnly
          ? (i, col) {
              if (col < 4 || col - 4 >= genes.length) return null;
              return rows[i].of(genes[col - 4]).isEmpty ? _missingCell : _presentCell;
            }
          : null,
      onRowTap: (i) => toggle(rows[i]),
      cellBuilder: (context, i, col) {
        final r = rows[i];
        switch (col) {
          case 0:
            return Align(alignment: Alignment.centerLeft, child: box(r.checked, () => toggle(r)));
          case 1:
            return Text(r.species, style: species);
          case 2:
            return SplaceTooltip(
              message: [
                for (final c in r.members)
                  '${c.accession}: ${c.ids.isEmpty ? l10n.specimenNoIdLong : c.ids.describe(voucherWord: l10n.specimenVoucher, sampleWord: l10n.specimenSampleCode, haplotypeWord: l10n.specimenHaplotype)}',
              ].join('\n'),
              child: Text(r.label, style: label),
            );
          case 3:
            final (text, color) = tag(r);
            return Row(children: [TagChip(text, color: color)]);
        }
        if (col - 4 < genes.length) {
          final recs = r.of(genes[col - 4]);
          if (recs.isEmpty) return Text('—', style: TextStyle(color: t.textFaint));
          if (recs.length > 1) {
            return SplaceTooltip(
              message: l10n.specimenSeveral(recs.map((c) => c.accession).join(', ')),
              child: Text(l10n.specimenNRecords('${recs.length}'), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: SplaceTokens.warn)),
            );
          }
          final c = recs.single;
          return SplaceTooltip(
            message: c.title,
            child: Text(cellText(c), style: mono.copyWith(color: c.unverified ? _unverifiedColor : (c.selected ? t.text : t.textMuted))),
          );
        }
        return SplaceTooltip(message: r.locality ?? '', child: Text(r.locality ?? '—', style: TextStyle(fontSize: 12.5, color: r.locality == null ? t.textFaint : t.textMuted)));
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final t = context.tokens;
    final search = widget.search;
    final all = widget.candidates;
    final selected = all.where((c) => c.selected).toList();
    final visible = all.where((c) => c.matches(_filter.text)).toList();
    final query = _filter.text;

    final markers = widget.markers;
    // Marker searches: one row per specimen, the markers in columns.
    final allById = {for (final c in all) c.id: c};
    final specimenRows = markers == null
        ? const <_SpecimenRow>[]
        : ([
            for (final s in candidateSpecimens(all)) _SpecimenRow(s, [for (final k in s.keys) allById[k]!], grouped: groupedSpecimen(s, allById)),
          ]..sort((a, b) {
            final sp = a.species.toLowerCase().compareTo(b.species.toLowerCase());
            if (sp != 0) return sp;
            if (a.grouped != b.grouped) return a.grouped ? -1 : 1;
            final m = {for (final c in b.members) ...c.markers}.length - {for (final c in a.members) ...c.markers}.length;
            return m != 0 ? m : a.label.compareTo(b.label);
          }));
    final visibleRows = [
      for (final r in specimenRows)
        if ((!_sharedOnly || r.grouped) && r.members.any((c) => c.matches(query))) r,
    ];
    final sharedCount = specimenRows.where((r) => r.grouped).length;
    final speciesCount = {for (final r in specimenRows) r.species.toLowerCase()}.length;
    final speciesNoGroup = {for (final r in specimenRows) r.species.toLowerCase()}.difference({
      for (final r in specimenRows)
        if (r.grouped) r.species.toLowerCase(),
    }).length;
    // Specimens of the selection and whether each has every marker.
    final byId = {for (final c in selected) c.id: c};
    final selectedSpecimens = markers == null
        ? null
        : [
            for (final s in candidateSpecimens(selected))
              (complete: markers.genes.every((g) => s.keys.any((k) => byId[k]!.markers.contains(g)))),
          ];
    final scope = markers != null
        ? [
            markers.taxon,
            markers.organelle == OrganelleType.cp ? l10n.organelleChloro : l10n.organelleMito,
            markers.genes.join(', '),
            if (markers.refseqOnly) 'RefSeq',
          ].join(' · ')
        : search == null
            ? ''
            : [
                search.taxon,
                search.organelle == Organelle.chloroplast ? l10n.organelleChloro : l10n.organelleMito,
                search.completeOnly ? l10n.scopeComplete : '${l10n.scopeComplete} + ${l10n.scopePartial}',
                if (search.refseqOnly) 'RefSeq',
              ].join(' · ');

    (String, Color, Color) badge(GenomeCandidate c) => switch (_kindOf(c)) {
          _Kind.unverified => (l10n.reviewUnverified, _unverifiedColor, _unverifiedColor),
          _Kind.complete => (l10n.reviewComplete, _completeColor, t.accent),
          _Kind.partial => (l10n.reviewPartial, _partialColor, _partialText),
          _Kind.other => (c.classification == GenomeClass.mixed ? l10n.reviewMixed : l10n.reviewUnknown, _otherColor, t.textMuted),
        };

    final body = TextStyle(fontSize: 13, color: t.text);

    return SplaceDialog(
      icon: FA.listCheck,
      // A marker search finds records, not genomes.
      title: widget.title ?? (markers != null ? l10n.reviewTitleRecords : l10n.reviewTitle),
      subtitle: widget.subtitle ?? (markers != null ? l10n.reviewFoundRecords('${all.length}', scope) : l10n.reviewFound('${all.length}', scope)),
      size: DialogSize.full,
      scroll: false,
      footerLeading: Text(l10n.reviewSelectedOf('${selected.length}', '${all.length}'), style: TextStyle(fontSize: 13, color: t.textMuted)),
      actions: [
        DialogCancelButton(onPressed: () => Navigator.pop(context)),
        FilledButton(
          onPressed: selected.isEmpty ? null : () => Navigator.pop(context, selected),
          child: Text(l10n.reviewImportN('${selected.length}')),
        ),
      ],
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        // Summary: what the search returned and what will be imported.
        Container(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
          decoration: BoxDecoration(color: t.surface2, borderRadius: BorderRadius.circular(12), border: Border.all(color: t.border)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _StackedBar(label: '${l10n.reviewTotal} (${all.length})', genomes: all),
            const SizedBox(height: 10),
            _StackedBar(label: '${l10n.reviewSelected} (${selected.length})', genomes: selected),
            if (markers != null) ...[
              const SizedBox(height: 10),
              // Records and species per marker, found and selected; the
              // specimens they come from.
              Wrap(spacing: 8, runSpacing: 6, children: [
                if (speciesNoGroup > 0)
                  SplaceTooltip(
                    message: l10n.reviewSpeciesNoGroupInfo,
                    child: TagChip(l10n.reviewSpeciesNoGroup('$speciesNoGroup'), icon: FA.triangleExclamation, color: SplaceTokens.warn),
                  ),
                if (selectedSpecimens != null)
                  SplaceTooltip(
                    message: l10n.reviewSpecimensInfo,
                    child: TagChip(
                      l10n.reviewSpecimens('${selectedSpecimens.length}', '${selectedSpecimens.where((s) => s.complete).length}', '${markers.genes.length}'),
                      icon: FA.vial,
                      color: SplaceTokens.success,
                    ),
                  ),
                for (final g in markers.genes)
                  TagChip(
                    l10n.reviewMarkerCount(
                      g,
                      '${selected.where((c) => c.markers.contains(g)).length}',
                      '${all.where((c) => c.markers.contains(g)).length}',
                      '${{for (final c in selected.where((c) => c.markers.contains(g))) c.species}.length}',
                    ),
                    color: t.accent,
                  ),
              ]),
            ],
            const SizedBox(height: 10),
            Divider(height: 1, color: t.border),
            const SizedBox(height: 10),
            Wrap(alignment: WrapAlignment.center, spacing: 24, runSpacing: 6, children: [
              for (final (kind, label, color) in [
                (_Kind.complete, l10n.reviewComplete, _completeColor),
                (_Kind.partial, l10n.reviewPartial, _partialColor),
                (_Kind.unverified, l10n.reviewUnverified, _unverifiedColor),
                (_Kind.other, l10n.reviewUnknown, _otherColor),
              ])
                if (all.any((c) => _kindOf(c) == kind))
                  Row(mainAxisSize: MainAxisSize.min, children: [
                    Container(width: 12, height: 12, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(2))),
                    const SizedBox(width: 8),
                    Text('$label  ', style: TextStyle(fontSize: 13, color: t.textMuted)),
                    Text('${all.where((c) => _kindOf(c) == kind).length}', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: t.text)),
                  ]),
            ]),
          ]),
        ),
        const SizedBox(height: 14),
        // The search on its own line; the selection shortcuts below it.
        SmallInput(
          controller: _filter,
          hint: l10n.reviewSearch,
          icon: FA.magnifyingGlass,
          info: l10n.reviewSearchInfo,
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 10),
        Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
          Kicker(l10n.reviewSelectMenu, size: 11),
          if (markers != null) ...[
            _selectButton(l10n.reviewOnlyGrouped, l10n.reviewOnlyGroupedInfo, () => setState(() => selectGroupedSpecimens(all))),
            _selectButton(l10n.reviewOnePerSpecies, l10n.reviewOnePerSpeciesInfo, () => setState(() => selectOnePerSpecies(all))),
          ],
          _selectButton(l10n.reviewSelectAll, null, () => _select((_) => true)),
          _selectButton(l10n.reviewSelectNone, null, () => _select((_) => false)),
          if (all.any((c) => c.unverified)) _selectButton(l10n.reviewDisableUnverified, null, () => _select((c) => c.selected && !c.unverified)),
          if (all.any((c) => c.classification == GenomeClass.complete))
            _selectButton(l10n.reviewOnlyComplete, null, () => _select((c) => c.classification == GenomeClass.complete && !c.unverified)),
          if (all.any((c) => c.classification == GenomeClass.partial))
            _selectButton(l10n.reviewOnlyPartial, null, () => _select((c) => c.classification == GenomeClass.partial && !c.unverified)),
        ]),
        if (query.trim().isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(l10n.reviewShowing('${visible.length}', '${all.length}'), style: TextStyle(fontSize: 12, color: t.textMuted)),
        ],
        if (_noGroups) ...[
          const SizedBox(height: 10),
          TonePanel(tone: PanelTone.warn, child: Text(l10n.reviewNoGroups, style: const TextStyle(fontSize: 13))),
        ],
        // A search cut at the limit misses records: said before importing.
        if (widget.truncated.isNotEmpty) ...[
          const SizedBox(height: 10),
          TonePanel(
            tone: PanelTone.warn,
            child: Text(
              l10n.reviewTruncated(
                widget.truncated.entries.map((e) => l10n.reviewTruncatedMarker(e.key, '${all.where((c) => c.markers.contains(e.key)).length}', '${e.value}')).join('; '),
              ),
              style: const TextStyle(fontSize: 13),
            ),
          ),
        ],
        const SizedBox(height: 12),
        if (markers != null) ...[
          // Specimens or species; only the shared ones.
          Row(children: [
            Seg<bool>(
              value: _bySpecies,
              options: [(false, l10n.reviewViewSpecimens('${specimenRows.length}')), (true, l10n.reviewViewSpecies('$speciesCount'))],
              onChanged: (v) => setState(() => _bySpecies = v),
            ),
            const SizedBox(width: 12),
            SplaceTooltip(
              message: l10n.reviewSharedOnlyInfo,
              child: ChipButton(
                label: l10n.reviewSharedOnly('$sharedCount'),
                icon: FA.filter,
                style: _sharedOnly ? ChipButtonStyle.accent : ChipButtonStyle.neutral,
                onPressed: () => setState(() => _sharedOnly = !_sharedOnly),
              ),
            ),
            if (_bySpecies) ...[
              const SizedBox(width: 12),
              Expanded(child: Text(l10n.reviewSpeciesTap, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: t.textMuted))),
            ],
          ]),
          const SizedBox(height: 10),
          Expanded(
            child: _bySpecies
                ? _speciesTable(context, markers.genes, specimenRows, visibleRows)
                : _specimenTable(context, markers.genes, specimenRows, visibleRows),
          ),
        ]
        else
        Expanded(
          child: visible.isEmpty
              ? Center(child: Text(l10n.reviewNoMatch, style: TextStyle(color: t.textMuted)))
              : RecordsTable(
                  fill: true,
                  columns: [
                    l10n.reviewColImport,
                    l10n.reviewColAccession,
                    l10n.reviewColDescription,
                    if (markers != null) l10n.reviewColMarkers else l10n.reviewColLength,
                    l10n.reviewColScope,
                  ],
                  flex: markers != null ? const [2, 3, 10, 4, 3] : const [2, 3, 12, 2, 3],
                  rowCount: visible.length,
                  rowHeight: 52,
                  rowColor: (r) => visible[r].unverified
                      ? _unverifiedColor.withValues(alpha: 0.05)
                      // Left out: red.
                      : (visible[r].selected ? null : SplaceTokens.danger.withValues(alpha: 0.07)),
                  onRowTap: (r) => setState(() => visible[r].selected = !visible[r].selected),
                  cellBuilder: (context, r, column) {
                    final c = visible[r];
                    // The markers column sits before the scope.
                    if (markers != null && column == 3) {
                      return Align(
                        alignment: Alignment.centerLeft,
                        child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(
                            [c.markers.join(', '), if (c.length != null) '${c.length} bp'].join(' · '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: t.accentText),
                          ),
                          // Where it was found (NCBI, BOLD or both), with the
                          // BOLD country and BIN.
                          SplaceTooltip(
                            message: [
                              if (!c.ids.isEmpty)
                                c.ids.describe(voucherWord: l10n.specimenVoucher, sampleWord: l10n.specimenSampleCode, haplotypeWord: l10n.specimenHaplotype),
                              if (c.boldId != null) 'BOLD ${c.boldId}',
                              if (c.bin != null) 'BIN ${c.bin}',
                              if (c.country != null) c.country!,
                              if (c.genbank != null) 'GenBank ${c.genbank}',
                            ].join(' · '),
                            child: Text(
                              [c.sources.join(' + '), ?c.ids.label, ?c.country].join(' · '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 11.5, color: c.sources.contains('BOLD') ? SplaceRed.c700 : t.textMuted, fontWeight: FontWeight.w600),
                            ),
                          ),
                        ]),
                      );
                    }
                    if (markers == null && column == 3) {
                      return Text(c.length == null ? '—' : '${c.length} bp', style: TextStyle(fontFamily: monoFont, fontSize: 12.5, color: t.textMuted));
                    }
                    final col = column == 4 ? 3 : column;
                    final (organism, rest) = _split(c);
                    final (label, dot, fg) = badge(c);
                    return switch (col) {
                      0 => Align(
                          alignment: Alignment.centerLeft,
                          child: SizedBox(
                            height: 26,
                            child: FittedBox(child: Switch(value: c.selected, onChanged: (v) => setState(() => c.selected = v))),
                          ),
                        ),
                      1 => HighlightText(c.accession, query, style: body),
                      2 => Align(
                          alignment: Alignment.centerLeft,
                          child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Row(children: [
                              Flexible(child: HighlightText(organism, query, style: body.copyWith(fontStyle: FontStyle.italic, fontWeight: FontWeight.w700))),
                              // An old name kept in the title (NCBI updates only the organism).
                              if (c.filedAs != null)
                                Flexible(
                                  child: Text.rich(
                                    TextSpan(style: body.copyWith(fontSize: 11.5, color: t.textMuted), children: [
                                      TextSpan(text: '  ${context.l10n.reviewFiledAs} '),
                                      TextSpan(text: c.filedAs, style: const TextStyle(fontStyle: FontStyle.italic)),
                                    ]),
                                    overflow: TextOverflow.ellipsis,
                                    maxLines: 1,
                                  ),
                                ),
                            ]),
                            HighlightText(
                              rest,
                              query,
                              style: body.copyWith(
                                color: c.unverified ? _unverifiedColor : t.textMuted,
                                fontWeight: c.unverified ? FontWeight.w600 : FontWeight.w400,
                              ),
                            ),
                          ]),
                        ),
                      _ => Align(
                          alignment: Alignment.centerLeft,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                            decoration: BoxDecoration(
                              color: dot.withValues(alpha: _kindOf(c) == _Kind.partial ? 0.45 : 0.12),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: fg)),
                          ),
                        ),
                    };
                  },
                ),
        ),
      ]),
    );
  }
}

/// `.taxonomy-stacked-bar`: share of complete, partial, UNVERIFIED and
/// other genomes in [genomes], with the percentages written inside.
class _StackedBar extends StatelessWidget {
  const _StackedBar({required this.label, required this.genomes});
  final String label;
  final List<GenomeCandidate> genomes;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final total = genomes.length;
    final parts = [
      for (final (kind, color, fg) in [
        (_Kind.complete, _completeColor, Colors.white),
        (_Kind.partial, _partialColor, _partialText),
        (_Kind.unverified, _unverifiedColor, Colors.white),
        (_Kind.other, _otherColor, Colors.white),
      ])
        (genomes.where((c) => _kindOf(c) == kind).length, color, fg),
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Kicker(label, size: 11),
      const SizedBox(height: 5),
      ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: Container(
          height: 28,
          color: t.surface3,
          child: total == 0
              ? null
              : Row(children: [
                  for (final (n, color, fg) in parts)
                    if (n > 0)
                      Expanded(
                        flex: n,
                        child: Container(
                          color: color,
                          alignment: Alignment.center,
                          child: n / total >= 0.06
                              ? Text('${(100 * n / total).round()}%  ($n)',
                                  maxLines: 1, overflow: TextOverflow.clip, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: fg))
                              : null,
                        ),
                      ),
                ]),
        ),
      ),
    ]);
  }
}

/// Organism and the rest of the NCBI title, without the "UNVERIFIED:"
/// prefix (the classification column shows it).
(String, String) _split(GenomeCandidate c) {
  final desc = c.description.replaceFirst(RegExp(r'^UNVERIFIED:\s*', caseSensitive: false), '');
  final organism = c.species.isNotEmpty ? c.species : desc.split(RegExp(r'\s+')).take(2).join(' ').replaceAll(RegExp(r'[,;:.]+$'), '');
  final rest = desc.startsWith(organism) ? desc.substring(organism.length).replaceFirst(RegExp(r'^[\s,;:]+'), '') : desc;
  return (organism, rest.isEmpty ? c.title : rest);
}
