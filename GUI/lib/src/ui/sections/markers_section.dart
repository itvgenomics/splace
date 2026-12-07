import 'dart:async';
import 'dart:math' as math;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/material.dart';

import '../../core/genbank.dart';
import '../../core/genbank_markers.dart';
import '../../core/locus_organizer.dart';
import '../../core/marker_diagnostics.dart';
import '../../state/project_controller.dart';
import '../common.dart';
import '../fa.dart';
import '../theme.dart';
import '../widgets/dialogs.dart';
import '../widgets/gene_heatmap.dart';
import '../widgets/kit.dart';
import '../widgets/splace_tooltip.dart';

/// Step 4 — Select Markers (GenBank genes and FASTA loci), followed by the
/// Gene Presence and Marker Length heatmaps.
class MarkersSection extends StatelessWidget {
  const MarkersSection({super.key, required this.active});
  final bool active;

  @override
  Widget build(BuildContext context) {
    final c = ProjectScope.of(context);
    final l10n = context.l10n;
    final t = context.tokens;
    final markers = c.markers;
    final n = c.totalSamples;
    final selected = c.activeMarkers;
    final samples = c.samples;
    final org = c.organized;
    final hasGb = c.records.isNotEmpty && c.featureTypes.isNotEmpty;
    // The colours run from the fewest samples a marker has to the most.
    final counts = [for (final m in markers.values) m.samples];
    final lo = counts.isEmpty ? 1 : counts.reduce(math.min), hi = counts.isEmpty ? 1 : counts.reduce(math.max);

    // Missing samples per selected marker.
    final missing = <String, List<SampleRef>>{};
    for (final name in selected) {
      final m = markers[name]!;
      final absent = [
        for (final s in samples)
          if (!m.lengths.containsKey(s.key)) s,
      ];
      if (absent.isNotEmpty) missing[name] = absent;
    }
    // GenBank duplicates (CDS/rRNA with more than one copy in a genome).
    final gbDup = c.gbDuplicates;
    final faDup = <String, List<DuplicateGroup>>{};
    for (final d in org?.duplicates ?? const <DuplicateGroup>[]) {
      if (selected.contains(d.locus)) (faDup[d.locus] ??= []).add(d);
    }

    final data = HeatmapData(
      rows: [for (final s in samples) s.label],
      rowItalic: [for (final s in samples) s.italic],
      rowDetail: [for (final s in samples) s.detail],
      cols: markers.keys.toList(),
      values: [
        for (final s in samples)
          [
            for (final m in markers.values)
              () {
                final l = m.lengths[s.key];
                return l == null || l.isEmpty ? null : l.reduce(math.max);
              }(),
          ],
      ],
      colActive: [for (final m in markers.keys) selected.contains(m)],
    );
    final colIndex = {for (final (i, m) in data.cols.indexed) m: i};
    final selectedData = HeatmapData(
      rows: data.rows,
      rowItalic: data.rowItalic,
      rowDetail: data.rowDetail,
      cols: selected,
      values: [
        for (var r = 0; r < samples.length; r++) [for (final m in selected) data.values[r][colIndex[m]!]],
      ],
      colActive: [for (final _ in selected) true],
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Part of step 3: its own card, lettered after the feature types.
        SubAnchor(
          id: step3Sub(c, 'markers'),
          child: SubPanel(
            badge: step3Sub(c, 'markers'),
            title: l10n.subChooseMarkers,
            count: selected.length,
            actions: [
              SplaceTooltip(
                message: l10n.tooltipAll,
                child: ChipButton(label: l10n.selectAll, onPressed: c.selectAllMarkers),
              ),
              SplaceTooltip(
                message: l10n.tooltipNone,
                child: ChipButton(label: l10n.selectNone, onPressed: c.selectNoMarkers),
              ),
              SplaceTooltip(
                message: l10n.tooltipShared,
                child: ChipButton(label: l10n.sharedOnly, style: ChipButtonStyle.soft, onPressed: c.selectSharedMarkers),
              ),
              if (hasGb)
                SplaceTooltip(
                  message: l10n.tooltipDefault,
                  child: ChipButton(label: l10n.defaultPhylogeny, style: ChipButtonStyle.accent, onPressed: c.selectDefaultMarkers),
                ),
            ],
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // What each button above does is in its tooltip.
                if (markers.isEmpty)
                  Text(
                    l10n.noMarkers,
                    style: TextStyle(fontStyle: FontStyle.italic, color: t.textFaint),
                  )
                else ...[
                  // The colour scale of the cards, and on it the minimum of
                  // samples per marker: those below it are turned off.
                  // When every marker is in as many samples (complete
                  // genomes), the scale starts at 1, so it is still there.
                  if (n > 1 && hi > 1) ...[
                    _CoverageFilter(total: n, lo: lo < hi ? lo : 1, hi: hi, markers: markers.values.toList()),
                    const SizedBox(height: 12),
                  ],
                  AutoGrid(
                    minItemWidth: 230,
                    spacing: 8,
                    children: [
                      for (final m in markers.values)
                        // Turned off by the minimum of 3b: fainter than one the user
                        // turned off.
                        Opacity(
                          opacity: m.samples < c.markerMinSamples ? 0.4 : 1,
                          child: SplaceTooltip(
                            message: [
                              _tooltip(context, m, n, org),
                              if (c.belowMinimum(m.name)) l10n.markerBelowMinimumTip('${c.markerMinSamples}'),
                            ].join('\n\n'),
                            child: MarkerChip(
                              name: m.name,
                              active: selected.contains(m.name),
                              count: '${m.samples}/$n',
                              meta: m.meanLength > 0 ? '~${m.meanLength.round()} bp' : null,
                              coverage: n == 0 ? null : (hi > lo ? (m.samples - lo) / (hi - lo) : 1.0),
                              // Below the minimum of the scale: locked off.
                              enabled: !c.belowMinimum(m.name),
                              onChanged: (v) => c.toggleMarker(m.name, v),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
                if (missing.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  _FoldPanel(
                    color: SplacePalette.red900,
                    title: l10n.missingTitle,
                    icon: FA.circleExclamation,
                    summary: l10n.missingSummary('${missing.length}'),
                    child: () => _MissingPanel(missing: missing, selected: selected.length, samples: samples),
                  ),
                ],
                if (gbDup.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  _FoldPanel(
                    color: SplacePalette.blue900,
                    initiallyOpen: c.duplicatesBlocked,
                    action: () {
                      final pending = _pendingSuggestions(c, gbDup);
                      final chosen = [
                        for (final e in gbDup.entries)
                          for (final (ri, _) in e.value)
                            if (c.duplicateChoices.containsKey(duplicateChoiceKey(c.records[ri], e.key))) (c.records[ri], e.key),
                      ];
                      // A click on these must not fold the card.
                      return GestureDetector(
                        onTap: () {},
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            // Start over: untick every copy and choose again.
                            if (chosen.isNotEmpty) ...[
                              SplaceTooltip(
                                message: l10n.dupReviewAgainInfo,
                                child: ChipButton(
                                  label: l10n.dupReviewAgain,
                                  icon: FA.rotateLeft,
                                  keepIcon: true,
                                  style: ChipButtonStyle.soft,
                                  onPressed: () async {
                                    final ok = await confirmDialog(
                                      context,
                                      title: l10n.dupReviewAgainTitle,
                                      body: l10n.dupReviewAgainBody('${chosen.length}'),
                                      confirm: l10n.dupReviewAgain,
                                    );
                                    if (ok) c.clearDuplicateChoices(chosen);
                                  },
                                ),
                              ),
                              const SizedBox(width: 8),
                            ],
                            if (pending.isEmpty)
                              TagChip(l10n.dupAllSuggested, icon: FA.check)
                            else
                              ChipButton(
                                label: l10n.dupApplyAll,
                                icon: FA.wandMagicSparkles,
                                style: ChipButtonStyle.accent,
                                onPressed: () => c.setDuplicateChoices(pending),
                              ),
                          ],
                        ),
                      );
                    }(),
                    title: l10n.duplicatesTitle,
                    icon: FA.clone,
                    summary: l10n.dupSummary('${gbDup.length}', '${gbDup.values.expand((l) => l).map((e) => e.$1).toSet().length}'),
                    child: () => _GbDuplicatePanel(dup: gbDup),
                  ),
                ],
                if (faDup.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  _FoldPanel(
                    color: SplacePalette.blue900,
                    title: '${l10n.duplicatesTitle} (FASTA)',
                    icon: FA.clone,
                    summary: l10n.dupFastaSummary('${faDup.length}', '${faDup.values.fold<int>(0, (a, l) => a + l.length)}'),
                    child: () => Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _Note(l10n.dupFastaHelp),
                        const SizedBox(height: 8),
                        const _HowToChoose(),
                        const SizedBox(height: 14),
                        for (final e in faDup.entries.take(30)) _DuplicateBlock(locus: e.key, groups: e.value),
                        if (faDup.length > 30) Text(l10n.andMore('${faDup.length - 30}')),
                      ],
                    ),
                  ),
                ],
                if (org != null && org.unassigned.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  TonePanel(
                    tone: PanelTone.danger,
                    title: '${l10n.unassignedTitle} (${org.unassigned.length})',
                    icon: FA.triangleExclamation,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final u in org.unassigned.take(20))
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 2),
                            child: Text.rich(
                              TextSpan(
                                children: [
                                  TextSpan(
                                    text: u.header,
                                    style: const TextStyle(fontFamily: monoFont, fontSize: 12),
                                  ),
                                  TextSpan(
                                    text:
                                        '  · ${u.sourceFile} · ${[if (u.missingSample) l10n.missingSample, if (u.missingLocus) l10n.missingLocus].join(', ')}',
                                  ),
                                ],
                              ),
                            ),
                          ),
                        if (org.unassigned.length > 20) Text(l10n.andMore('${org.unassigned.length - 20}')),
                      ],
                    ),
                  ),
                ],
                if (org != null) ...[
                  const SizedBox(height: 18),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: OutlinedButton(
                      onPressed: () async {
                        final dir = await getDirectoryPath();
                        if (dir != null) await c.exportLoci(targetDir: dir);
                      },
                      child: Text(l10n.exportLoci),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        // The presence heatmap once a marker is chosen.
        if (selected.isNotEmpty)
          _HeatmapPanel(
            badge: step3Sub(c, 'presence'),
            icon: FA.tableCells,
            title: l10n.heatmapTitle,
            summary: l10n.heatmapSummary('${markers.length}', '$n'),
            legend: [
              _Legend(color: GeneHeatmap.absent, label: l10n.heatmapAbsent),
              _Legend(color: GeneHeatmap.present, label: l10n.heatmapPresent),
            ],
            heatmap: () => GeneHeatmap(data: data, onToggleColumn: c.toggleMarker, hint: l10n.heatmapHoverHint),
          ),
        if (selected.isNotEmpty)
          _HeatmapPanel(
            badge: step3Sub(c, 'length'),
            icon: FA.chartLine,
            title: l10n.lengthHeatmapTitle,
            summary: l10n.lengthHeatmapBody,
            legend: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('min', style: TextStyle(fontSize: 12, color: t.textMuted)),
                  const SizedBox(width: 6),
                  Container(
                    width: 90,
                    height: 10,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(5),
                      gradient: const LinearGradient(colors: GeneHeatmap.lengthStops),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text('max', style: TextStyle(fontSize: 12, color: t.textMuted)),
                ],
              ),
            ],
            heatmap: () => GeneHeatmap(data: selectedData, mode: HeatmapMode.length, hint: l10n.heatmapHoverHint),
          ),
      ],
    );
  }

  static String _tooltip(BuildContext context, MarkerSummary m, int n, OrganizerResult? org) {
    final l10n = context.l10n;
    final lengths = m.allLengths.toList();
    final aliases = org?.locusAliases[m.name];
    return [
      m.name,
      '${l10n.featureLabel}: ${m.sources.join(', ')}',
      '${l10n.recordsLabel}: ${m.samples}/$n',
      if (m.duplicated > 0) l10n.duplicatedIn('${m.duplicated}'),
      if (lengths.isNotEmpty) 'Avg ${m.meanLength.round()} bp · Min ${lengths.reduce(math.min)} bp · Max ${lengths.reduce(math.max)} bp',
      if (aliases != null && aliases.length > 1) aliases.join(', '),
    ].join('\n');
  }
}

class _Legend extends StatelessWidget {
  const _Legend({required this.color, required this.label});
  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(
        label,
        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: context.tokens.textMuted),
      ),
      const SizedBox(width: 6),
      Container(
        width: 14,
        height: 14,
        decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(3)),
      ),
    ],
  );
}

/// Short label and explanation of why a marker is missing.
(String, String) _reasonText(BuildContext context, MissingCause cause, String gene) {
  final l10n = context.l10n;
  final d = cause.detail ?? '';
  return switch (cause.reason) {
    MissingReason.typeNotSelected => (l10n.missTypeNotSelected(d), l10n.missTypeNotSelectedInfo(gene, d)),
    MissingReason.geneFeatureOnly => (l10n.missGeneOnly, l10n.missGeneOnlyInfo(gene, d)),
    MissingReason.noAnnotation => (l10n.missNoAnnotation(d), l10n.missNoAnnotationInfo(d)),
    MissingReason.unknownName => (l10n.missUnknownName, l10n.missUnknownNameInfo(d, gene)),
    MissingReason.partialGenome => (l10n.missPartial, l10n.missPartialInfo(d.split('|').first, d.split('|').last, gene)),
    MissingReason.notAnnotated => (l10n.missNotAnnotated, l10n.missNotAnnotatedInfo(gene)),
    MissingReason.notInFiles => (l10n.missNotInFiles, l10n.missNotInFilesInfo(gene)),
    MissingReason.removed => (l10n.missRemoved, l10n.missRemovedInfo(gene)),
  };
}

/// Reasons the user can fix in SPLACE (warn colour) vs. data gaps (muted).
bool _fixable(MissingReason r) =>
    r == MissingReason.typeNotSelected || r == MissingReason.unknownName || r == MissingReason.geneFeatureOnly || r == MissingReason.removed;

/// A small tag with the reason a marker is missing, explained on hover.
class _ReasonTag extends StatelessWidget {
  const _ReasonTag({required this.cause, required this.gene, this.prefix});
  final MissingCause cause;
  final String gene;
  final String? prefix;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final (label, info) = _reasonText(context, cause, gene);
    final color = _fixable(cause.reason) ? SplaceTokens.warn : t.textMuted;
    return SplaceTooltip(
      message: info,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: color.withValues(alpha: 0.35)),
        ),
        child: Text(
          prefix == null ? label : '$prefix · $label',
          style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: color),
        ),
      ),
    );
  }
}

/// Missing markers: counts, what happens in the supermatrix, and the gaps
/// listed by marker or by sample, each with its likely reason and a button
/// to take the sample out of the project.
class _MissingPanel extends StatefulWidget {
  const _MissingPanel({required this.missing, required this.selected, required this.samples});
  final Map<String, List<SampleRef>> missing;
  final int selected;
  final List<SampleRef> samples;

  @override
  State<_MissingPanel> createState() => _MissingPanelState();
}

class _MissingPanelState extends State<_MissingPanel> {
  /// The user's view; by default by sample when a few samples lack many
  /// markers (one partial genome would fill every marker's list).
  bool? _view;

  @override
  Widget build(BuildContext context) {
    final c = ProjectScope.of(context);
    final l10n = context.l10n;
    final t = context.tokens;
    final n = widget.samples.length;
    // sample key → missing markers.
    final bySample = <String, List<String>>{};
    for (final e in widget.missing.entries) {
      for (final s in e.value) {
        (bySample[s.key] ??= []).add(e.key);
      }
    }
    final causes = {
      for (final e in widget.missing.entries)
        for (final s in e.value) '${e.key}|${s.key}': c.missingCause(e.key, s),
    };
    final fixable = causes.values.where((x) => _fixable(x.reason)).length;
    final refs = {for (final s in widget.samples) s.key: s};
    // By marker unless the user switches.
    final bySampleView = _view ?? false;
    // The range of the 3b scale (its colours).
    final counts = [for (final m in c.markers.values) m.samples];
    final lo = counts.isEmpty ? 0 : counts.reduce(math.min), hi = counts.isEmpty ? 0 : counts.reduce(math.max);

    // The sample as in the rows of duplicated genes: its name, its
    // accession or file under it.
    Widget sampleName(SampleRef s) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          s.label.replaceAll('_', ' '),
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, fontStyle: s.italic ? FontStyle.italic : FontStyle.normal, color: t.text),
        ),
        if (s.detail != null) ...[
          const SizedBox(height: 2),
          Text(
            s.detail!,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12, color: t.textMuted),
          ),
        ],
      ],
    );

    // How many have it: a short bar and the count, in the 3b colours
    // ([tint]: the place on the scale of the cards, from the fewest samples
    // a marker has to the most).
    Widget coverage(int present, int total, String tip, {double? tint}) {
      final f = total == 0 ? 0.0 : present / total;
      final color = MarkerChip.coverageColor(tint ?? f);
      return SplaceTooltip(
        message: tip,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 56,
              height: 6,
              alignment: Alignment.centerLeft,
              decoration: BoxDecoration(color: t.surface3, borderRadius: BorderRadius.circular(3)),
              child: FractionallySizedBox(
                widthFactor: f,
                child: Container(
                  decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(3)),
                ),
              ),
            ),
            const SizedBox(width: 6),
            Text(
              '$present/$total',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color.lerp(color, const Color(0xFF000000), 0.3)),
            ),
          ],
        ),
      );
    }

    // Takes every piece of data of the sample out of the project.
    Future<void> remove(SampleRef s) async {
      final name = s.label.replaceAll('_', ' ');
      final ok = await confirmDialog(
        context,
        title: l10n.missRemoveSampleTitle,
        body: l10n.missRemoveSampleBody(name),
        confirm: l10n.missRemoveSample,
        italic: s.italic ? [name] : const [],
      );
      if (ok) await c.removeSample(s);
    }

    Widget removeButton(SampleRef s) => SplaceTooltip(
      message: l10n.missRemoveSampleInfo,
      child: _GhostDanger(label: l10n.missRemoveSample, onPressed: c.busy ? null : () => remove(s)),
    );

    // A card with a grey head and lines between the rows, as the cards of
    // the duplicated genes.
    Widget card(List<Widget> rows, {Widget? head}) => Container(
      margin: const EdgeInsets.only(bottom: 12),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: t.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: t.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (head != null) Container(color: t.surface2, padding: const EdgeInsets.fromLTRB(16, 12, 12, 12), child: head),
          for (var i = 0; i < rows.length; i++) ...[if (i > 0 || head != null) Divider(height: 1, thickness: 1, color: t.borderSoft), rows[i]],
        ],
      ),
    );

    Widget more(int k) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Text(l10n.andMore('$k'), style: TextStyle(fontSize: 12.5, color: t.textMuted)),
    );

    final byMarker = [
      for (final e in widget.missing.entries.take(40))
        card(
          head: Row(
            children: [
              const Icon(FA.circleExclamation, size: 13, color: SplacePalette.red900),
              const SizedBox(width: 8),
              Text(
                e.key,
                style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15, color: t.text),
              ),
              const SizedBox(width: 14),
              coverage(n - e.value.length, n, l10n.missCoverageMarkerTip, tint: hi > lo ? ((n - e.value.length) - lo) / (hi - lo) : 1.0),
              const SizedBox(width: 12),
              Expanded(
                child: Text(l10n.missPresentIn('${n - e.value.length}', '$n', '${e.value.length}'), style: TextStyle(fontSize: 13, color: t.textMuted)),
              ),
              // The other way out: leave the marker out (the samples stay).
              SplaceTooltip(
                message: l10n.missDeselectMarkerInfo(e.key),
                child: ChipButton(label: l10n.missDeselectMarker, icon: FA.circleMinus, onPressed: () => c.toggleMarker(e.key, false)),
              ),
            ],
          ),
          [
            for (final s in e.value.take(30))
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
                child: Row(
                  children: [
                    SizedBox(width: 260, child: sampleName(s)),
                    // Why it is missing, in the middle of the row.
                    Expanded(
                      child: Center(
                        child: _ReasonTag(cause: causes['${e.key}|${s.key}']!, gene: e.key),
                      ),
                    ),
                    const SizedBox(width: 12),
                    removeButton(s),
                  ],
                ),
              ),
            if (e.value.length > 30) more(e.value.length - 30),
          ],
        ),
      if (widget.missing.length > 40) more(widget.missing.length - 40),
    ];

    final sampleRows = bySample.entries.toList()..sort((a, b) => b.value.length.compareTo(a.value.length));
    final sampleList = [
      card([
        for (final e in sampleRows.take(60))
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
            child: Row(
              children: [
                SizedBox(
                  width: 260,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      sampleName(refs[e.key]!),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          coverage(widget.selected - e.value.length, widget.selected, l10n.missCoverageSampleTip),
                          const SizedBox(width: 10),
                          Flexible(
                            child: Text(
                              l10n.missSampleCount('${e.value.length}', '${widget.selected}'),
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 12, color: e.value.length * 2 > widget.selected ? SplaceTokens.warn : t.textMuted),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [for (final g in e.value) _ReasonTag(cause: causes['$g|${e.key}']!, gene: g, prefix: g)],
                  ),
                ),
                const SizedBox(width: 12),
                removeButton(refs[e.key]!),
              ],
            ),
          ),
        if (sampleRows.length > 60) more(sampleRows.length - 60),
      ]),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            _Stat(value: '${widget.missing.length}', total: '/ ${widget.selected}', label: l10n.missStatMarkers, color: SplaceTokens.warn),
            _Stat(value: '${bySample.length}', total: '/ $n', label: l10n.missStatSamples),
            if (fixable > 0) _Stat(value: '$fixable', label: l10n.missStatFixable, color: SplaceTokens.warn),
          ],
        ),
        const SizedBox(height: 12),
        _Note(l10n.missMatrixNote),
        if (fixable > 0) ...[const SizedBox(height: 6), _Note(l10n.missFixableNote('$fixable'), color: SplaceTokens.warn)],
        const SizedBox(height: 10),
        // What to do with a gap, always shown (as in the duplicated genes).
        _Guide(
          title: l10n.missGuideTitle,
          items: [
            (l10n.missGuideKeep, l10n.missGuideKeepInfo),
            (l10n.missDeselectMarker, l10n.missGuideMarkerInfo),
            (l10n.missRemoveSample, l10n.missGuideSampleInfo),
          ],
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            Seg<bool>(value: bySampleView, options: [(false, l10n.missByMarker), (true, l10n.missBySample)], onChanged: (v) => setState(() => _view = v)),
            const SizedBox(width: 12),
            Expanded(
              child: Text(l10n.missHoverHint, style: TextStyle(fontSize: 12.5, color: t.textMuted)),
            ),
          ],
        ),
        const SizedBox(height: 12),
        ...(bySampleView ? sampleList : byMarker),
      ],
    );
  }
}

/// A grey box with a title and term → explanation lines (how to decide).
class _Guide extends StatelessWidget {
  const _Guide({required this.title, required this.items});
  final String title;
  final List<(String, String)> items;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(color: t.surface2, borderRadius: BorderRadius.circular(10)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(FA.circleQuestion, size: 13, color: t.accentText),
              const SizedBox(width: 8),
              Text(
                title,
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: t.accentText),
              ),
            ],
          ),
          const SizedBox(height: 8),
          for (final (term, info) in items)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 200,
                    child: Text(
                      term,
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: t.text),
                    ),
                  ),
                  Expanded(
                    child: Text(info, style: TextStyle(fontSize: 12.5, height: 1.4, color: t.textMuted)),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// A number with its label, at the top of the warning panels.
class _Stat extends StatelessWidget {
  const _Stat({required this.value, this.total, required this.label, this.color});
  final String value;
  final String? total;
  final String label;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Container(
      constraints: const BoxConstraints(minWidth: 150),
      padding: const EdgeInsets.fromLTRB(14, 10, 18, 10),
      decoration: BoxDecoration(color: t.surface2, borderRadius: BorderRadius.circular(10)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: value,
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: color ?? t.text, height: 1.1),
                ),
                if (total != null)
                  TextSpan(
                    text: ' $total',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: t.textMuted),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: t.textMuted),
          ),
        ],
      ),
    );
  }
}

/// A muted explanation with an info icon.
class _Note extends StatelessWidget {
  const _Note(this.text, {this.color});
  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Icon(FA.circleInfo, size: 12, color: color ?? t.textFaint),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: TextStyle(fontSize: 12.5, height: 1.4, color: color ?? t.textMuted, fontWeight: color == null ? null : FontWeight.w600),
          ),
        ),
      ],
    );
  }
}

/// An outlined red button, quieter than the solid danger one (it repeats
/// on every row).
class _GhostDanger extends StatelessWidget {
  const _GhostDanger({required this.label, required this.onPressed});
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final on = onPressed != null;
    final color = on ? SplaceTokens.danger : context.tokens.textFaint;
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(8),
        hoverColor: SplaceTokens.danger.withValues(alpha: 0.08),
        child: Container(
          height: 30,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: color.withValues(alpha: 0.4)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(FA.trashCan, size: 11, color: color),
              const SizedBox(width: 7),
              Text(
                label,
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: color),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// "How to choose": always shown, to guide the choice: the meaning of the
/// relation tags and how to read the alignment.
class _HowToChoose extends StatelessWidget {
  const _HowToChoose({this.alignment = false});
  final bool alignment;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final l10n = context.l10n;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(color: t.surface2, borderRadius: BorderRadius.circular(10)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(FA.circleQuestion, size: 13, color: t.accentText),
              const SizedBox(width: 8),
              Text(
                l10n.dupHowToChoose,
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: t.accentText),
              ),
            ],
          ),
          const SizedBox(height: 10),
          const _RelationLegend(),
          if (alignment) ...[const SizedBox(height: 8), Text(l10n.dupGuideAlign, style: TextStyle(fontSize: 12.5, height: 1.4, color: t.text))],
        ],
      ),
    );
  }
}

/// Label and explanation of how the copies of a duplicated marker relate.
(String, String, Color) _relationText(BuildContext context, CopyRelation r) {
  final l10n = context.l10n;
  final t = context.tokens;
  return switch (r) {
    CopyRelation.identical => (l10n.dupIdentical, l10n.dupIdenticalInfo, t.accent),
    CopyRelation.contained => (l10n.dupContained, l10n.dupContainedInfo, SplaceTokens.warn),
    CopyRelation.different => (l10n.dupDifferent, l10n.dupDifferentInfo, SplacePalette.red500),
  };
}

class _RelationTag extends StatelessWidget {
  const _RelationTag(this.relation);
  final CopyRelation relation;

  @override
  Widget build(BuildContext context) {
    final (label, info, color) = _relationText(context, relation);
    return SplaceTooltip(
      message: info,
      child: TagChip(label, color: color),
    );
  }
}

/// What "identical", "fragment" and "different" copies mean.
class _RelationLegend extends StatelessWidget {
  const _RelationLegend();

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final r in CopyRelation.values)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 210,
                  child: Align(alignment: Alignment.centerLeft, child: _RelationTag(r)),
                ),
                Expanded(
                  child: Text(_relationText(context, r).$2, style: TextStyle(fontSize: 12.5, color: t.textMuted)),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// Mean length of [gene] in the genomes with a single copy (the reference
/// the copies are compared with), and its range.
({double? avg, int n, int lo, int hi}) _singleCopyReference(ProjectController c, String gene) {
  final single = <int>[];
  for (final type in const ['CDS', 'rRNA']) {
    for (final hits in c.catalog?.byType[type]?[gene]?.byRecord.values ?? const <List<GeneHit>>[]) {
      if (hits.length == 1 && hits.first.length > 0) single.add(hits.first.length);
    }
  }
  if (single.isEmpty) return (avg: null, n: 0, lo: 0, hi: 0);
  return (avg: single.reduce((a, b) => a + b) / single.length, n: single.length, lo: single.reduce(math.min), hi: single.reduce(math.max));
}

/// The copy SPLACE suggests: identical copies or a fragment inside a
/// longer copy → the longest (it holds all the others); different copies →
/// the one closest in length to the same gene in the other genomes (the
/// longest when there is no other genome to compare with).
int _suggestedCopy(CopyRelation relation, List<GeneHit> hits, double? avg) {
  final longest = chosenHit(hits, null);
  if (relation != CopyRelation.different || avg == null) return longest;
  var best = longest;
  var d = double.infinity;
  for (var i = 0; i < hits.length; i++) {
    final x = (hits[i].length - avg).abs();
    if (x < d) (d, best) = (x, i);
  }
  return best;
}

/// Why [_suggestedCopy] chose its copy.
String _suggestionWhy(BuildContext context, CopyRelation relation, bool hasReference) {
  final l10n = context.l10n;
  return switch (relation) {
    CopyRelation.identical => l10n.dupWhyIdentical,
    CopyRelation.contained => l10n.dupWhyContained,
    CopyRelation.different => hasReference ? l10n.dupWhyDifferent : l10n.dupWhyDifferentNoRef,
  };
}

/// The copy the user chose, or -1: none is ticked until the user picks
/// one.
int _chosenCopy(ProjectController c, int ri, String gene, List<GeneHit> hits) {
  final choice = c.duplicateChoices[duplicateChoiceKey(c.records[ri], gene)];
  return choice == null ? -1 : chosenHit(hits, choice);
}

/// Every GenBank duplicate without a choice, or whose chosen copy is not
/// the suggested one, with the suggested copy.
List<(GbRecord, String, int)> _pendingSuggestions(ProjectController c, Map<String, List<(int, List<GeneHit>)>> dup) {
  final out = <(GbRecord, String, int)>[];
  for (final e in dup.entries) {
    final ref = _singleCopyReference(c, e.key);
    for (final (ri, hits) in e.value) {
      final relation = c.copyRelationOf(ri, hits);
      final want = _suggestedCopy(relation, hits, ref.avg);
      final chosen = _chosenCopy(c, ri, e.key, hits);
      if (chosen != want) out.add((c.records[ri], e.key, want));
    }
  }
  return out;
}

/// GenBank duplicates: counts, what still blocks the next steps, one
/// button for every suggestion, the guide and a card per gene.
class _GbDuplicatePanel extends StatelessWidget {
  const _GbDuplicatePanel({required this.dup});
  final Map<String, List<(int, List<GeneHit>)>> dup;

  @override
  Widget build(BuildContext context) {
    final c = ProjectScope.of(context);
    final l10n = context.l10n;
    final t = context.tokens;
    final waiting = c.undecidedDuplicates;
    final undecided = waiting.length;
    final genomes = dup.values.expand((l) => l).map((e) => e.$1).toSet();
    // Resolved: every copy of the gene (every gene of the genome) chosen.
    final genesDone = dup.keys.where((g) => !waiting.any((w) => w.$2 == g)).length;
    final genomesDone = genomes.where((ri) => !waiting.any((w) => w.$1 == ri)).length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // "Apply all suggestions" is in the header of the panel.
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            _Stat(value: '$genesDone', total: '/ ${dup.length}', label: l10n.dupStatGenesDone, color: genesDone == dup.length ? t.accent : null),
            _Stat(value: '$genomesDone', total: '/ ${genomes.length}', label: l10n.dupStatGenomesDone, color: genomesDone == genomes.length ? t.accent : null),
            _Stat(value: '$undecided', label: l10n.dupStatUndecided, color: undecided == 0 ? t.accent : SplaceTokens.warn),
          ],
        ),
        const SizedBox(height: 12),
        if (undecided > 0) ...[
          Container(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            decoration: BoxDecoration(
              color: SplaceTokens.warn.withValues(alpha: 0.07),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: SplaceTokens.warn.withValues(alpha: 0.3)),
            ),
            child: Row(
              children: [
                const Icon(FA.lock, size: 12, color: SplaceTokens.warn),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    l10n.dupBlockedNote('$undecided'),
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: SplaceTokens.warn),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
        ],
        _Note(l10n.duplicateChoiceHelp),
        const SizedBox(height: 10),
        const _HowToChoose(alignment: true),
        const SizedBox(height: 14),
        for (final e in dup.entries) _GbDuplicateBlock(gene: e.key, entries: e.value),
      ],
    );
  }
}

/// GenBank genes with more than one copy in a genome: the user picks the
/// copy to use (SPLACE only suggests one). Each copy has a bar of its
/// length over the range of the gene in the genomes with a single copy,
/// and the copies are aligned with MAFFT against a few of those genomes.
class _GbDuplicateBlock extends StatefulWidget {
  const _GbDuplicateBlock({required this.gene, required this.entries});
  final String gene;
  final List<(int, List<GeneHit>)> entries;

  @override
  State<_GbDuplicateBlock> createState() => _GbDuplicateBlockState();
}

class _GbDuplicateBlockState extends State<_GbDuplicateBlock> {
  /// Genomes shown (ten at a time: each has an alignment to draw).
  int _shown = 10;

  @override
  void initState() {
    super.initState();
    // The alignment starts once the card is shown.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(ProjectScope.read(context).alignDuplicateCopies(widget.gene));
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = ProjectScope.of(context);
    final l10n = context.l10n;
    final t = context.tokens;
    final gene = widget.gene;
    final entries = widget.entries;

    // Reference: the same gene in genomes with a single copy.
    final ref = _singleCopyReference(c, gene);
    final avg = ref.avg;
    final pending = _pendingSuggestions(c, {gene: entries});
    final aligned = c.dupAlignments[gene];
    // One length scale for every bar of the gene.
    var scale = ref.hi.toDouble();
    for (final (_, hits) in entries) {
      for (final h in hits) {
        scale = math.max(scale, h.length.toDouble());
      }
    }
    scale = math.max(1, scale * 1.04);

    Widget row(int ri, List<GeneHit> hits) {
      final r = c.records[ri];
      final chosen = _chosenCopy(c, ri, gene, hits);
      final longest = chosenHit(hits, null);
      final relation = c.copyRelationOf(ri, hits);
      final suggested = _suggestedCopy(relation, hits, avg);
      // Copy whose length is closest to the other genomes.
      int? closest;
      if (avg != null) {
        var best = double.infinity;
        for (var i = 0; i < hits.length; i++) {
          final d = (hits[i].length - avg).abs();
          if (d < best) (best, closest) = (d, i);
        }
      }
      final undecided = chosen < 0;
      final follows = chosen == suggested;
      // Everything about this genome in one card: who it is and how its
      // copies relate (header), the choice, then the alignment.
      return Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(color: t.surface, borderRadius: BorderRadius.circular(10)),
        // The border over the content, so the grey header does not cover
        // it at the corners.
        foregroundDecoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: undecided ? SplaceTokens.warn.withValues(alpha: 0.55) : t.border, width: undecided ? 1.5 : 1),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              color: t.surface2,
              padding: const EdgeInsets.fromLTRB(14, 10, 12, 10),
              child: Row(
                children: [
                  // Species and accession, then how the copies relate; the
                  // status on the right.
                  Expanded(
                    child: Row(
                      children: [
                  Flexible(
                    child: Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(text: r.organismName, style: const TextStyle(fontStyle: FontStyle.italic)),
                          TextSpan(text: '   ${r.accession}', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500, color: t.textMuted)),
                        ],
                      ),
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: t.text),
                    ),
                  ),
                  const SizedBox(width: 12),
                  _RelationTag(relation),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  if (undecided)
                    TagChip(l10n.dupStatUndecided, icon: FA.lock, color: SplaceTokens.warn)
                  else
                    TagChip(l10n.dupChosen(l10n.dupCopyName(gene, '${chosen + 1}')), icon: FA.check),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Kicker(l10n.dupSectionCopies, color: t.textMuted, size: 11),
                  const SizedBox(height: 8),
                  for (var i = 0; i < hits.length; i++)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: _CopyOption(
                        length: hits[i].length,
                        location: r.features[hits[i].feature].location,
                        diff: avg == null ? null : (hits[i].length - avg).round(),
                        closest: i == closest,
                        longest: i == longest,
                        suggested: i == suggested,
                        selected: i == chosen,
                        scale: scale,
                        ref: avg == null ? null : (lo: ref.lo, hi: ref.hi, avg: avg),
                        name: l10n.dupCopyName(gene, '${i + 1}'),
                        // A second click unticks it.
                        onTap: () => i == chosen ? c.clearDuplicateChoice(r, gene) : c.setDuplicateChoice(r, gene, i),
                      ),
                    ),
                  // The suggestion and why; one click to follow it.
                  Container(
                    padding: const EdgeInsets.fromLTRB(10, 6, 6, 6),
                    decoration: BoxDecoration(
                      color: follows ? t.surface2 : SplaceTokens.warn.withValues(alpha: 0.07),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      children: [
                        Icon(FA.lightbulb, size: 12, color: follows ? t.accent : SplaceTokens.warn),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '${l10n.dupSuggestion('${hits[suggested].length}')} ${_suggestionWhy(context, relation, avg != null)}',
                            style: TextStyle(fontSize: 12.5, color: t.textMuted, height: 1.35),
                          ),
                        ),
                        if (!follows) ...[
                          const SizedBox(width: 8),
                          ChipButton(label: l10n.dupUseSuggestion, style: ChipButtonStyle.soft, onPressed: () => c.setDuplicateChoice(r, gene, suggested)),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  Kicker(l10n.dupSectionAlignment, color: t.textMuted, size: 11),
                  const SizedBox(height: 8),
                  // The copies aligned (MAFFT) with the reference genomes; the
                  // bases open by default only in short lists.
                  _DupAlignmentView(gene: gene, alignment: aligned, record: ri, copies: hits, chosen: chosen, records: c.records, basesOpen: entries.length <= 3),
                ],
              ),
            ),
          ],
        ),
      );
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: t.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: t.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            color: t.surface2,
            padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(FA.clone, size: 13, color: t.accent),
                    const SizedBox(width: 8),
                    Text(
                      gene,
                      style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15, color: t.text),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(l10n.duplicatedIn('${entries.length}'), style: TextStyle(fontSize: 13, color: t.textMuted)),
                    ),
                    if (pending.isNotEmpty)
                      ChipButton(
                        label: l10n.dupApplySuggestions('${pending.length}'),
                        icon: FA.wandMagicSparkles,
                        style: ChipButtonStyle.soft,
                        onPressed: () => c.setDuplicateChoices(pending),
                      )
                    else
                      TagChip(l10n.dupAllSuggested, icon: FA.check),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        avg == null ? l10n.dupNoReference : l10n.dupReference(gene, '${ref.n}', avg.round().toString(), '${ref.lo}', '${ref.hi}'),
                        style: TextStyle(fontSize: 12.5, color: t.textMuted),
                      ),
                    ),
                    if (avg != null) ...[const SizedBox(width: 8), InfoDot(l10n.dupBarTip(gene))],
                  ],
                ),
              ],
            ),
          ),
          // One card per genome.
          for (var i = 0; i < math.min(_shown, entries.length); i++)
            Padding(
              padding: EdgeInsets.fromLTRB(12, 12, 12, i == math.min(_shown, entries.length) - 1 ? 12 : 0),
              child: row(entries[i].$1, entries[i].$2),
            ),
          if (entries.length > _shown) ...[
            Divider(height: 1, thickness: 1, color: t.borderSoft),
            Padding(
              padding: const EdgeInsets.all(10),
              child: Center(
                child: ChipButton(
                  label: l10n.dupShowMore('${math.min(10, entries.length - _shown)}'),
                  style: ChipButtonStyle.soft,
                  onPressed: () => setState(() => _shown += 10),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// What one genome's part of a duplicate alignment shows, computed once
/// per alignment (kept in [DupAlignment.cache]): its copies compared with
/// each other and with the reference genomes.
class _GenomeAlign {
  _GenomeAlign._({
    required this.refIds,
    required this.copyIds,
    required this.seqs,
    required this.between,
    required this.vsRef,
    required this.refColumns,
    required this.compared,
    required this.differ,
    required this.single,
    required this.diffs,
  });

  final List<String> refIds, copyIds;

  /// Aligned bases of each sequence (only the columns where one of them
  /// has a base).
  final Map<String, String> seqs;

  /// Per copy: 0 gap, 1 same as the other copies, 2 differs, 3 only here.
  final Map<String, List<int>> between;

  /// Per copy against the references: 0 gap, 1 agrees, 2 differs, 3 none.
  final Map<String, List<int>> vsRef;
  final Map<String, int> refColumns;
  final int compared, differ, single;

  /// Positions where a run of differences between the copies starts.
  final List<int> diffs;

  int get length => seqs.isEmpty ? 0 : seqs.values.first.length;

  static _GenomeAlign? of(DupAlignment a, int record, int copies) {
    final hit = a.cache[record];
    if (hit is _GenomeAlign) return hit;
    final refIds = [
      for (final k in a.rows.keys)
        if (k.startsWith('r_')) k,
    ];
    final copyIds = [for (var i = 0; i < copies; i++) 'c_${record}_$i'].where(a.rows.containsKey).toList();
    if (copyIds.isEmpty) return null;
    final ids = [...refIds, ...copyIds];
    final width = a.rows[ids.first]!.length;
    final cols = [
      for (var j = 0; j < width; j++)
        if (ids.any((id) => j < a.rows[id]!.length && a.rows[id]![j] != '-')) j,
    ];
    final seqs = {
      for (final id in ids) id: String.fromCharCodes([for (final j in cols) a.rows[id]!.codeUnitAt(j)]),
    };
    final n = cols.length;
    final between = <String, List<int>>{};
    for (final id in copyIds) {
      final s = seqs[id]!;
      between[id] = [
        for (var k = 0; k < n; k++)
          () {
            final ch = s[k];
            if (ch == '-') return 0;
            final there = {
              for (final o in copyIds)
                if (o != id) seqs[o]![k],
            }..remove('-');
            if (there.isEmpty) return 3;
            if (ch == 'N' || there.contains('N')) return 1;
            return there.every((x) => x == ch) ? 1 : 2;
          }(),
      ];
    }
    final vsRef = <String, List<int>>{}, refColumns = <String, int>{};
    for (final id in copyIds) {
      final others = refIds.isNotEmpty ? refIds : copyIds.where((x) => x != id).toList();
      final s = seqs[id]!;
      vsRef[id] = [
        for (var k = 0; k < n; k++)
          () {
            final ch = s[k];
            if (ch == '-') return 0;
            final there = {for (final o in others) seqs[o]![k]}..remove('-');
            if (there.isEmpty) return 3;
            return ch == 'N' || there.contains(ch) || there.contains('N') ? 1 : 2;
          }(),
      ];
      refColumns[id] = [
        for (var k = 0; k < n; k++)
          if (others.any((o) => seqs[o]![k] != '-')) k,
      ].length;
    }
    var compared = 0, differ = 0, single = 0;
    for (var k = 0; k < n; k++) {
      final b = [for (final id in copyIds) seqs[id]![k]]..removeWhere((x) => x == '-');
      if (b.length >= 2) {
        compared++;
        if (b.where((x) => x != 'N').toSet().length > 1) differ++;
      } else if (b.length == 1) {
        single++;
      }
    }
    bool mark(int x) => between.values.any((st) => st[x] == 2 || st[x] == 3);
    final diffs = [
      for (var k = 0; k < n; k++)
        if (mark(k) && (k == 0 || !mark(k - 1))) k,
    ];
    return a.cache[record] = _GenomeAlign._(
      refIds: refIds,
      copyIds: copyIds,
      seqs: seqs,
      between: between,
      vsRef: vsRef,
      refColumns: refColumns,
      compared: compared,
      differ: differ,
      single: single,
      diffs: diffs,
    );
  }
}

/// The copies of one genome aligned (MAFFT), compared with each other:
/// one track per copy over the whole alignment (with a position scale),
/// light blue where the copies agree, red where their bases differ, dark
/// blue where only that copy has sequence, gaps empty; a line with how
/// many bases differ; the bases themselves below (a click on a track shows
/// that position there). Then, in grey, the reference genomes (a single
/// copy), and per copy its identity to them and how much it covers.
class _DupAlignmentView extends StatefulWidget {
  const _DupAlignmentView({
    required this.gene,
    required this.alignment,
    required this.record,
    required this.copies,
    required this.chosen,
    required this.records,
    this.basesOpen = true,
  });
  final String gene;
  final DupAlignment? alignment;
  final int record;
  final List<GeneHit> copies;
  final int chosen;
  final List<GbRecord> records;
  final bool basesOpen;

  @override
  State<_DupAlignmentView> createState() => _DupAlignmentViewState();
}

class _DupAlignmentViewState extends State<_DupAlignmentView> {
  /// The position clicked on a track (shown in the bases).
  final _focus = ValueNotifier<int?>(null);

  /// The horizontal scroll of the bases, and where the figure and the bases
  /// are: the connector from the click to the column is drawn over both.
  final _scroll = ScrollController();
  final _stackKey = GlobalKey(), _trackKey = GlobalKey(), _basesKey = GlobalKey(), _refKey = GlobalKey();

  @override
  void dispose() {
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final t = context.tokens;
    final a = widget.alignment;
    final records = widget.records;
    // In the genome's card: no frame of its own.
    Widget frame(Widget child) => child;
    if (a == null || a.running) {
      return frame(
        Row(
          children: [
            SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 2, color: t.accent)),
            const SizedBox(width: 10),
            Text(l10n.dupAligning, style: TextStyle(fontSize: 12.5, color: t.textMuted)),
          ],
        ),
      );
    }
    if (a.error != null) {
      return frame(Text(l10n.dupAlignFailed(a.error!), style: const TextStyle(fontSize: 12.5, color: SplaceTokens.warn)));
    }
    final g = _GenomeAlign.of(a, widget.record, widget.copies.length);
    if (g == null) return const SizedBox.shrink();
    final n = g.length;

    String short(int ri) {
      final r = records[ri];
      final name = r.organismName.replaceAll('_', ' ').trim();
      // No species (taxonomy not fetched): the accession.
      if (name.isEmpty || !RegExp('[A-Za-z]{2}').hasMatch(name)) return r.accession;
      final parts = name.split(RegExp(r'\s+'));
      return parts.length > 1 ? '${parts.first[0]}. ${parts.skip(1).join(' ')}' : name;
    }

    // Label column, the figure, the numbers on the right.
    Widget line({required Widget label, required Widget figure, Widget? stats, Key? figureKey}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          SizedBox(width: 210, child: label),
          const SizedBox(width: 10),
          Expanded(
            child: KeyedSubtree(key: figureKey, child: figure),
          ),
          const SizedBox(width: 12),
          SizedBox(width: 230, child: stats ?? const SizedBox.shrink()),
        ],
      ),
    );

    Widget track(List<int> s, {required bool copy}) => LayoutBuilder(
      builder: (context, box) => MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          // A click: that position in the bases below.
          onTapDown: (d) => _focus.value = (d.localPosition.dx / box.maxWidth * n).floor().clamp(0, math.max(0, n - 1)),
          child: ValueListenableBuilder<int?>(
            valueListenable: _focus,
            builder: (context, focus, _) => CustomPaint(
              size: Size.fromHeight(copy ? 14 : 9),
              painter: _AlignmentTrackPainter(
                s,
                colors: copy
                    ? const {1: SplacePalette.sky300, 2: SplacePalette.red900, 3: SplacePalette.blue900}
                    : const {1: Color(0xFFCBD5E1), 2: Color(0xFFCBD5E1), 3: Color(0xFFCBD5E1)},
                track: t.surface2,
                focus: focus,
                focusColor: t.text,
              ),
            ),
          ),
        ),
      ),
    );

    final rows = g.copyIds.length + g.refIds.length;
    return frame(
      Stack(
        key: _stackKey,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(FA.alignLeft, size: 12, color: t.accentText),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      g.refIds.isEmpty ? l10n.dupAlignTitleNoRef : l10n.dupAlignTitle('${g.refIds.length}'),
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: t.text),
                    ),
                  ),
                  Text(l10n.dupAlignClickHint, style: TextStyle(fontSize: 11.5, color: t.textMuted)),
                ],
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 14,
                runSpacing: 4,
                children: [
                  _Swatch(color: SplacePalette.sky300, label: l10n.dupAlignSameCopies),
                  _Swatch(color: SplacePalette.red900, label: l10n.dupAlignDiffCopies),
                  _Swatch(color: SplacePalette.blue900, label: l10n.dupAlignOnlyThis),
                  _Swatch(color: t.surface3, label: l10n.dupAlignGap),
                ],
              ),
              const SizedBox(height: 4),
              // How much the copies differ.
              Padding(
                padding: const EdgeInsets.only(top: 2, bottom: 4),
                child: Text(
                  l10n.dupBetweenCopies(
                    '${g.differ}',
                    '${g.compared}',
                    (g.compared == 0 ? 0.0 : (g.compared - g.differ) / g.compared * 100).toStringAsFixed(1),
                    '${g.single}',
                  ),
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: g.differ == 0 && g.single == 0 ? t.accentText : SplaceTokens.warn),
                ),
              ),
              // The controls of the bases (above the figure: nothing lies between
              // the figure and the bases, where the line runs), the figure, the
              // bases.
              _BaseView(
                key: ValueKey('bases_${widget.record}'),
                focus: _focus,
                scroll: _scroll,
                viewportKey: _basesKey,
                initiallyOpen: widget.basesOpen,
                diffs: g.diffs,
                figure: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // The position scale of the figure.
                    line(
                      label: const SizedBox.shrink(),
                      figure: CustomPaint(
                        size: const Size.fromHeight(16),
                        painter: _RulerPainter(n, ink: t.textFaint),
                      ),
                    ),
                    // The copies first, compared with each other.
                    for (final id in g.copyIds)
                      () {
                        final i = int.parse(id.split('_').last);
                        final r = g.vsRef[id]!;
                        final same = r.where((x) => x == 1).length, diff = r.where((x) => x == 2).length;
                        final identity = same + diff == 0 ? 0.0 : same / (same + diff) * 100;
                        final refCols = g.refColumns[id]!;
                        final cover = refCols == 0 ? 0.0 : (same + diff) / refCols * 100;
                        // Species differ a little from the references; a paralogue, a wrong
                        // annotation or a fragment falls well below.
                        final good = identity >= 85 && cover >= 90;
                        return line(
                          figureKey: id == g.copyIds.last ? _trackKey : null,
                          label: Text(
                            '${l10n.dupCopyName(widget.gene, '${i + 1}')} · ${widget.copies[i].length} bp',
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: i == widget.chosen ? t.accentText : t.text),
                          ),
                          figure: track(g.between[id]!, copy: true),
                          stats: g.refIds.isEmpty
                              ? null
                              : Text(
                                  l10n.dupAlignStats(identity.toStringAsFixed(1), cover.toStringAsFixed(0)),
                                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: good ? t.accentText : SplaceTokens.warn),
                                ),
                        );
                      }(),
                  ],
                ),
                rows: [
                  for (final id in g.copyIds)
                    (label: l10n.dupCopyName(widget.gene, '${int.parse(id.split('_').last) + 1}'), copy: true, bases: g.seqs[id]!, states: g.between[id]),
                  for (final id in g.refIds)
                    () {
                      final ri = int.parse(id.substring(2));
                      final name = short(ri);
                      return (label: name == records[ri].accession ? name : '$name  ${records[ri].accession}', copy: false, bases: g.seqs[id]!, states: null);
                    }(),
                ],
              ),
              if (g.refIds.isNotEmpty) ...[
                Divider(height: 14, thickness: 1, color: t.borderSoft),
                Text(
                  l10n.dupAlignReferences,
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: t.textMuted),
                ),
                const SizedBox(height: 4),
              ],
              for (final id in g.refIds)
                () {
                  final ri = int.parse(id.substring(2));
                  final name = short(ri);
                  return line(
                    figureKey: id == g.refIds.first ? _refKey : null,
                    label: Text.rich(
                      TextSpan(
                        children: [
                          if (name != records[ri].accession)
                            TextSpan(
                              text: '$name  ',
                              style: const TextStyle(fontStyle: FontStyle.italic),
                            ),
                          TextSpan(
                            text: records[ri].accession,
                            style: TextStyle(fontWeight: FontWeight.w600, color: t.text),
                          ),
                        ],
                      ),
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: t.textMuted),
                    ),
                    figure: track([for (final ch in g.seqs[id]!.codeUnits) ch == 45 ? 0 : 1], copy: false),
                    stats: Text(
                      l10n.dupAlignReference,
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: t.textMuted),
                    ),
                  );
                }(),
            ],
          ),
          // From the click on the figure to its column in the bases.
          Positioned.fill(
            child: IgnorePointer(
              child: CustomPaint(
                painter: _ConnectorPainter(
                  repaint: Listenable.merge([_focus, _scroll]),
                  focus: _focus,
                  scroll: _scroll,
                  length: n,
                  rows: rows,
                  stackKey: _stackKey,
                  trackKey: _trackKey,
                  basesKey: _basesKey,
                  refKey: _refKey,
                  color: t.accent,
                  halo: t.surface,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Manhattan lines (right angles, rounded turns) from the position clicked
/// on the copies, down to the same column in the bases (boxed over every
/// row), and on down to that position on the reference tracks below; with
/// the bases closed, straight from the copies to the references. Reads
/// where the figure, the bases and the references are when it paints;
/// repaints on a click and on a scroll.
class _ConnectorPainter extends CustomPainter {
  _ConnectorPainter({
    required Listenable repaint,
    required this.focus,
    required this.scroll,
    required this.length,
    required this.rows,
    required this.stackKey,
    required this.trackKey,
    required this.basesKey,
    required this.refKey,
    required this.color,
    required this.halo,
  }) : super(repaint: repaint);
  final ValueNotifier<int?> focus;
  final ScrollController scroll;
  final int length, rows;
  final GlobalKey stackKey, trackKey, basesKey, refKey;
  final Color color, halo;

  static RenderBox? _box(GlobalKey k) {
    // A part just taken out (the bases hidden) is skipped.
    final ctx = k.currentContext;
    if (ctx is! Element || !ctx.mounted || ctx.debugIsDefunct) return null;
    try {
      final b = ctx.findRenderObject();
      return b is RenderBox && b.attached && b.hasSize ? b : null;
    } catch (_) {
      return null;
    }
  }

  /// A path through [pts] with right-angle turns rounded off.
  static Path _manhattan(List<Offset> pts, {double r = 6}) {
    final path = Path()..moveTo(pts.first.dx, pts.first.dy);
    for (var i = 1; i < pts.length; i++) {
      final p = pts[i];
      if (i == pts.length - 1) {
        path.lineTo(p.dx, p.dy);
        break;
      }
      final a = pts[i - 1], b = pts[i + 1];
      final din = p - a, dout = b - p;
      final rin = math.min(r, din.distance / 2), rout = math.min(r, dout.distance / 2);
      final rr = math.min(rin, rout);
      if (rr < 0.5 || din.distance == 0 || dout.distance == 0) {
        path.lineTo(p.dx, p.dy);
        continue;
      }
      final p1 = p - din / din.distance * rr, p2 = p + dout / dout.distance * rr;
      path
        ..lineTo(p1.dx, p1.dy)
        ..quadraticBezierTo(p.dx, p.dy, p2.dx, p2.dy);
    }
    return path;
  }

  void _arrow(Canvas canvas, Offset tip, Paint fill) {
    canvas.drawPath(
      Path()
        ..moveTo(tip.dx, tip.dy)
        ..lineTo(tip.dx - 6, tip.dy - 9)
        ..lineTo(tip.dx + 6, tip.dy - 9)
        ..close(),
      fill,
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    final k = focus.value;
    final stack = _box(stackKey), track = _box(trackKey);
    if (k == null || stack == null || track == null || length == 0) return;
    Offset local(RenderBox b, Offset o) => stack.globalToLocal(b.localToGlobal(o));
    final f = (k + 0.5) / length;
    final start = local(track, Offset(f * track.size.width, track.size.height));
    final stroke = Paint()
      ..color = color
      ..strokeWidth = 2.6
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;
    final under = Paint()
      ..color = halo.withValues(alpha: 0.9)
      ..strokeWidth = 6.5
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    final fill = Paint()..color = color;
    void link(List<Offset> pts) {
      final path = _manhattan(pts);
      canvas
        ..drawPath(path, under)
        ..drawPath(path, stroke);
    }

    // The references below: the top of their first track at that position.
    final ref = _box(refKey);
    final refTop = ref == null ? null : local(ref, Offset(f * ref.size.width, 0));

    final bases = _box(basesKey);
    final w = _BaseViewState.charW;
    final scrolled = scroll.hasClients ? scroll.offset : 0.0;
    final cx = k * w - scrolled;
    final visible = bases != null && cx + w >= 0 && cx <= bases.size.width;
    canvas.drawCircle(start + const Offset(0, 1), 4.5, fill);
    if (!visible) {
      // No column to show (bases closed or scrolled away): copies →
      // references straight down.
      if (refTop != null) {
        link([start + const Offset(0, 1), refTop - const Offset(0, 9)]);
        _arrow(canvas, refTop - const Offset(0, 1), fill);
      }
      return;
    }
    final topLeft = local(bases, Offset(cx, 0));
    final bottom = local(bases, Offset(cx, (rows + 1) * _BaseViewState.rowH)).dy;
    final xc = topLeft.dx + w / 2, yc = topLeft.dy;
    // Above: down from the click, across just above the bases, down into
    // the column.
    link([start + const Offset(0, 1), Offset(start.dx, yc - 16), Offset(xc, yc - 16), Offset(xc, yc - 10)]);
    _arrow(canvas, Offset(xc, yc - 2), fill);
    // The column: a box over every row.
    final box = RRect.fromRectAndRadius(Rect.fromLTRB(topLeft.dx - 1.5, yc - 1, topLeft.dx + w + 1.5, bottom + 1), const Radius.circular(3));
    canvas.drawRRect(box, Paint()..color = color.withValues(alpha: 0.14));
    canvas.drawRRect(
      box,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.6,
    );
    // Below: out of the column, across just above the references, down
    // onto their tracks.
    if (refTop != null && refTop.dy > bottom + 36) {
      // The turn on the divider, above the "Reference genomes" heading.
      final turn = refTop.dy - 31;
      link([Offset(xc, bottom + 2), Offset(xc, turn), Offset(refTop.dx, turn), Offset(refTop.dx, refTop.dy - 9)]);
      _arrow(canvas, refTop - const Offset(0, 1), fill);
    }
  }

  @override
  bool shouldRepaint(_ConnectorPainter old) => old.length != length || old.rows != rows || old.color != color || old.halo != halo;
}

/// The position scale over the tracks: a tick and the position about every
/// tenth of the alignment (a round step).
class _RulerPainter extends CustomPainter {
  _RulerPainter(this.n, {required this.ink});
  final int n;
  final Color ink;

  @override
  void paint(Canvas canvas, Size size) {
    if (n <= 0 || size.width <= 0) return;
    final raw = n / 10;
    final p10 = math.pow(10, (math.log(raw) / math.ln10).floor()).toDouble();
    final step = [1, 2, 5, 10].map((m) => m * p10).firstWhere((s) => s >= raw, orElse: () => 10 * p10).round();
    final paint = Paint()
      ..color = ink
      ..strokeWidth = 1;
    canvas.drawLine(Offset(0, size.height - 1), Offset(size.width, size.height - 1), paint);
    for (var k = step; k <= n; k += step) {
      final x = (k - 0.5) / n * size.width;
      canvas.drawLine(Offset(x, size.height - 5), Offset(x, size.height - 1), paint);
      // The app's font (a painter does not inherit it).
      final tp = TextPainter(
        text: TextSpan(
          text: '$k',
          style: TextStyle(fontFamily: 'Montserrat', fontSize: 10, color: ink),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final left = (x - tp.width / 2).clamp(0.0, size.width - tp.width);
      tp.paint(canvas, Offset(left, 0));
    }
  }

  @override
  bool shouldRepaint(_RulerPainter old) => old.n != n || old.ink != ink;
}

/// The bases of the aligned copies (and of the references, in grey), side
/// by side and scrollable: where the copies differ the base is on red,
/// where only one copy has sequence on dark blue. A ruler counts the
/// positions; ◀ ▶ jump from one difference to the next, and a click on a
/// track above ([focus]) comes here, that column highlighted.
class _BaseView extends StatefulWidget {
  const _BaseView({
    super.key,
    required this.rows,
    required this.diffs,
    required this.focus,
    required this.scroll,
    required this.viewportKey,
    required this.figure,
    this.initiallyOpen = true,
  });

  /// The figure (tracks), drawn between the controls and the bases.
  final Widget figure;

  /// Label, aligned bases, and per base the state between the copies
  /// (null for a reference): 0 gap, 1 same, 2 differs, 3 only this copy.
  final List<({String label, bool copy, String bases, List<int>? states})> rows;

  /// Positions (in [rows]' bases) where a difference starts.
  final List<int> diffs;
  final ValueNotifier<int?> focus;
  final ScrollController scroll;

  /// On the scrolling part (the connector finds the columns with it).
  final GlobalKey viewportKey;
  final bool initiallyOpen;

  @override
  State<_BaseView> createState() => _BaseViewState();
}

class _BaseViewState extends State<_BaseView> {
  ScrollController get _scroll => widget.scroll;
  late bool _open = widget.initiallyOpen;

  /// The highlighted column, and which difference it is (-1: none).
  int _col = -1, _at = -1;
  static const _row = 36.0;
  static const rowH = _row;
  // No letter spacing from the theme: [charW] must match the bases drawn.
  static const _style = TextStyle(fontFamily: monoFont, fontSize: 21, height: 1.3, letterSpacing: 6, wordSpacing: 0);

  /// The width of one base (a monospaced font).
  static final double charW = () {
    final tp = TextPainter(
      text: const TextSpan(text: 'ACGTACGTAC', style: _style),
      textDirection: TextDirection.ltr,
    )..layout();
    return tp.width / 10;
  }();

  @override
  void initState() {
    super.initState();
    widget.focus.addListener(_fromTrack);
  }

  @override
  void didUpdateWidget(_BaseView old) {
    super.didUpdateWidget(old);
    if (old.focus != widget.focus) {
      old.focus.removeListener(_fromTrack);
      widget.focus.addListener(_fromTrack);
    }
  }

  @override
  void dispose() {
    widget.focus.removeListener(_fromTrack);
    super.dispose();
  }

  /// A click on a track: open, show that column (the nearest difference
  /// becomes the current one for ◀ ▶).
  void _fromTrack() {
    final k = widget.focus.value;
    if (k == null) return;
    var at = -1;
    for (var i = 0; i < widget.diffs.length; i++) {
      if (widget.diffs[i] <= k) at = i;
    }
    _show(k, at);
  }

  void _show(int col, int at) {
    setState(() {
      _open = true;
      _col = col;
      _at = at;
    });
    // After the frame (the bases may have just opened).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      // The column in the middle of the view.
      final x = (col * charW - _scroll.position.viewportDimension / 2).clamp(0.0, _scroll.position.maxScrollExtent);
      unawaited(_scroll.animateTo(x, duration: const Duration(milliseconds: 250), curve: Curves.easeOutCubic));
    });
  }

  void _go(int i) {
    if (widget.diffs.isEmpty) return;
    final k = (i + widget.diffs.length) % widget.diffs.length;
    // Also moves the line on the figure.
    widget.focus.value = widget.diffs[k];
    _show(widget.diffs[k], k);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final t = context.tokens;
    final n = widget.rows.isEmpty ? 0 : widget.rows.first.bases.length;
    final current = _col;

    // One row of bases, in runs of the same look.
    // One row of bases, each in its own cell (a differing base on a red
    // cell, one only in this copy on a dark blue cell).
    Widget bases(({String label, bool copy, String bases, List<int>? states}) r) => CustomPaint(
          size: Size(n * charW, _row),
          painter: _BaseRowPainter(r.bases, r.states, ink: r.copy ? t.text : t.textMuted, faint: t.textFaint),
        );

    final hasDiff = widget.diffs.isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            InkWell(
              borderRadius: BorderRadius.circular(6),
              onTap: () => setState(() => _open = !_open),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(_open ? FA.chevronDown : FA.chevronRight, size: 10, color: t.accentText),
                    const SizedBox(width: 6),
                    Text(
                      _open ? l10n.dupBasesHide : l10n.dupBasesShow,
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: t.accentText),
                    ),
                  ],
                ),
              ),
            ),
            const Spacer(),
            if (_open && current >= 0) ...[
              Text(
                l10n.dupBasePosition('${current + 1}'),
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: t.text),
              ),
              const SizedBox(width: 12),
            ],
            if (_open && hasDiff) ...[
              Text(
                _at < 0 ? l10n.dupDiffCount('${widget.diffs.length}') : l10n.dupDiffNav('${_at + 1}', '${widget.diffs.length}'),
                style: TextStyle(fontSize: 12, color: t.textMuted),
              ),
              const SizedBox(width: 8),
              SplaceTooltip(
                message: l10n.dupDiffPrevInfo,
                child: ChipButton(
                  label: l10n.dupDiffPrev,
                  icon: FA.arrowLeft,
                  keepIcon: true,
                  onPressed: () => _go(_at < 0 ? widget.diffs.length - 1 : _at - 1),
                ),
              ),
              const SizedBox(width: 4),
              SplaceTooltip(
                message: l10n.dupDiffNextInfo,
                child: ChipButton(label: l10n.dupDiffNext, icon: FA.arrowRight, keepIcon: true, onPressed: () => _go(_at + 1)),
              ),
            ] else if (_open)
              Text(l10n.dupNoDiff, style: TextStyle(fontSize: 12, color: t.accentText)),
          ],
        ),
        const SizedBox(height: 6),
        widget.figure,
        if (_open) ...[
          // Room for the line to turn between the figure and the bases.
          const SizedBox(height: 22),
          Container(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 6),
            decoration: BoxDecoration(color: t.surface2, borderRadius: BorderRadius.circular(8)),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 240,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SizedBox(height: _row),
                      for (final r in widget.rows)
                        SizedBox(
                          height: _row,
                          // A gap before the first base.
                          child: Container(
                            alignment: Alignment.centerLeft,
                            padding: const EdgeInsets.only(right: 12),
                            child: Text(
                              r.label,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 12, fontWeight: r.copy ? FontWeight.w600 : FontWeight.w500, color: r.copy ? t.text : t.textMuted),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                Expanded(
                  child: Scrollbar(
                    controller: _scroll,
                    thumbVisibility: true,
                    child: SingleChildScrollView(
                      key: widget.viewportKey,
                      controller: _scroll,
                      scrollDirection: Axis.horizontal,
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // The position every 10 bases, centred on its column.
                            CustomPaint(size: Size(n * charW, _row), painter: _BaseRulerPainter(n, charW, ink: t.textFaint)),
                            for (final r in widget.rows) bases(r),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

/// One row of aligned bases, one cell per column: the base centred in it,
/// on a rounded red cell where the copies differ (2) or a dark blue one
/// where only this copy has sequence (3). Only the columns in sight are
/// painted (a gene has thousands).
class _BaseRowPainter extends CustomPainter {
  _BaseRowPainter(this.bases, this.states, {required this.ink, required this.faint});
  final String bases;
  final List<int>? states;
  final Color ink, faint;

  /// A laid-out glyph per base and colour (a handful in all).
  static final Map<(String, int), TextPainter> _glyphs = {};

  static TextPainter _glyph(String ch, Color color) => _glyphs.putIfAbsent(
        (ch, color.toARGB32()),
        () => TextPainter(
          text: TextSpan(text: ch, style: _BaseViewState._style.copyWith(color: color, letterSpacing: 0)),
          textDirection: TextDirection.ltr,
        )..layout(),
      );

  @override
  void paint(Canvas canvas, Size size) {
    final w = _BaseViewState.charW, h = size.height, n = bases.length;
    final clip = canvas.getLocalClipBounds();
    final from = math.max(0, (clip.left / w).floor() - 1), to = math.min(n, (clip.right / w).ceil() + 1);
    final red = Paint()..color = SplacePalette.red900, blue = Paint()..color = SplacePalette.blue900;
    for (var k = from; k < to; k++) {
      final ch = bases[k];
      final st = states?[k];
      final x = k * w;
      var color = ch == '-' ? faint : ink;
      if (st == 2 || st == 3) {
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(x + 1, 3, w - 2, h - 6), const Radius.circular(3)), st == 2 ? red : blue);
        color = Colors.white;
      }
      final g = _glyph(ch, color);
      g.paint(canvas, Offset(x + (w - g.width) / 2, (h - g.height) / 2));
    }
  }

  @override
  bool shouldRepaint(_BaseRowPainter old) => old.bases != bases || old.states != states || old.ink != ink || old.faint != faint;
}

/// The ruler over the bases: the number of every tenth position, centred
/// on its column (not spaced like the bases), with a small tick.
class _BaseRulerPainter extends CustomPainter {
  _BaseRulerPainter(this.n, this.charW, {required this.ink});
  final int n;
  final double charW;
  final Color ink;

  @override
  void paint(Canvas canvas, Size size) {
    final tick = Paint()
      ..color = ink
      ..strokeWidth = 1;
    for (var k = 9; k < n; k += 10) {
      final x = (k + 0.5) * charW;
      final tp = TextPainter(
        text: TextSpan(text: '${k + 1}', style: TextStyle(fontFamily: 'Montserrat', fontSize: 11, color: ink)),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(x - tp.width / 2, 1));
      canvas.drawLine(Offset(x, size.height - 5), Offset(x, size.height - 1), tick);
    }
  }

  @override
  bool shouldRepaint(_BaseRulerPainter old) => old.n != n || old.charW != charW || old.ink != ink;
}

class _Swatch extends StatelessWidget {
  const _Swatch({required this.color, required this.label});
  final Color color;
  final String? label;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 10,
        height: 10,
        decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(2)),
      ),
      const SizedBox(width: 5),
      if (label != null) Text(label!, style: TextStyle(fontSize: 11.5, color: context.tokens.textMuted)),
    ],
  );
}

/// One aligned sequence as a track: each pixel shows the columns under it
/// in the colour of their state ([colors]: 1 same, 2 differs, 3 only this
/// one); a difference wins, then a base only here, then a shared base; a
/// gap leaves the track empty.
class _AlignmentTrackPainter extends CustomPainter {
  _AlignmentTrackPainter(this.states, {required this.colors, required this.track, this.focus, this.focusColor = const Color(0xFF111827)});
  final List<int> states;
  final Map<int, Color> colors;
  final Color track;

  /// The position clicked (a line).
  final int? focus;
  final Color focusColor;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height, n = states.length;
    canvas.drawRRect(RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(2)), Paint()..color = track);
    if (n == 0 || w <= 0) return;
    final px = w.floor();
    final paints = {for (final e in colors.entries) e.key: Paint()..color = e.value};
    for (var x = 0; x < px; x++) {
      final a = (x * n / px).floor(), b = math.min(n, math.max(a + 1, ((x + 1) * n / px).floor()));
      var st = 0;
      for (var k = a; k < b; k++) {
        final v = states[k];
        if (v == 2) {
          st = 2;
          break;
        }
        if (v == 3) st = 3;
        if (v == 1 && st == 0) st = 1;
      }
      if (st != 0) canvas.drawRect(Rect.fromLTWH(x.toDouble(), 0, 1.0, h), paints[st]!);
    }
    final f = focus;
    if (f != null) {
      final x = (f + 0.5) / n * w;
      canvas.drawRect(Rect.fromLTWH(x - 1, -2, 2, h + 4), Paint()..color = focusColor);
    }
  }

  @override
  bool shouldRepaint(_AlignmentTrackPainter old) =>
      !identical(old.states, states) || old.track != track || !mapEquals(old.colors, colors) || old.focus != focus || old.focusColor != focusColor;
}

/// One copy of a duplicated gene, as a choice: its length, the difference
/// to the average of the other genomes, a bar of the length over their
/// range, and tags for the suggested / closest / longest copy. The
/// location is in the tooltip.
class _CopyOption extends StatelessWidget {
  const _CopyOption({
    required this.name,
    required this.length,
    required this.location,
    required this.diff,
    required this.closest,
    required this.longest,
    this.suggested = false,
    required this.selected,
    required this.scale,
    required this.ref,
    required this.onTap,
  });

  /// The marker and the copy ("COI · copy 1"), as in the alignment.
  final String name;
  final int length;
  final String location;
  final int? diff;
  final bool closest, longest, suggested, selected;
  final double scale;
  final ({int lo, int hi, double avg})? ref;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final t = context.tokens;
    final d = diff;
    final r = ref;
    // Inside the range of the single-copy genomes (2% of slack).
    final fits = r == null || (length >= r.lo - 0.02 * r.avg && length <= r.hi + 0.02 * r.avg);
    return SplaceTooltip(
      message: location,
      child: Material(
        color: selected ? t.accentSoft : t.surface,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: selected ? t.accent : t.border, width: selected ? 1.5 : 1),
            ),
            child: Row(
              children: [
                Icon(selected ? FA.circleCheck : FA.circle, size: 15, color: selected ? t.accent : t.textFaint),
                const SizedBox(width: 10),
                SizedBox(
                  width: 160,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: selected ? t.accentText : t.textMuted),
                      ),
                      Text(
                        '$length bp',
                        style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: selected ? t.accentText : t.text),
                      ),
                      if (d != null)
                        Text(
                          d == 0 ? l10n.dupSameAsAverage : l10n.dupVsAverage('${d > 0 ? '+' : '−'}${d.abs()}'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: fits ? t.accentText : SplaceTokens.warn),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CustomPaint(
                        size: const Size.fromHeight(20),
                        painter: _LengthBarPainter(
                          value: length / scale,
                          lo: r == null ? null : r.lo / scale,
                          hi: r == null ? null : r.hi / scale,
                          avg: r == null ? null : r.avg / scale,
                          fill: (fits ? t.accent : SplaceTokens.warn).withValues(alpha: selected ? 1 : 0.55),
                          band: t.accent.withValues(alpha: 0.16),
                          track: t.surface3,
                          tick: t.text.withValues(alpha: 0.7),
                        ),
                      ),
                      if (suggested || closest || longest) ...[
                        const SizedBox(height: 5),
                        Wrap(
                          spacing: 4,
                          runSpacing: 4,
                          children: [
                            if (suggested) TagChip(l10n.dupSuggestedTag, icon: FA.lightbulb, color: SplacePalette.blue900),
                            if (closest) TagChip(l10n.dupClosest),
                            if (longest) TagChip(l10n.dupLongestTag, color: t.textMuted),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A copy's length (0–1 of the scale) as a bar, over the shaded range of
/// the single-copy genomes and a line at their average.
class _LengthBarPainter extends CustomPainter {
  _LengthBarPainter({required this.value, this.lo, this.hi, this.avg, required this.fill, required this.band, required this.track, required this.tick});
  final double value;
  final double? lo, hi, avg;
  final Color fill, band, track, tick;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height, cy = h / 2;
    const bar = 8.0;
    canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(0, cy - bar / 2, w, bar), const Radius.circular(4)), Paint()..color = track);
    if (lo != null && hi != null) {
      final x0 = lo!.clamp(0.0, 1.0) * w, x1 = math.max(hi!.clamp(0.0, 1.0) * w, x0 + 2);
      canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTRB(x0, 1, x1, h - 1), const Radius.circular(3)), Paint()..color = band);
    }
    canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(0, cy - bar / 2, value.clamp(0.0, 1.0) * w, bar), const Radius.circular(4)), Paint()..color = fill);
    if (avg != null) {
      final x = avg!.clamp(0.0, 1.0) * w;
      canvas.drawLine(
        Offset(x, 0),
        Offset(x, h),
        Paint()
          ..color = tick
          ..strokeWidth = 2,
      );
    }
  }

  @override
  bool shouldRepaint(_LengthBarPainter old) =>
      old.value != value || old.lo != lo || old.hi != hi || old.avg != avg || old.fill != fill || old.band != band || old.track != track || old.tick != tick;
}

/// Duplicated sample/locus pairs (`.duplicate-genes` table).
class _DuplicateBlock extends StatelessWidget {
  const _DuplicateBlock({required this.locus, required this.groups});
  final String locus;
  final List<DuplicateGroup> groups;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final t = context.tokens;
    final head = TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: t.textMuted);
    Widget row(List<Widget> cells) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        children: [
          Expanded(flex: 3, child: cells[0]),
          Expanded(flex: 3, child: cells[1]),
          Expanded(flex: 2, child: cells[2]),
          Expanded(flex: 3, child: cells[3]),
        ],
      ),
    );
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: t.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: t.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            color: t.surface2,
            padding: const EdgeInsets.fromLTRB(16, 12, 12, 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(FA.clone, size: 13, color: t.accent),
                    const SizedBox(width: 8),
                    Text(
                      locus,
                      style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15, color: t.text),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(l10n.duplicatedIn('${groups.length}'), style: TextStyle(fontSize: 13, color: t.textMuted)),
                    ),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Row(
                    children: [
                      Expanded(flex: 3, child: Text(l10n.colSample, style: head)),
                      Expanded(flex: 3, child: Text(l10n.colCopies, style: head)),
                      Expanded(flex: 2, child: Text(l10n.colUsed, style: head)),
                      Expanded(flex: 3, child: Text(l10n.colFile, style: head)),
                    ],
                  ),
                ),
              ],
            ),
          ),
          for (final g in groups.take(8)) ...[
            Divider(height: 1, thickness: 1, color: t.borderSoft),
            row([
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    g.sample,
                    style: TextStyle(fontStyle: FontStyle.italic, fontSize: 13, fontWeight: FontWeight.w600, color: t.text),
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 4),
                  _RelationTag(copyRelation([for (final x in g.candidates) x.record.sequence.replaceAll('-', '')])),
                ],
              ),
              Text(g.candidates.map((x) => '${x.record.length} bp').join(', '), style: TextStyle(fontSize: 13, color: t.text)),
              Text(
                g.kept.map((x) => '${x.record.length} bp').join(', '),
                style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13, color: t.accentText),
              ),
              Text(
                g.candidates.first.sourceFile,
                style: TextStyle(fontSize: 12, color: t.textMuted),
                overflow: TextOverflow.ellipsis,
              ),
            ]),
          ],
          if (groups.length > 8) ...[
            Divider(height: 1, thickness: 1, color: t.borderSoft),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: Text(l10n.andMore('${groups.length - 8}'), style: TextStyle(fontSize: 12.5, color: t.textMuted)),
            ),
          ],
        ],
      ),
    );
  }
}

/// The colour scale of the marker cards (samples with the marker, 1 to
/// [total]) with a handle on it: the minimum of samples per marker. The
/// markers in fewer samples are turned off (and come back when it is
/// lowered); the part of the scale below it is greyed.
class _CoverageFilter extends StatefulWidget {
  const _CoverageFilter({required this.total, required this.lo, required this.hi, required this.markers});
  final int total;

  /// The fewest and the most samples a marker has: the ends of the scale.
  final int lo, hi;
  final List<MarkerSummary> markers;

  @override
  State<_CoverageFilter> createState() => _CoverageFilterState();
}

class _CoverageFilterState extends State<_CoverageFilter> {
  void _set(int v) {
    final c = ProjectScope.read(context);
    final k = v.clamp(widget.lo, widget.hi);
    // The lowest end filters nothing.
    final set = k <= widget.lo ? 1 : k;
    if (set != c.markerMinSamples) c.setMarkerMinSamples(set);
  }

  @override
  Widget build(BuildContext context) {
    final c = ProjectScope.of(context);
    final l10n = context.l10n;
    final t = context.tokens;
    final n = widget.total;
    final lo = widget.lo, hi = widget.hi;
    final min = c.markerMinSamples.clamp(lo, hi);
    final below = widget.markers.where((m) => m.samples < min).length;
    const barHeight = 10.0, thumb = 28.0;
    // The handle grows into a pill when the number has 3 digits or more.
    final thumbW = math.max(thumb, 14 + 8.0 * '$hi'.length);
    // Numbers under the scale: each one up to 25 values, about ten above.
    final span = hi - lo;
    final step = span <= 25 ? 1 : (span / 10).ceil();
    final ticks = <int>{for (var k = lo; k <= hi; k += step) k, hi, min}.toList()..sort();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 18,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              l10n.markerCoverageLegend,
              style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: t.textMuted),
            ),
            // Two ways to move the handle: drag it, or − / + here (or type).
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  l10n.markerMinSamples,
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: t.text),
                ),
                const SizedBox(width: 8),
                NumberField(
                  value: min.toDouble(),
                  min: lo.toDouble(),
                  max: hi.toDouble(),
                  // The buttons, then the value and "/ total" side by side.
                  width: 72 + 17.0 * '$n'.length,
                  height: 40,
                  suffix: '/ $n',
                  onChanged: (v) => _set(v.round()),
                ),
                const SizedBox(width: 6),
                InfoDot(l10n.markerMinSamplesInfo),
                const SizedBox(width: 10),
                // What − and + do.
                Text(l10n.markerMinSamplesHint, style: TextStyle(fontSize: 12.5, color: t.textMuted)),
              ],
            ),
            if (min > lo)
              Text(
                l10n.markerMinSamplesOff('$below', '$min'),
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: below > 0 ? SplaceTokens.danger : t.textMuted),
              ),
          ],
        ),
        const SizedBox(height: 10),
        // The whole width of the card; half a handle of room at each end.
        Padding(
          padding: EdgeInsets.symmetric(horizontal: thumbW / 2),
          child: SizedBox(
            height: thumb + 20,
            child: LayoutBuilder(
              builder: (context, box) {
                final w = box.maxWidth;
                double xOf(int k) => span <= 0 ? 0 : (k - lo) / span * w;
                int kOf(double x) => span <= 0 ? lo : ((x / w).clamp(0.0, 1.0) * span).round() + lo;
                return MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapDown: (d) => _set(kOf(d.localPosition.dx)),
                    onHorizontalDragUpdate: (d) => _set(kOf(d.localPosition.dx)),
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Positioned(
                          left: 0,
                          right: 0,
                          top: (thumb - barHeight) / 2,
                          child: Container(
                            height: barHeight,
                            decoration: BoxDecoration(borderRadius: BorderRadius.circular(barHeight / 2), gradient: splaceProgress),
                          ),
                        ),
                        // Below the minimum: greyed.
                        if (min > lo)
                          Positioned(
                            left: 0,
                            top: (thumb - barHeight) / 2,
                            child: Container(
                              width: xOf(min),
                              height: barHeight,
                              decoration: BoxDecoration(
                                color: t.surface.withValues(alpha: 0.72),
                                borderRadius: const BorderRadius.horizontal(left: Radius.circular(barHeight / 2)),
                              ),
                            ),
                          ),
                        for (final k in ticks)
                          Positioned(
                            left: xOf(k) - 20,
                            top: thumb + 3,
                            width: 40,
                            child: Text(
                              '$k',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: k == min ? FontWeight.w600 : FontWeight.w500,
                                color: k == min ? t.text : t.textFaint,
                              ),
                            ),
                          ),
                        // The handle, with the minimum in it.
                        Positioned(
                          left: xOf(min) - thumbW / 2,
                          top: 0,
                          child: Container(
                            width: thumbW,
                            height: thumb,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: t.surface,
                              borderRadius: BorderRadius.circular(thumb / 2),
                              border: Border.all(color: MarkerChip.coverageColor(span <= 0 ? 1 : (min - lo) / span), width: 4),
                              boxShadow: shadowSm,
                            ),
                            child: Text(
                              '$min',
                              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: t.text),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}

/// A warning panel that stays closed (only its title and a one-line
/// summary) until opened: with many markers the list is long. A white card
/// with a strip of [color] on the left.
class _FoldPanel extends StatefulWidget {
  const _FoldPanel({
    required this.color,
    this.initiallyOpen = false,
    this.action,
    required this.title,
    required this.icon,
    required this.summary,
    required this.child,
  });

  /// The left strip and the icon: one colour of the palette.
  final Color color;
  final bool initiallyOpen;

  /// A button in the header, before Show/Hide (seen even when closed).
  final Widget? action;
  final String title, summary;
  final IconData icon;
  final Widget Function() child;

  @override
  State<_FoldPanel> createState() => _FoldPanelState();
}

class _FoldPanelState extends State<_FoldPanel> {
  late bool _open = widget.initiallyOpen;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final t = context.tokens;
    final ink = Color.lerp(widget.color, const Color(0xFF000000), 0.2)!;
    void toggle() => setState(() => _open = !_open);
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: t.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: t.border),
      ),
      child: Stack(
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Title and summary on the left, the button centred on them.
              MouseRegion(
                cursor: SystemMouseCursors.click,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: toggle,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 14, 14, 14),
                    child: Row(
                      children: [
                        Container(
                          width: 36,
                          height: 36,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(color: widget.color.withValues(alpha: 0.16), shape: BoxShape.circle),
                          child: Icon(widget.icon, size: 15, color: ink),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                widget.title,
                                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: t.text),
                              ),
                              const SizedBox(height: 2),
                              Text(widget.summary, style: TextStyle(fontSize: 13, color: t.textMuted)),
                            ],
                          ),
                        ),
                        if (widget.action != null) ...[const SizedBox(width: 12), widget.action!],
                        const SizedBox(width: 8),
                        ChipButton(
                          label: _open ? l10n.foldHide : l10n.foldShow,
                          style: _open ? ChipButtonStyle.neutral : ChipButtonStyle.accent,
                          onPressed: toggle,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              if (_open) ...[
                Divider(height: 1, thickness: 1, color: t.borderSoft),
                Padding(padding: const EdgeInsets.fromLTRB(20, 16, 16, 16), child: widget.child()),
              ],
            ],
          ),
          Positioned(left: 0, top: 0, bottom: 0, width: 4, child: ColoredBox(color: widget.color)),
        ],
      ),
    );
  }
}

/// A heatmap section that stays collapsed until opened (large datasets
/// make long heatmaps), with its legend and a one-line summary.
class _HeatmapPanel extends StatefulWidget {
  const _HeatmapPanel({required this.badge, required this.icon, required this.title, required this.summary, required this.legend, required this.heatmap});
  final String badge;
  final IconData icon;
  final String title, summary;
  final List<Widget> legend;
  final Widget Function() heatmap;

  @override
  State<_HeatmapPanel> createState() => _HeatmapPanelState();
}

class _HeatmapPanelState extends State<_HeatmapPanel> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final t = context.tokens;
    return SubAnchor(
      id: widget.badge,
      child: SubPanel(
        badge: widget.badge,
        title: widget.title,
        // Closed: the button centred on the card; open: by the legend.
        actions: [
          if (_open) ...[...widget.legend, ChipButton(label: l10n.heatmapHide, onPressed: () => setState(() => _open = false))],
        ],
        trailing: _open ? null : ChipButton(label: l10n.heatmapShow, style: ChipButtonStyle.accent, onPressed: () => setState(() => _open = true)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(widget.summary, style: TextStyle(fontSize: 13, color: t.textMuted)),
            if (_open) ...[const SizedBox(height: 10), widget.heatmap()],
          ],
        ),
      ),
    );
  }
}
