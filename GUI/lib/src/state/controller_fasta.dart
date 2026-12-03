part of 'project_controller.dart';

/// FASTA files: reading them and organizing the sequences by sample and
/// marker.
extension FastaData on ProjectController {
  /// Reads FASTA files. With [review] (the app) they wait in
  /// [pendingInputs] until the user confirms them in the "Sample and
  /// marker" dialog; without it (scripts, tests) they are added at once.
  Future<void> addFiles(List<String> paths, {bool review = true}) => _task('Reading ${paths.length} FASTA file(s)', (_) async {
        if (paths.isEmpty) return;
        final r = await _loadInIsolate(paths, [...inputs, ...pendingInputs]);
        if (r.inputs.isEmpty) return;
        final n = r.inputs.fold<int>(0, (a, f) => a + f.records.length);
        if (review) {
          pendingInputs.addAll(r.inputs);
          pendingSuggestion = r.suggestion;
          organizerReview = true;
          log('Read ${r.inputs.length} FASTA file(s), $n sequence(s): waiting for confirmation');
          return;
        }
        _commitInputs(r.inputs, r.suggestion);
      }).then((_) {
        if (!review) return reorganize(immediate: true);
      });

  /// The split the "Sample and marker" dialog starts from: the user's, once
  /// confirmed; else the one guessed for the files read.
  OrganizerConfig get organizerStart => organizerConfirmed ? organizer : (pendingSuggestion?.config ?? organizer);

  void _commitInputs(List<FastaInput> added, LayoutSuggestion? s) {
    inputs.addAll(added);
    loadOptionsUsed.add(4);
    final n = added.fold<int>(0, (a, f) => a + f.records.length);
    log('Loaded ${added.length} FASTA file(s), $n sequence(s)');
    loadStatus['1d'] = UiText('loadedFasta', 'Loaded ${added.length} file(s), $n sequence(s)', ['${added.length}', '$n']);
    // Keep the user's split when files are added to a confirmed one.
    if (!organizerConfirmed && s != null) _applySuggestion(s);
  }

  /// Uses [config] (confirmed in the dialog): the files waiting for
  /// confirmation join the others, without the sequences of [exclude]
  /// (positions in [inputs] then [pendingInputs], counted from 0: too short
  /// or turned off), then the sequences are organized and one FASTA per
  /// marker, every sample in it, is written to `01_loci`.
  /// Returns that folder (null when nothing was organized).
  Future<String?> applyOrganizer(OrganizerConfig config, {Set<int> exclude = const {}}) async {
    if (pendingInputs.isNotEmpty) {
      final added = List.of(pendingInputs);
      final s = pendingSuggestion;
      pendingInputs.clear();
      pendingSuggestion = null;
      _commitInputs(added, s);
    }
    if (exclude.isNotEmpty) {
      var i = 0;
      final kept = <FastaInput>[];
      for (final f in inputs) {
        final records = [for (final r in f.records) if (!exclude.contains(i++)) r];
        if (records.isNotEmpty) kept.add(FastaInput(f.fileName, records));
      }
      final removed = exclude.length;
      inputs
        ..clear()
        ..addAll(kept);
      log('Left out $removed sequence(s) (too short or turned off)');
    }
    organizer = config;
    organizerConfirmed = true;
    organizerReview = false;
    await reorganize(immediate: true, confirmed: true);
    if (organized == null || organized!.loci.isEmpty) return null;
    // Loci (target capture, UCEs…) are mostly non-coding: trimming does not
    // keep codons unless the user turns it on.
    if (lociMode) codonAwareTrimming = false;
    lociExportDir = await exportLoci(selectedOnly: false);
    _notify();
    return lociExportDir;
  }

  /// The dialog was cancelled: files waiting for confirmation are dropped.
  void dismissOrganizerReview() {
    if (pendingInputs.isNotEmpty) {
      log('Cancelled: ${pendingInputs.length} FASTA file(s) not added');
      pendingInputs.clear();
      pendingSuggestion = null;
    }
    organizerReview = false;
    _notify();
  }

  Future<void> addDirectory(String path) async {
    final files = await _listFiles(path, fastaExtensions);
    if (files.isEmpty) {
      log('No FASTA files found in $path', error: true);
      return;
    }
    await addFiles(files);
  }

  void _applySuggestion(LayoutSuggestion s) {
    suggestion = s;
    organizer = s.config;
    log('Layout guess: ${s.kind.name} (confidence ${(s.confidence * 100).round()}%)');
    for (final e in s.evidence) {
      log('  • $e');
    }
  }

  void clearInputs() {
    inputs.clear();
    pendingInputs.clear();
    pendingSuggestion = null;
    loadOptionsUsed.remove(4);
    loadStatus.remove('1d');
    organized = null;
    suggestion = null;
    organizerReview = false;
    organizerConfirmed = false;
    organizeProblem = null;
    lociExportDir = null;
    selectedMarkers.removeWhere((m) => !(catalog?.byType.values.any((t) => t.containsKey(m)) ?? false));
    _seenFastaLoci.clear();
    _markersCache = null;
    _notify();
  }

  void updateOrganizer(OrganizerConfig config) {
    organizer = config;
    _notify();
    unawaited(reorganize());
  }

  /// Recomputes the locus × sample matrix in an isolate. Rapid edits are
  /// debounced and stale results discarded, so typing a regex never
  /// freezes the UI.
  Future<void> reorganize({bool immediate = false, bool confirmed = false}) async {
    _organizeDebounce?.cancel();
    if (!immediate) {
      _organizeDebounce = Timer(const Duration(milliseconds: 250), () => reorganize(immediate: true));
      return;
    }
    if (inputs.isEmpty) return;
    final generation = ++_organizeGeneration;
    organizing = true;
    _notify();
    try {
      final result = await _organizeInIsolate(List.of(inputs), organizer);
      if (generation != _organizeGeneration) return;
      if (!ProjectController.plausibleOrganization(result)) {
        organized = null;
        _markersCache = null;
        organizeProblem = '${result.loci.length} markers for ${result.records} sequences';
        log('The sample / marker split gives ${result.loci.length} markers for ${result.records} sequences; '
            'choose which part of the headers is the sample and which the marker', level: LogLevel.warn);
        if (!confirmed) organizerReview = true;
        return;
      }
      organizeProblem = null;
      organized = result;
      _markersCache = null;
      // New FASTA loci start selected; the user's later choices are kept.
      for (final l in result.loci) {
        if (_seenFastaLoci.add(l)) selectedMarkers.add(l);
      }
    } catch (e) {
      log('Organizing failed: $e', error: true);
    } finally {
      if (generation == _organizeGeneration) {
        organizing = false;
        _notify();
      }
    }
  }

  /// Writes one FASTA per FASTA-derived locus plus a provenance table.
  Future<String?> exportLoci({String? targetDir, bool selectedOnly = true}) async {
    final result = organized;
    if (result == null) return null;
    final out = targetDir ?? dir('01_loci');
    final loci = [for (final l in result.loci) if (!selectedOnly || selectedMarkers.contains(l)) l];
    // Hundreds of markers: built and written in one go off the UI thread.
    final n = await _writeLociInIsolate(result, loci, out);
    log('Wrote $n locus FASTA file(s) and splace_locus_mapping.tsv to $out');
    return out;
  }
}
