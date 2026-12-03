part of 'project_controller.dart';

/// Specimens of individual-marker records: records of one specimen
/// (voucher, sample code, haplotype or linked by hand) make one row.
extension SpecimenSteps on ProjectController {
  void _relinkSpecimens() {
    final ids = {for (final r in records) r.accession: SpecimenIds.fromRecord(r)};
    specimens = linkSpecimens([
      for (final r in records) SpecimenItem(r.accession, r.organismName, ids[r.accession]!, manual: manualSpecimens[r.accession]),
    ]);
    final byAccession = {
      for (final s in specimens)
        for (final k in s.keys) k: s.label,
    };
    for (final r in records) {
      r.specimen = byAccession[r.accession];
    }
    // Counted here, not on every redraw of step 1.
    unidentifiedMarkerRecords = records.where((r) => ProjectController.isMarkerRecord(r) && !ids[r.accession]!.usable && !manualSpecimens.containsKey(r.accession)).length;
    linkedSpecimens = specimens.where((s) => s.keys.length > 1).length;
  }

  /// Samples are specimens: records of one specimen make one row of the
  /// matrix.
  bool get specimenJoin => onePerTaxonMode && header.fields.contains('specimen');

  /// The CDS and rRNA genes of record [ri] (step-3 names).
  List<String> markerGenesOf(int ri) {
    final cat = catalog;
    if (cat == null || ri >= cat.recordGenes.length) return const [];
    return {
      for (final e in cat.recordGenes[ri].entries)
        if (const {'CDS', 'rRNA'}.contains(records[ri].features[e.key].type)) e.value,
    }.toList();
  }

  /// Individual-marker records of one species bring different markers:
  /// they should be joined by specimen.
  bool get specimenLinkingApplies {
    final key = (catalog, specimens);
    if (_linkingAppliesFor != null && identical(_linkingAppliesFor!.$1, key.$1) && identical(_linkingAppliesFor!.$2, key.$2)) {
      return _linkingApplies;
    }
    _linkingAppliesFor = key;
    final genes = <String, Set<String>>{};
    for (var ri = 0; ri < records.length; ri++) {
      if (!ProjectController.isMarkerRecord(records[ri])) continue;
      final g = markerGenesOf(ri);
      if (g.isEmpty) continue;
      final seen = genes[records[ri].organismName.toLowerCase()] ??= {};
      if (seen.isNotEmpty && !seen.containsAll(g)) return _linkingApplies = true;
      seen.addAll(g);
    }
    return _linkingApplies = false;
  }

  /// Individual markers not linked by specimen yet: step 2 and the steps
  /// after it wait for the specimen dialog.
  bool get specimensPending => specimenLinkingApplies && !specimensReviewed;

  /// Applies the specimen dialog: [manual] replaces the links made by hand
  /// and the samples become specimens (one row per specimen).
  void applySpecimenLinks(Map<String, String> manual) {
    manualSpecimens
      ..clear()
      ..addAll(manual);
    specimensReviewed = true;
    _relinkSpecimens();
    if (!specimenJoin) {
      onePerTaxonMode = true;
      header = taxonHeader;
    }
    headerConfirmed = false;
    final byLink = <SpecimenLink, int>{};
    for (final s in specimens) {
      if (s.keys.length > 1) byLink.update(s.link, (v) => v + 1, ifAbsent: () => 1);
    }
    log('Samples are specimens: ${records.length} record(s) in ${specimens.length} specimen(s)'
        '${byLink.isEmpty ? '' : ' (joined ${byLink.entries.map((e) => '${e.value} by ${e.key.name}').join(', ')})'}; '
        'FASTA header ${header.fields.join(header.separator)}',
        level: LogLevel.success);
    _notify();
  }

  void setOnePerTaxon(bool v) {
    onePerTaxonMode = v;
    if (v) {
      header = taxonHeader;
    } else if (header.fields.join(',') == taxonHeader.fields.join(',')) {
      header = const HeaderTemplate();
    }
    headerConfirmed = false;
    _notify();
  }
}
