part of 'project_controller.dart';

/// Steps 1 and 2: GenBank records from NCBI (taxon or marker searches,
/// accessions) and files, the records table and the taxonomy.
extension LoadData on ProjectController {
  /// Name suggestions for unknown genes and /gene vs /product conflicts,
  /// computed once per catalog.
  GeneReview? get geneReview {
    final cat = catalog;
    if (cat == null) return null;
    if (!identical(_geneReviewOf, cat)) {
      _geneReview = reviewGeneNames(records, cat, geneticCode: geneticCode, overrides: geneOverrides, featureOverrides: featureOverrides);
      _geneReviewOf = cat;
    }
    return _geneReview;
  }

  /// Records in the project loaded by step-1 option [option] (`1a`, `1b`,
  /// `1c`).
  int recordsLoadedBy(String option) => records.where((r) => r.loadedBy == option).length;

  OrganelleType get organelle => catalog?.organelle ?? OrganelleType.mt;

  /// Adds the records not loaded yet (by accession), tagged with the
  /// step-1 [option] that brought them; returns how many were added.
  int _mergeRecords(List<GbRecord> incoming, {required String option}) {
    final seen = {for (final r in records) r.accession.trim()};
    var added = 0;
    for (final r in incoming) {
      if (r.accession.trim().isNotEmpty && seen.contains(r.accession.trim())) continue;
      r.loadedBy = option;
      records.add(r);
      seen.add(r.accession.trim());
      added++;
    }
    // New records: their specimens are linked again before step 2, and the
    // taxonomy is fetched again (the new records have none): everything
    // after step 2 waits for it.
    if (added > 0) specimensReviewed = false;
    if (added > 0 && taxonomyResolved) {
      taxonomyResolved = false;
      log('$added new record(s): fetch the taxonomy again (step 2b); the following steps wait for it', level: LogLevel.warn);
    }
    if (added > 0) _rebuildCatalog(newRecords: true);
    return added;
  }

  void _rebuildCatalog({bool newRecords = false}) {
    _relinkSpecimens();
    if (records.isEmpty) {
      catalog = null;
      _markersCache = null;
      return;
    }
    catalog = buildGeneCatalog(records, overrides: geneOverrides, featureOverrides: featureOverrides);
    if (!_geneticCodeTouched) geneticCode = catalog!.organelle == OrganelleType.cp ? 11 : 2;
    // New records need the gene review (unknown names and /gene vs
    // /product conflicts) before the taxonomy.
    if (newRecords) unknownGenesReviewed = catalog!.unknown.isEmpty && (geneReview?.conflicts.isEmpty ?? true);
    _markersCache = null;
  }

  Future<void> addGenBankFiles(List<String> paths) => _task('Reading ${paths.length} GenBank file(s)', (_) async {
        if (paths.isEmpty) return;
        addGenBankRecords(await _loadGenBankInIsolate(paths), files: paths.length);
      });

  /// Option 1c: reads the GenBank files of [paths] for the review; nothing
  /// is added until [addGenBankRecords].
  Future<List<GbRecord>?> readGenBankFiles(List<String> paths) => _task('Reading ${paths.length} GenBank file(s)', (_) async {
        if (paths.isEmpty) return <GbRecord>[];
        final loaded = await _loadGenBankInIsolate(paths);
        log('Read ${loaded.length} GenBank record(s) from ${paths.length} file(s); review before adding');
        if (loaded.isEmpty) {
          loadStatus['1c'] = const UiText('noGenBankRecords', 'No GenBank records found in the selected files');
          log('No GenBank records found in the selected files', level: LogLevel.warn);
        }
        return loaded;
      });

  /// Option 1c: adds the GenBank records chosen in the review (read from
  /// [files] files).
  void addGenBankRecords(List<GbRecord> loaded, {required int files}) {
    final added = _mergeRecords(loaded, option: '1c');
    if (added > 0) loadOptionsUsed.add(3);
    loadStatus['1c'] = UiText(
      'loadedFiles',
      'Loaded ${loaded.length} record(s) from $files file(s)${loaded.length > added ? ' · ${loaded.length - added} already loaded' : ''}',
      ['${loaded.length}', '$files', '${loaded.length - added}'],
    );
    log('Loaded $added GenBank record(s) from $files file(s)'
        '${loaded.length > added ? ' (${loaded.length - added} duplicate accession(s) skipped)' : ''}');
    if (loaded.isEmpty) log('No GenBank records found in the selected files', level: LogLevel.warn);
    _notify();
  }

  /// Files and/or folders: the GenBank and FASTA files among them, told
  /// apart by extension (folders are listed).
  Future<({List<String> genbank, List<String> fasta})> sortPaths(List<String> paths) async {
    final gb = <String>[], fa = <String>[];
    for (final path in paths) {
      if (Directory(path).existsSync()) {
        gb.addAll(await _listFiles(path, genbankExtensions));
        fa.addAll(await _listFiles(path, fastaExtensions));
      } else if (genbankExtensions.contains(p.extension(path).toLowerCase())) {
        gb.add(path);
      } else {
        fa.add(path);
      }
    }
    return (genbank: gb, fasta: fa);
  }

  /// Files and/or folders (drag and drop): GenBank and FASTA are told apart
  /// by extension.
  Future<void> addPaths(List<String> paths) async {
    final s = await sortPaths(paths);
    if (s.genbank.isNotEmpty) await addGenBankFiles(s.genbank);
    if (s.fasta.isNotEmpty) await addFiles(s.fasta);
  }

  Future<void> addGenBankDirectory(String path) async {
    final files = await _listFiles(path, genbankExtensions);
    if (files.isEmpty) {
      log('No GenBank files (.gb, .gbk, .genbank) found in $path', error: true);
      return;
    }
    await addGenBankFiles(files);
  }

  /// Option 1b: the NCBI summaries of the accessions, to review before
  /// the download (null when the lookup failed). Accessions NCBI does not
  /// know are logged.
  Future<List<GenomeCandidate>?> lookUpAccessions(List<String> accessions) {
    final ids = accessions.map((s) => s.trim()).where((s) => s.isNotEmpty).toSet().toList();
    if (ids.isEmpty) return Future.value(<GenomeCandidate>[]);
    final steps = math.max(1, (ids.length / 200).ceil()).toInt();
    return _task(modal: TaskModal(ModalKind.ncbiSearch, '${ids.length} accession(s)')..total = steps, 'Looking up ${ids.length} accession(s) at NCBI', (cancel) async {
      final found = await ncbi.accessionSummaries(ids, cancel: cancel, onProgress: (d, n) => _progress(d, n));
      String bare(String a) => a.toUpperCase().split('.').first;
      final known = {for (final c in found) ...[c.accession.toUpperCase(), bare(c.accession)]};
      final missing = [for (final a in ids) if (!known.contains(a.toUpperCase()) && !known.contains(bare(a))) a];
      if (missing.isNotEmpty) log('Not found at NCBI: ${missing.join(', ')}', source: 'NCBI', level: LogLevel.warn);
      if (found.isEmpty) {
        loadStatus['1b'] = ProjectController._fetchedStatus(0, ids.length, 0);
        modal
          ?..say(loadStatus['1b']!)
          ..failed = true;
        return <GenomeCandidate>[];
      }
      log('NCBI knows ${found.length} of ${ids.length} accession(s); review before downloading', source: 'NCBI');
      // The review dialog replaces the modal right away.
      _modalTimer?.cancel();
      modal = null;
      return found;
    });
  }

  /// Option 1b: downloads the records chosen in the review.
  Future<void> importAccessions(List<GenomeCandidate> selected) => _task('Fetching GenBank records from NCBI', (cancel) async {
        await _download([for (final c in selected) c.id], cancel, label: selected.map((c) => c.accession).join(', '), option: '1b');
        if (records.isNotEmpty) loadOptionsUsed.add(2);
      }, modal: TaskModal(ModalKind.ncbiFetch, '${selected.length}')..total = selected.length);

  /// Option 2: fetch accession numbers from NCBI.
  Future<void> fetchAccessions(String text) {
    final ids = text.split(RegExp(r'[\s,;]+')).map((s) => s.trim()).where((s) => s.isNotEmpty).toSet().toList();
    if (ids.isEmpty) return Future.value();
    return _task('Fetching GenBank records from NCBI', (cancel) async {
      await _download(ids, cancel, label: ids.join(', '), option: '1b');
      if (records.isNotEmpty) loadOptionsUsed.add(2);
    },
        modal: TaskModal(ModalKind.ncbiFetch, '${ids.length}')..total = ids.length);
  }

  /// Fetches [ids] from NCBI for step-1 [option]; its status says how
  /// many came.
  Future<({int fetched, int added})> _download(List<String> ids, CancelToken cancel, {required String label, required String option}) async {
    log('Fetching ${ids.length} record(s) from NCBI${ncbi.hasKey ? ' with API key' : ''}…', source: 'NCBI');
    final r = await ncbi.fetchGenBank(
      ids,
      cancel: cancel,
      onProgress: (d, t, current) => _progress(d, t, current),
      onRecord: (r) => modal
        ?..species = r.organism
        ..voucher = [?r.voucher, r.accession].join(' · '),
      log: (m) => log(m, source: 'NCBI'),
    );
    final added = _mergeRecords(r.records, option: option);
    loadStatus[option] = ProjectController._fetchedStatus(r.records.length, ids.length, added);
    modal?.say(loadStatus[option]!);
    modal?.failed = r.records.isEmpty;
    log('Loaded $added new record(s); ${r.failed.isEmpty ? 'no failures' : 'failed: ${r.failed.join(', ')}'}',
        source: 'NCBI', level: r.failed.isEmpty ? LogLevel.success : LogLevel.warn);
    return (fetched: r.records.length, added: added);
  }

  /// Option 1: search NCBI by taxon; returns the genomes to review before
  /// importing (null when the search failed).
  Future<List<GenomeCandidate>?> searchGenomes(GenomeSearch search) =>
      _task(modal: TaskModal(ModalKind.ncbiSearch, search.taxon)..total = 2, 'Searching NCBI for ${search.taxon}', (cancel) async {
        log('Query: ${search.term}', source: 'NCBI');
        // Steps: the search, then one summary request per 200 ids.
        // Every match (no cap): the ids come 10,000 per request.
        final found = await ncbi.searchGenomes(search, cancel: cancel, onPage: (d, n) => modal?.current = '$d / $n ids');
        if (cancel.isCancelled) return <GenomeCandidate>[];
        final ids = found.ids;
        log('NCBI: ${found.count} record(s) match; ${ids.length} id(s) received', source: 'NCBI');
        _progress(1, 1 + math.max(1, (ids.length / 200).ceil()).toInt());
        if (ids.isEmpty) {
          loadStatus['1a'] = UiText('noGenomes', 'No records found for ${search.taxon}', [search.taxon]);
          log(loadStatus['1a']!.en, source: 'NCBI', level: LogLevel.warn);
          modal
            ?..say(loadStatus['1a']!)
            ..failed = true;
          return <GenomeCandidate>[];
        }
        modal?.current = '${ids.length} ids';
        final steps = 1 + math.max(1, (ids.length / 200).ceil()).toInt();
        final candidates = await ncbi.summaries(ids, cancel: cancel, onProgress: (d, _) => _progress(1 + d, steps));
        _progress(steps, steps);
        final complete = candidates.where((c) => c.classification == GenomeClass.complete).length;
        loadStatus['1a'] = UiText('foundGenomes', 'Found ${candidates.length} genome(s) ($complete complete); review before importing', ['${candidates.length}', '$complete']);
        log(loadStatus['1a']!.en, source: 'NCBI');
        // The review dialog replaces the modal right away.
        _modalTimer?.cancel();
        modal = null;
        return candidates;
      });

  /// Option 1 for individual markers: one NCBI query per marker (SynGenes
  /// names) and, for COI and the chloroplast barcodes, the public records
  /// of BOLD Systems; the records found, each tagged with its markers and
  /// its source, to review.
  Future<List<GenomeCandidate>?> searchMarkers(MarkerSearch search) => _task(
          modal: TaskModal(ModalKind.ncbiSearch, '${search.taxon} · ${search.genes.join(', ')}')
            ..total = search.genes.length + 1 + (search.boldGenes.isEmpty ? 0 : 1),
          'Searching NCBI${search.boldGenes.isEmpty ? '' : ' and BOLD'} for ${search.genes.join(', ')} of ${search.taxon}', (cancel) async {
        final steps = search.genes.length + 1 + (search.boldGenes.isEmpty ? 0 : 1);
        // One card per step: each marker's query, the summaries, BOLD and
        // the specimens found.
        final found = MarkerSearchProgress();
        modal?.markerSearch = found;
        lastMarkerSearch = found;
        for (final g in [...search.genes, MarkerSearchProgress.summaries, if (search.boldGenes.isNotEmpty) MarkerSearchProgress.bold, MarkerSearchProgress.specimens]) {
          modal?.items[g] = ModalItem();
        }
        final byId = <String, Set<String>>{};
        final counts = <String, int>{};
        for (final (i, gene) in search.genes.indexed) {
          if (cancel.isCancelled) break;
          modal?.current = gene;
          _item(gene, state: ItemState.running);
          final result = await ncbi.searchTermCounted(search.termFor(gene), retmax: MarkerSearchProgress.limit, cancel: cancel);
          final ids = result.ids;
          counts[gene] = found.found[gene] = ids.length;
          // More records than the search keeps: said, never silent.
          if (result.count > ids.length) {
            found.truncated[gene] = result.count;
            log('$gene: NCBI has ${result.count} records; only the first ${ids.length} were kept (search limit). '
                'Search a lower rank to get them all',
                source: 'NCBI', level: LogLevel.warn);
          }
          for (final id in ids) {
            (byId[id] ??= {}).add(gene);
          }
          _item(gene, state: ItemState.done, progress: 1);
          log('$gene: ${ids.length} record(s)', source: 'NCBI');
          _progress(i + 1, steps, gene);
        }
        final candidates = <GenomeCandidate>[];
        if (byId.isNotEmpty) {
          final ids = byId.keys.toList();
          found.toRead = ids.length;
          _item(MarkerSearchProgress.summaries, state: ItemState.running);
          candidates.addAll(await ncbi.summaries(ids, cancel: cancel, onProgress: (d, n) {
            found.read = math.min(d * 200, ids.length);
            _item(MarkerSearchProgress.summaries, progress: n == 0 ? 0 : d / n);
          }));
          for (final c in candidates) {
            c.markers.addAll(byId[c.id] ?? const {});
          }
          found
            ..read = ids.length
            ..records = candidates.length
            ..species = {for (final c in candidates) c.species.toLowerCase()}.length;
          _item(MarkerSearchProgress.summaries, state: ItemState.done, progress: 1);
          log('NCBI summaries: ${candidates.length} record(s) of ${found.species} species', source: 'NCBI');
        } else {
          _item(MarkerSearchProgress.summaries, state: ItemState.skipped, progress: 1);
        }
        _progress(search.genes.length + 1, steps);
        var boldNote = '', boldState = 'none';
        if (search.boldGenes.isNotEmpty && !cancel.isCancelled) {
          modal?.current = 'BOLD Systems';
          _item(MarkerSearchProgress.bold, state: ItemState.running);
          try {
            final bold = await _searchBold(search, candidates, cancel);
            found
              ..boldOnly = bold.added
              ..boldShared = bold.shared;
            boldNote = '; BOLD: ${bold.added} only in BOLD, ${bold.shared} also in GenBank';
            boldState = 'ok';
            _item(MarkerSearchProgress.bold, state: ItemState.done, progress: 1);
          } catch (e) {
            if (e is BoldCancelled) rethrow;
            boldNote = '; BOLD could not be searched';
            boldState = 'failed';
            _item(MarkerSearchProgress.bold, state: ItemState.failed, progress: 1);
            log('BOLD Systems could not be searched: $e', source: 'BOLD', level: LogLevel.warn);
          }
          _progress(steps, steps);
        }
        // Specimens whose records of different markers share a voucher,
        // sample code or haplotype (what the review checks first).
        final byKey = {for (final c in candidates) c.id: c};
        final shared = [
          for (final s in linkSpecimens([for (final c in candidates) SpecimenItem(c.id, c.species.isEmpty ? c.accession : c.species, c.ids)]))
            if (s.link != SpecimenLink.none && {for (final k in s.keys) ...byKey[k]!.markers}.length > 1) s,
        ];
        found
          ..shared = shared.length
          ..sharedSpecies = {for (final s in shared) s.species.toLowerCase()}.length;
        _item(MarkerSearchProgress.specimens, state: candidates.isEmpty ? ItemState.skipped : ItemState.done, progress: 1);
        if (candidates.isNotEmpty) {
          log('Specimens: ${shared.length} with records of several markers sharing voucher, sample code or haplotype '
              '(${found.sharedSpecies} of ${found.species} species)',
              source: 'NCBI');
        }
        if (candidates.isEmpty) {
          loadStatus['1a'] = UiText('noMarkers', 'No records of ${search.genes.join(', ')} found for ${search.taxon}', [search.genes.join(', '), search.taxon]);
          log(loadStatus['1a']!.en, source: 'NCBI', level: LogLevel.warn);
          modal
            ?..say(loadStatus['1a']!)
            ..failed = true;
          return <GenomeCandidate>[];
        }
        final countsText = counts.entries.map((e) => '${e.key} ${e.value}').join(', ');
        loadStatus['1a'] = UiText('foundMarkers', 'Found ${candidates.length} record(s): $countsText$boldNote; review before importing',
            ['${candidates.length}', countsText, '${found.boldOnly}', '${found.boldShared}', boldState]);
        log(loadStatus['1a']!.en, source: 'NCBI');
        _modalTimer?.cancel();
        modal = null;
        return candidates;
      });

  /// Adds the BOLD records of [search] to [candidates]: a record BOLD
  /// mirrors from GenBank marks the NCBI one (NCBI + BOLD); the others
  /// become candidates of their own, imported from BOLD.
  Future<({int added, int shared})> _searchBold(MarkerSearch search, List<GenomeCandidate> candidates, CancelToken cancel) async {
    final terms = await boldPortal.taxonTerms(search.boldNames, cancel: cancel);
    final skipped = search.boldNames.where((n) => !terms.any((t) => t.toLowerCase().endsWith(':${n.toLowerCase()}'))).toList();
    if (skipped.isNotEmpty) log('BOLD does not hold as a taxon: ${skipped.join(', ')}', source: 'BOLD');
    if (terms.isEmpty) {
      log('BOLD Systems: no taxon matches ${search.taxon}', source: 'BOLD', level: LogLevel.warn);
      return (added: 0, shared: 0);
    }
    log('BOLD query: ${terms.join(';')} · markers ${search.boldCodes.join(', ')}', source: 'BOLD');
    final counts = await boldPortal.markerCounts(terms, cancel: cancel);
    final total = counts.values.fold(0, (a, b) => a + b);
    final wanted = search.boldCodes.fold(0, (a, c) => a + (counts[c] ?? 0));
    if (wanted == 0) {
      log('BOLD Systems: no public ${search.boldCodes.join('/')} records for ${search.taxon}', source: 'BOLD');
      return (added: 0, shared: 0);
    }
    if (total > BoldPortal.maxRecords) {
      log('BOLD Systems: $total records for ${search.taxon} is too many to download; search a lower rank', source: 'BOLD', level: LogLevel.warn);
      return (added: 0, shared: 0);
    }
    final rows = await boldPortal.records(terms, search.boldCodes, cancel: cancel);
    final byAccession = {for (final c in candidates) c.accession.replaceFirst(RegExp(r'\.\d+$'), ''): c};
    // A specimen with several markers (rbcL and matK): one record each.
    final perSpecimen = <String, int>{};
    for (final r in rows) {
      perSpecimen.update(r.processId, (v) => v + 1, ifAbsent: () => 1);
    }
    var added = 0, shared = 0;
    // A species searched with its synonyms: the records BOLD files under a
    // synonym take the accepted name (as NCBI does), or each name would
    // become a species of its own.
    final accepted = isSpeciesName(search.taxon) ? search.taxon.trim() : null;
    final synonyms = {for (final n in search.synonyms) n.toLowerCase()};
    for (final found in rows) {
      final r = accepted != null && found.name.toLowerCase() != accepted.toLowerCase() && synonyms.contains(found.name.toLowerCase())
          ? found.renamed(accepted)
          : found;
      final gene = r.gene;
      if (gene == null || !search.boldGenes.contains(gene) || r.sequence.length < 100) continue;
      final mirror = byAccession[r.insdc.replaceFirst(RegExp(r'\.\d+$'), '')];
      if (r.insdc.isNotEmpty && mirror != null) {
        mirror
          ..sources.add('BOLD')
          ..boldId ??= r.processId
          ..bin ??= r.bin.isEmpty ? null : r.bin
          ..country ??= r.country.isEmpty ? null : r.country;
        shared++;
        continue;
      }
      final acc = (perSpecimen[r.processId] ?? 1) > 1 ? '${r.processId}_${r.markerCode}' : r.processId;
      final rec = boldToGbRecord(r, accession: acc);
      candidates.add(GenomeCandidate(
        id: 'bold:$acc',
        accession: acc,
        title: rec.definition,
        species: r.name,
        description: rec.definition,
        filedAs: r.boldName.isEmpty ? null : r.boldName,
      )
        ..length = r.sequence.length
        ..markers.add(gene)
        ..sources.remove('NCBI')
        ..sources.add('BOLD')
        ..genbank = r.insdc.isEmpty ? null : r.insdc
        ..boldRecord = rec
        ..boldId = r.processId
        ..bin = r.bin.isEmpty ? null : r.bin
        ..country = r.country.isEmpty ? null : r.country
        // BOLD's sample id is the voucher of its GenBank records.
        ..ids = SpecimenIds(voucher: r.sampleId.isEmpty ? null : r.sampleId));
      added++;
    }
    log('BOLD Systems: ${rows.length} record(s) of ${search.boldCodes.join('/')}; $added only in BOLD, $shared already in GenBank', source: 'BOLD');
    return (added: added, shared: shared);
  }

  /// Imports the records of a marker search and joins them by taxon.
  Future<void> importMarkers(List<GenomeCandidate> selected, MarkerSearch search) async {
    final fromBold = [for (final c in selected) ?c.boldRecord];
    final fromNcbi = [for (final c in selected) if (c.boldRecord == null) c.id];
    await _task('Importing ${selected.length} record(s) of ${search.taxon}', (cancel) async {
      final got = fromNcbi.isEmpty ? (fetched: 0, added: 0) : await _download(fromNcbi, cancel, label: search.taxon, option: '1a');
      if (fromBold.isNotEmpty) {
        // Saved as GenBank files, so the project keeps what was imported.
        final dir = Directory(p.join(this.dir('00_ncbi'), 'bold'))..createSync(recursive: true);
        for (final r in fromBold) {
          File(p.join(dir.path, '${r.accession.replaceAll(RegExp(r'[^A-Za-z0-9_.-]'), '_')}.gb')).writeAsStringSync(writeGenBank(r));
        }
        final added = _mergeRecords(fromBold, option: '1a');
        log('Loaded $added record(s) from BOLD Systems → ${dir.path}', source: 'BOLD', level: LogLevel.success);
        // NCBI and BOLD together.
        loadStatus['1a'] = ProjectController._fetchedStatus(got.fetched + fromBold.length, selected.length, got.added + added);
        modal?.say(loadStatus['1a']!);
      }
    }, modal: TaskModal(ModalKind.ncbiFetch, search.taxon)..total = selected.length);
    if (records.isEmpty) return;
    loadOptionsUsed.add(1);
    // The queries come from SynGenes: kept for the methods text and saved
    // with the project so they can be reported or repeated.
    markerSearches.add((search: search, records: selected.length));
    try {
      final file = File(p.join(dir('00_ncbi'), 'marker_queries.txt'));
      file.writeAsStringSync(
        '# ${DateTime.now().toIso8601String()} · ${search.taxon} · ${selected.length} record(s) imported\n'
        '# Entrez (nuccore) queries built from the SynGenes names of each marker\n${search.preview}\n\n',
        mode: FileMode.append,
      );
      log('Marker queries saved → ${file.path}');
    } catch (e) {
      log('Could not save the marker queries: $e', level: LogLevel.warn);
    }
    // Steps 3 and 4 start with what was searched: CDS and/or rRNA, and
    // the searched markers selected.
    final rna = RegExp(r'^(12S|16S|rrn)', caseSensitive: false);
    for (final g in search.genes) {
      featureTypes.add(rna.hasMatch(g) ? 'rRNA' : 'CDS');
    }
    _markersCache = null;
    selectedMarkers.addAll(search.genes.where((g) => catalog?.byType.values.any((t) => t.containsKey(g)) ?? false));
    _notify();
    if (!onePerTaxonMode) {
      setOnePerTaxon(true);
      log('Individual markers: one sample per species (FASTA header family_species; the longest sequence of each marker is kept)',
          level: LogLevel.success);
    }
  }

  Future<void> importGenomes(List<GenomeCandidate> selected, String taxon) =>
      _task('Importing ${selected.length} genome(s) of $taxon', (cancel) async {
        await _download([for (final c in selected) c.id], cancel, label: taxon, option: '1a');
        if (records.isNotEmpty) loadOptionsUsed.add(1);
      }, modal: TaskModal(ModalKind.ncbiFetch, taxon)..total = selected.length);

  void clearRecords() {
    records.clear();
    markerSearches.clear();
    manualSpecimens.clear();
    specimensReviewed = true;
    loadOptionsUsed.removeAll(const [1, 2, 3]);
    loadStatus
      ..remove('1a')
      ..remove('1b')
      ..remove('1c');
    selectedMarkers.removeWhere((m) => !(organized?.loci.contains(m) ?? false));
    duplicateChoices.clear();
    geneOverrides.clear();
    featureOverrides.clear();
    speciesIds.clear();
    featureTypes.clear();
    taxonomyResolved = false;
    if (onePerTaxonMode) setOnePerTaxon(false);
    _rebuildCatalog();
    log('All GenBank records cleared');
    _notify();
  }

  void removeRecord(GbRecord r) {
    records.remove(r);
    _forgetRecords([r]);
    _rebuildCatalog();
    log('Removed ${r.organismName} (${r.accession})');
    _notify();
  }

  /// What was kept per record (specimen links, gene fixes, copy choices,
  /// identifications) goes with the record: nothing is left behind to
  /// skew counts or come back if the accession is loaded again.
  void _forgetRecords(Iterable<GbRecord> gone) {
    final acc = {for (final r in gone) r.accession};
    if (acc.isEmpty) return;
    String before(String key, String sep) {
      final i = key.lastIndexOf(sep);
      return i < 0 ? key : key.substring(0, i);
    }

    manualSpecimens.removeWhere((k, _) => acc.contains(k));
    featureOverrides.removeWhere((k, _) => acc.contains(before(k, '#')));
    duplicateChoices.removeWhere((k, _) => acc.contains(before(k, '::')));
    speciesIds.removeWhere((k, _) => acc.contains(k));
  }

  /// Records without any protein-coding or rRNA gene SPLACE can name, with
  /// their feature counts (to explain why).
  List<({GbRecord record, int pcgs, int rrnas, int trnas})> get recordsWithoutMarkers {
    final cat = catalog;
    if (cat == null) return const [];
    return [
      for (var ri = 0; ri < records.length; ri++)
        if (!cat.recordGenes[ri].keys.any((fi) => const {'CDS', 'rRNA'}.contains(records[ri].features[fi].type)))
          (record: records[ri], pcgs: records[ri].featureCounts.pcgs, rrnas: records[ri].featureCounts.rrnas, trnas: records[ri].featureCounts.trnas),
    ];
  }

  void removeRecords(Iterable<GbRecord> gone) {
    final set = gone.toSet();
    records.removeWhere(set.contains);
    _forgetRecords(set);
    _rebuildCatalog();
    log('Removed ${set.length} record(s) without markers: ${set.map((r) => r.accession).join(', ')}');
    _notify();
  }

  /// [looked] is true when a source was asked in the dialog: its answer
  /// ([taxon], null when nothing was found) replaces the conservation
  /// category and the SALVE sheet of an earlier source.
  void editRecord(GbRecord r, {required String organism, TaxonomyRanks? ranks, bool looked = false, TaxonInfo? taxon}) {
    r.editedOrganism = organism.trim() == r.organism ? null : organism.trim();
    _relinkSpecimens();
    if (ranks != null) {
      r.ranks = ranks;
      r.editedFamily = ranks.family.isEmpty ? null : ranks.family;
    }
    if (looked) {
      r.conservation = taxon?.status;
      r.salve = taxon?.salve;
    }
    _markersCache = null;
    log('Edited ${r.accession}: ${r.organismName}');
    _notify();
  }

  void setTaxonomySource(TaxonomySource v) {
    taxonomySource = v;
    _changed(save: true);
  }

  String get _sourceLabel => switch (taxonomySource) {
        TaxonomySource.gbif => 'GBIF',
        TaxonomySource.ncbi => 'NCBI',
        TaxonomySource.salve => 'SALVE',
      };

  /// The answer of one source replaces everything an earlier source left
  /// (ranks, family, conservation category, SALVE sheet).
  void _applyTaxon(GbRecord r, TaxonInfo t) {
    r.ranks = t.toRanks();
    r.editedFamily = t.family.isEmpty ? null : t.family;
    r.conservation = t.status;
    r.salve = t.salve;
  }

  /// Before a fetch: what an earlier source left is cleared, so a species
  /// the new source does not find is not shown with the old ranks.
  void _clearFetchedTaxon(GbRecord r) {
    if (!r.ranks.isEmpty && r.editedFamily == r.ranks.family) r.editedFamily = null;
    r.ranks = const TaxonomyRanks();
    r.conservation = null;
    r.salve = null;
  }

  /// "Fetch Taxonomy": ranks for every distinct species name from GBIF,
  /// NCBI Taxonomy (the records' taxon ids) or a SALVE table.
  Future<void> fetchTaxonomy() => _task('Fetching taxonomy from $_sourceLabel', (cancel) async {
        final source = _sourceLabel;
        final bySpecies = <String, List<GbRecord>>{};
        for (final r in records) {
          if (r.organismName.isNotEmpty) bySpecies.putIfAbsent(r.organismName, () => []).add(r);
        }
        final names = bySpecies.keys.toList();
        for (final r in records) {
          _clearFetchedTaxon(r);
        }
        var ok = 0, failed = 0, done = 0, higher = 0;
        // A name found only at a higher rank (genus, family): said once.
        void lower(String name, String used) {
          higher++;
          log('$name: ${identifiedToSpecies(name) ? 'not found as a species' : 'identified to ${openName(name).isFamily ? 'family' : 'genus'} only'}; '
              'taxonomy from $used (the lowest rank $source has)', source: source);
        }
        void miss(String name, [Object? e]) {
          failed++;
          log(
              e == null
                  ? (taxonomySource == TaxonomySource.salve ? 'No SALVE sheet for $name (not assessed as Brazilian fauna)' : 'No $source match for $name')
                  : '$source failed for $name: $e',
              source: source,
              level: LogLevel.warn);
        }

        switch (taxonomySource) {
          case TaxonomySource.gbif:
            for (var i = 0; i < names.length; i += 5) {
              if (cancel.isCancelled) break;
              await Future.wait(names.sublist(i, math.min(i + 5, names.length)).map((name) async {
                try {
                  // From the lowest rank: the species, then its genus (a
                  // name like "Boana sp." asks the genus alone).
                  TaxonInfo? t;
                  for (final q in taxonomyQueries(name)) {
                    t = await ncbi.gbif(q);
                    if (t != null) {
                      if (q != name) lower(name, q);
                      break;
                    }
                  }
                  if (t == null) {
                    miss(name);
                  } else {
                    ok++;
                    for (final r in bySpecies[name]!) {
                      _applyTaxon(r, t);
                    }
                  }
                } catch (e) {
                  miss(name, e);
                }
                _progress(++done, names.length, name);
              }));
            }
          case TaxonomySource.ncbi:
            // Taxon ids from /db_xref, a name search otherwise.
            final idOf = <String, String>{};
            for (final name in names) {
              if (cancel.isCancelled) break;
              var id = bySpecies[name]!.map((r) => r.taxId).whereType<String>().firstOrNull;
              try {
                // From the lowest rank: the name, then its genus.
                for (final q in taxonomyQueries(name)) {
                  if (id != null) break;
                  id = await ncbi.ncbiTaxId(q);
                  if (id != null && q != name) lower(name, q);
                }
              } catch (e) {
                log('NCBI Taxonomy search failed for $name: $e', source: source, level: LogLevel.warn);
              }
              if (id != null) idOf[name] = id;
              _progress(++done, names.length * 2, name);
            }
            final info = await ncbi.ncbiTaxonomy(idOf.values.toSet().toList());
            for (final name in names) {
              final t = info[idOf[name]];
              if (t == null) {
                miss(name);
              } else {
                ok++;
                for (final r in bySpecies[name]!) {
                  _applyTaxon(r, t);
                }
              }
              _progress(++done, names.length * 2, name);
            }
          case TaxonomySource.salve:
            // Brazilian fauna only: species without a sheet are reported.
            // Three species at a time (each sheet is ten requests).
            for (var i = 0; i < names.length; i += 3) {
              if (cancel.isCancelled) break;
              await Future.wait(names.sublist(i, math.min(i + 3, names.length)).map((name) async {
                // SALVE has species sheets only: a name identified to genus
                // keeps the family of its GenBank lineage.
                if (!identifiedToSpecies(name)) {
                  log('$name: identified to genus only; SALVE has species sheets only, so the family comes from the GenBank lineage',
                      source: source, level: LogLevel.warn);
                  failed++;
                  _progress(++done, names.length, name);
                  return;
                }
                try {
                  final t = await ncbi.salve(name, cancel: cancel);
                  if (t == null) {
                    miss(name);
                  } else {
                    ok++;
                    for (final r in bySpecies[name]!) {
                      _applyTaxon(r, t);
                    }
                  }
                } on CancelledException {
                  return;
                } catch (e) {
                  miss(name, e);
                }
                _progress(++done, names.length, name);
              }));
            }
        }
        taxonomyResolved = true;
        _markersCache = null;
        final summary = 'Taxonomy fetched: $ok/${names.length} species${higher > 0 ? ' ($higher at genus or family level)' : ''}${failed > 0 ? ', $failed not found' : ''}'
            '${failed > 0 && taxonomySource == TaxonomySource.salve ? ' (SALVE only assesses species of the Brazilian fauna)' : ''}'
            '${names.length < records.length ? ' (${names.length} unique names for ${records.length} records)' : ''}';
        modal?.say(UiText('taxonomyDone', summary, [
          '$ok',
          '${names.length}',
          '$failed',
          taxonomySource == TaxonomySource.salve ? '1' : '0',
          '${names.length}',
          '${records.length}',
        ]));
        log(summary, source: source, level: LogLevel.success);
      }, modal: TaskModal(ModalKind.taxonomy, _sourceLabel));

  /// Taxonomy of one name with the selected source (edit dialog).
  /// The taxonomy of [species] from [source] (the source chosen in 2b
  /// when not given).
  Future<TaxonInfo?> lookupTaxonomy(GbRecord r, String species, {TaxonomySource? source}) async {
    try {
      switch (source ?? taxonomySource) {
        case TaxonomySource.gbif:
          return await ncbi.gbif(species);
        case TaxonomySource.ncbi:
          final id = species == r.organism ? (r.taxId ?? await ncbi.ncbiTaxId(species)) : await ncbi.ncbiTaxId(species);
          return id == null ? null : (await ncbi.ncbiTaxonomy([id]))[id];
        case TaxonomySource.salve:
          return await ncbi.salve(species);
      }
    } catch (e) {
      log('$_sourceLabel failed for $species: $e', source: _sourceLabel, level: LogLevel.warn);
      return null;
    }
  }

  void skipTaxonomy() {
    taxonomyResolved = true;
    log('Taxonomy skipped; using the names in the GenBank records');
    _notify();
  }

  void setColumnVisible(String column, bool visible) {
    visible ? hiddenColumns.remove(column) : hiddenColumns.add(column);
    _changed(save: true);
  }
}
