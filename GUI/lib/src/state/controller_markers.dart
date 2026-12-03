part of 'project_controller.dart';

/// Step 3: feature types, the gene review (names, conflicts, removed
/// genes) and the markers chosen for the analysis.
extension MarkerSteps on ProjectController {
  void toggleFeatureType(String type, bool on) {
    on ? featureTypes.add(type) : featureTypes.remove(type);
    _markersCache = null;
    _notify();
  }

  /// Renames the records the user chose to (accession → species).
  void applySpeciesChoices(Map<String, String> choices) {
    for (final e in choices.entries) {
      final r = records.where((r) => r.accession == e.key).firstOrNull;
      if (r == null || r.organismName == e.value) continue;
      log('Species of ${r.accession}: ${r.organismName} → ${e.value} (GenBank/BOLD identification)');
      r.editedOrganism = e.value == r.organism ? null : e.value;
    }
    _relinkSpecimens();
    _markersCache = null;
    _notify();
  }

  /// Applies the gene review: [mapping] renames raw names everywhere,
  /// [perFeature] fixes single features and [removed] (feature keys)
  /// takes features out of the markers; their records stay.
  void applyGeneOverrides(Map<String, String> mapping, {Map<String, String> perFeature = const {}, Set<String> removed = const {}}) {
    geneOverrides.addAll({
      for (final e in mapping.entries)
        if (e.value.isNotEmpty) e.key: e.value,
    });
    featureOverrides.addAll(perFeature);
    for (final e in perFeature.entries) {
      log('Gene of ${e.key.replaceFirst('#', ' feature ')} → ${e.value}');
    }
    if (removed.isNotEmpty) {
      final names = [for (final k in removed) ?_removedLabel(k)];
      for (final k in removed) {
        featureOverrides[k] = '';
      }
      log('Gene review: removed ${removed.length} feature(s) from the markers: ${names.join(', ')}', level: LogLevel.warn);
    }
    unknownGenesReviewed = true;
    _rebuildCatalog();
    for (final e in mapping.entries) {
      if (e.value.isNotEmpty) log('Gene name ${e.key} → ${e.value}');
    }
    _notify();
  }

  /// "orf220 (NC_024026.1)" for the feature of [key].
  String? _removedLabel(String key) {
    final f = _featureOf(key);
    if (f == null) return null;
    return '${featureGeneName(f.record.features[f.feature], organelle, geneOverrides) ?? f.record.features[f.feature].type} (${f.record.accession})';
  }

  ({GbRecord record, int feature})? _featureOf(String key) {
    final i = key.lastIndexOf('#');
    if (i < 0) return null;
    final acc = key.substring(0, i);
    final fi = int.tryParse(key.substring(i + 1));
    final r = records.where((r) => r.accession == acc).firstOrNull;
    if (r == null || fi == null || fi < 0 || fi >= r.features.length) return null;
    return (record: r, feature: fi);
  }

  /// Features removed in the gene review, in the loaded records: the name
  /// they would have, by key.
  Map<String, ({GbRecord record, int feature, String name})> get removedGeneFeatures => {
        for (final e in featureOverrides.entries)
          if (e.value.isEmpty)
            if (_featureOf(e.key) case final f?)
              e.key: (
                record: f.record,
                feature: f.feature,
                name: featureGeneName(f.record.features[f.feature], organelle, geneOverrides) ?? f.record.features[f.feature].type,
              ),
      };

  /// Puts features removed in the gene review back among the markers.
  void restoreGeneFeatures(Iterable<String> keys) {
    final names = [for (final k in keys) ?_removedLabel(k)];
    for (final k in keys) {
      if (featureOverrides[k] == '') featureOverrides.remove(k);
    }
    _rebuildCatalog();
    log('Gene review: restored ${names.join(', ')}');
    _notify();
  }

  void dismissUnknownGenes() {
    unknownGenesReviewed = true;
    _notify();
  }

  /// Markers of step 4: GenBank genes of the selected feature types plus
  /// FASTA loci, merged by name.
  Map<String, MarkerSummary> get markers {
    final cached = _markersCache;
    if (cached != null) return cached;
    final out = <String, MarkerSummary>{};
    final cat = catalog;
    if (cat != null) {
      for (final g in cat.visible(featureTypes).values) {
        final m = out.putIfAbsent(g.name, () => MarkerSummary(g.name))..sources.addAll(g.types);
        for (final e in g.byRecord.entries) {
          m.lengths['gb:${e.key}'] = [for (final h in e.value) h.length];
        }
      }
    }
    final org = organized;
    if (org != null) {
      for (final l in org.loci) {
        final m = out.putIfAbsent(l, () => MarkerSummary(l))..sources.add('FASTA');
        for (final e in org.byLocus[l]!.entries) {
          m.lengths['fa:${e.key}'] = [e.value.record.sequence.replaceAll(RegExp('[-?]'), '').length];
        }
      }
    }
    return _markersCache = Map.fromEntries(out.entries.toList()..sort((a, b) => naturalCompare(a.key, b.key)));
  }

  /// Rows of the heatmaps (GenBank records sorted by organism, then FASTA
  /// samples).
  List<SampleRef> get samples {
    final order = List.generate(records.length, (i) => i)
      ..sort((a, b) => records[a].organismName.compareTo(records[b].organismName));
    return [
      for (final i in order) SampleRef('gb:$i', records[i].organismName, detail: records[i].accession, italic: true),
      for (final s in organized?.samples ?? const <String>[]) SampleRef('fa:$s', s),
    ];
  }

  int get totalSamples => records.length + (organized?.samples.length ?? 0);

  /// Why [gene] is missing from sample [s] (step 4's missing panel).
  MissingCause missingCause(String gene, SampleRef s) {
    final cat = catalog;
    if (!s.key.startsWith('gb:') || cat == null) return const MissingCause(MissingReason.notInFiles);
    return diagnoseMissing(
      records: records,
      index: int.parse(s.key.substring(3)),
      gene: gene,
      catalog: cat,
      types: featureTypes,
      overrides: geneOverrides,
      featureOverrides: featureOverrides,
      typical: typicalRecordLength(records),
    );
  }

  /// How the copies of a duplicated gene in record [ri] relate.
  CopyRelation copyRelationOf(int ri, List<GeneHit> hits) {
    final key = '${identityHashCode(catalog)}|$ri|${hits.map((h) => h.feature).join(',')}';
    return _relationCache[key] ??= () {
      final r = records[ri];
      return copyRelation([for (final h in hits) extractLocation(r.sequence, r.features[h.feature].location)]);
    }();
  }

  /// GenBank genes chosen in 3b with more than one copy (CDS/rRNA) in a
  /// genome: gene → (record, copies).
  Map<String, List<(int, List<GeneHit>)>> get gbDuplicates {
    final out = <String, List<(int, List<GeneHit>)>>{};
    final cat = catalog;
    if (cat == null || records.isEmpty) return out;
    final selected = activeMarkers.toSet();
    for (final type in const ['CDS', 'rRNA']) {
      if (!featureTypes.contains(type)) continue;
      for (final g in cat.byType[type]?.values ?? const <GeneSummary>[]) {
        if (!selected.contains(g.name)) continue;
        for (final e in g.byRecord.entries) {
          if (e.value.length > 1) (out[g.name] ??= []).add((e.key, e.value));
        }
      }
    }
    return out;
  }

  /// Duplicated genes whose copy the user has not chosen yet (identical
  /// copies too: SPLACE only suggests, the user decides every one).
  List<(int, String)> get undecidedDuplicates => [
        for (final e in gbDuplicates.entries)
          for (final (ri, _) in e.value)
            if (!duplicateChoices.containsKey(duplicateChoiceKey(records[ri], e.key))) (ri, e.key),
      ];

  /// Alignment onwards waits until every duplicated gene has a copy.
  bool get duplicatesBlocked => undecidedDuplicates.isNotEmpty;

  /// Aligns the copies of [gene] (with up to four genomes that have a
  /// single copy, closest to the average length, as reference) with MAFFT,
  /// three genes at a time. Only to help choose: nothing else uses it.
  Future<void> alignDuplicateCopies(String gene) {
    final entries = gbDuplicates[gene];
    if (entries == null) return Future.value();
    final sig = '${identityHashCode(catalog)}|${records.length}';
    final cur = dupAlignments[gene];
    if (cur != null && cur.signature == sig && (cur.running || cur.error == null)) return Future.value();
    final a = dupAlignments[gene] = DupAlignment(sig);
    return _dupSlot(() => _alignDuplicateCopies(gene, entries, a));
  }

  /// Runs [job] when fewer than three duplicate alignments are running.
  Future<void> _dupSlot(Future<void> Function() job) async {
    while (_dupRunning >= 3) {
      await (_dupFree ??= Completer<void>()).future;
    }
    _dupRunning++;
    try {
      await job();
    } finally {
      _dupRunning--;
      final free = _dupFree;
      _dupFree = null;
      free?.complete();
    }
  }

  Future<void> _alignDuplicateCopies(String gene, List<(int, List<GeneHit>)> entries, DupAlignment a) async {
    Directory? work;
    try {
      // Only MAFFT is looked for (not every tool) when none was checked yet.
      final tool = tools[ExternalTool.mafft] ?? await locator.resolve(ExternalTool.mafft);
      if (tool == null) throw StateError('${ExternalTool.mafft.label} not found. ${ExternalTool.mafft.installHint}');
      final seqs = <String, String>{};
      for (final (ri, hits) in entries) {
        final r = records[ri];
        for (var i = 0; i < hits.length; i++) {
          seqs['c_${ri}_$i'] = extractLocation(r.sequence, r.features[hits[i].feature].location);
        }
      }
      final singles = <(int, GeneHit)>[];
      for (final type in const ['CDS', 'rRNA']) {
        for (final e in catalog?.byType[type]?[gene]?.byRecord.entries ?? const <MapEntry<int, List<GeneHit>>>[]) {
          if (e.value.length == 1 && e.value.first.length > 0) singles.add((e.key, e.value.first));
        }
      }
      if (singles.isNotEmpty) {
        final avg = singles.map((x) => x.$2.length).reduce((x, y) => x + y) / singles.length;
        singles.sort((x, y) => (x.$2.length - avg).abs().compareTo((y.$2.length - avg).abs()));
        // Different species first (closest to the average length), then
        // the rest when there are fewer than four species.
        final picked = <(int, GeneHit)>[];
        final species = <String>{};
        for (final x in singles) {
          if (picked.length < 4 && species.add(records[x.$1].organismName.trim().toLowerCase())) picked.add(x);
        }
        for (final x in singles) {
          if (picked.length < 4 && !picked.contains(x)) picked.add(x);
        }
        for (final (ri, h) in picked) {
          final r = records[ri];
          seqs['r_$ri'] = extractLocation(r.sequence, r.features[h.feature].location);
        }
      }
      work = await Directory.systemTemp.createTemp('splace_dup_');
      final input = p.join(work.path, 'copies.fasta');
      await File(input).writeAsString(seqs.entries.map((e) => '>${e.key}\n${e.value}\n').join());
      final out = await runTool(tool, ['--auto', '--thread', '1', input], workingDirectory: work.path, captureStdout: true);
      if (!out.ok || out.stdout.trim().isEmpty) throw StateError('MAFFT exit code ${out.exitCode}');
      a.rows = {for (final s in parseFasta(out.stdout)) s.header.split(RegExp(r'\s')).first: s.sequence.toUpperCase()};
      log('Copies of $gene aligned (${seqs.length} sequence(s)) to help choose the copy', source: 'MAFFT');
    } catch (e) {
      a.error = '$e';
      log('Could not align the copies of $gene: $e', source: 'MAFFT', level: LogLevel.warn);
    } finally {
      a.running = false;
      try {
        await work?.delete(recursive: true);
      } catch (_) {}
      _notify();
    }
  }

  /// Removes every piece of data of sample [s]: its GenBank record, or the
  /// FASTA sequences of that sample (every marker, duplicates included).
  Future<void> removeSample(SampleRef s) async {
    if (s.key.startsWith('gb:')) {
      final i = int.tryParse(s.key.substring(3));
      if (i != null && i < records.length) removeRecord(records[i]);
      return;
    }
    final org = organized;
    if (!s.key.startsWith('fa:') || org == null) return;
    final sample = s.key.substring(3);
    final headers = <String>{
      for (final m in org.byLocus.values)
        if (m[sample] case final seq?) seq.record.header,
      for (final d in org.duplicates)
        if (d.sample == sample) ...[for (final x in d.candidates) x.record.header],
    };
    var removed = 0;
    for (final input in inputs) {
      final before = input.records.length;
      input.records.removeWhere((r) => headers.contains(r.header));
      removed += before - input.records.length;
    }
    inputs.removeWhere((f) => f.records.isEmpty);
    log('Removed sample $sample: $removed sequence(s)');
    _markersCache = null;
    if (inputs.isEmpty) {
      organized = null;
      _notify();
      return;
    }
    await reorganize(immediate: true, confirmed: true);
  }

  /// In fewer samples than the minimum of the 3b scale: it stays off
  /// until the minimum is lowered.
  bool belowMinimum(String name) => (markers[name]?.samples ?? 0) < markerMinSamples;

  /// Adds [names] to the selection, but those below the minimum wait (they
  /// come on when the minimum is lowered).
  void _selectWithinMinimum(Iterable<String> names) {
    for (final n in names) {
      belowMinimum(n) ? _belowMinimum.add(n) : selectedMarkers.add(n);
    }
  }

  void toggleMarker(String name, [bool? on]) {
    final value = on ?? !selectedMarkers.contains(name);
    if (value && belowMinimum(name)) return;
    value ? selectedMarkers.add(name) : selectedMarkers.remove(name);
    _notify();
  }

  void selectAllMarkers() {
    _selectWithinMinimum(markers.keys);
    _notify();
  }

  void selectNoMarkers() {
    selectedMarkers.clear();
    _belowMinimum.clear();
    _notify();
  }

  /// "Shared Only": markers present in every sample.
  void selectSharedMarkers() {
    selectedMarkers.clear();
    _belowMinimum.clear();
    _selectWithinMinimum([for (final m in markers.values) if (m.samples >= totalSamples) m.name]);
    _notify();
  }

  /// Filters the markers by how many samples have them: those in fewer
  /// than [min] samples are turned off; those the filter had turned off
  /// and that now reach it come back.
  void setMarkerMinSamples(int min) {
    markerMinSamples = min.clamp(1, math.max(1, totalSamples));
    for (final m in markers.values) {
      if (m.samples < markerMinSamples) {
        if (selectedMarkers.remove(m.name)) _belowMinimum.add(m.name);
      } else if (_belowMinimum.remove(m.name)) {
        selectedMarkers.add(m.name);
      }
    }
    _notify();
  }

  /// "Default to Phylogeny": the 13 mitochondrial PCGs or the plastid set.
  void selectDefaultMarkers() {
    featureTypes.add('CDS');
    _markersCache = null;
    final defaults = organelle == OrganelleType.cp ? cpDefaultGenes : mtDefaultGenes;
    selectedMarkers.clear();
    _belowMinimum.clear();
    _selectWithinMinimum(defaults.where(markers.containsKey));
    _notify();
  }

  /// Selected markers that exist (a marker may vanish when its feature
  /// type is switched off).
  List<String> get activeMarkers => [for (final m in markers.keys) if (selectedMarkers.contains(m)) m];

  void setDuplicateChoice(GbRecord r, String gene, int index) {
    duplicateChoices[duplicateChoiceKey(r, gene)] = index;
    _notify();
  }

  /// Unticks the copy chosen for [gene] in [r] (none chosen again).
  void clearDuplicateChoice(GbRecord r, String gene) {
    duplicateChoices.remove(duplicateChoiceKey(r, gene));
    _notify();
  }

  /// Unticks the copies chosen for these (record, gene): "review again".
  void clearDuplicateChoices(Iterable<(GbRecord, String)> items) {
    for (final (r, gene) in items) {
      duplicateChoices.remove(duplicateChoiceKey(r, gene));
    }
    _notify();
  }

  /// Several copy choices at once (the suggestions of 3b).
  void setDuplicateChoices(Iterable<(GbRecord, String, int)> choices) {
    for (final (r, gene, i) in choices) {
      duplicateChoices[duplicateChoiceKey(r, gene)] = i;
    }
    _notify();
  }
}
