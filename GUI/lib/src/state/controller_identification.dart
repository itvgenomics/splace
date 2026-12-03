part of 'project_controller.dart';

/// Species identification of the records (GenBank BLAST and BOLD), DNA
/// barcoding of FASTA samples and identification of tree tips.
extension Identification on ProjectController {
  /// Standard CDS/rRNA markers found in the records, with how many records
  /// carry each, for the identification setup.
  Map<String, int> get identificationMarkers {
    final cat = catalog;
    if (cat == null) return const {};
    final out = <String, int>{};
    for (final type in const ['CDS', 'rRNA']) {
      for (final g in cat.byType[type]?.values ?? const <GeneSummary>[]) {
        if (isKnownGeneName(g.name)) out[g.name] = g.byRecord.length;
      }
    }
    return Map.fromEntries(out.entries.toList()..sort((a, b) => b.value != a.value ? b.value - a.value : a.key.compareTo(b.key)));
  }

  /// Nucleotide sequence of [gene] in each record (first copy).
  Map<String, Map<String, String>> _geneSequences(List<String> genes) {
    final cat = catalog!;
    final out = <String, Map<String, String>>{};
    for (var ri = 0; ri < records.length; ri++) {
      final r = records[ri];
      for (final e in cat.recordGenes[ri].entries) {
        if (!genes.contains(e.value)) continue;
        final byGene = out.putIfAbsent(r.accession, () => {});
        if (byGene.containsKey(e.value)) continue;
        final seq = extractLocation(r.sequence, r.features[e.key].location);
        if (seq.isNotEmpty) byGene[e.value] = seq;
      }
    }
    return out;
  }

  File get _idCacheFile => File(p.join(documentsDir, 'cache', 'species_id.json'));

  Map<String, List<IdHit>> get _speciesIdCache {
    if (_idCache != null) return _idCache!;
    final cache = <String, List<IdHit>>{};
    try {
      if (_idCacheFile.existsSync()) {
        final json = jsonDecode(_idCacheFile.readAsStringSync()) as Map<String, dynamic>;
        for (final e in json.entries) {
          if (SpeciesIdentifier.staleCacheKey(e.key)) continue;
          cache[e.key] = [for (final h in e.value as List) IdHit.fromJson((h as Map).cast<String, dynamic>())];
        }
      }
    } catch (e) {
      debugPrint('Species identification cache could not be read: $e');
    }
    return _idCache = cache;
  }

  Future<void> _saveSpeciesIdCache() async {
    final cache = _idCache;
    if (cache == null) return;
    await _idCacheFile.parent.create(recursive: true);
    await _idCacheFile.writeAsString(jsonEncode({
      for (final e in cache.entries)
        e.key: [
          for (final (i, h) in (List.of(e.value)..sort((a, b) => b.identity.compareTo(a.identity))).indexed) h.toJson(withAlignment: i < ProjectController._cachedAlignments),
        ],
    }));
  }

  /// The alignment of a BOLD hit with [query]: BOLD returns where they
  /// align, not the aligned sequences, so the hit's sequence is fetched
  /// from the BOLD portal (by process id) and that stretch is aligned to
  /// the query here. Kept in the hit (and the cache) once done.
  Future<void> loadBoldAlignment(IdHit hit, String query) async {
    if (hit.hasAlignment || hit.source != IdSource.bold) return;
    final rows = await boldPortal.records(['ids:processid:${hit.accession}'], const {});
    if (rows.isEmpty) throw StateError('BOLD has no public sequence for ${hit.accession}');
    final code = hit.title.split(' · ').elementAtOrNull(1) ?? '';
    final rec = rows.where((r) => r.markerCode == code).firstOrNull ?? (rows.toList()..sort((a, b) => b.sequence.length - a.sequence.length)).first;
    final subject = rec.sequence.toUpperCase();
    String cut(String s, int from, int to) {
      final a = (from - 1).clamp(0, s.length), b = to.clamp(a, s.length);
      return from > 0 && to >= from ? s.substring(a, b) : s;
    }

    final q = cut(query.toUpperCase(), hit.qFrom, hit.qTo);
    var h = hit.reversed ? reverseComplement(cut(subject, hit.sTo, hit.sFrom)) : cut(subject, hit.sFrom, hit.sTo);
    if (h.isEmpty) h = subject;
    final (qa, ha) = await Isolate.run(() => alignPair(q, h));
    hit
      ..qseq = qa
      ..hseq = ha;
    await _saveSpeciesIdCache();
  }

  void setSpeciesIdOptions(SpeciesIdOptions o) {
    speciesIdOptions = o;
    _applySameSpeciesIdentity();
    _saveSettings();
    _notify();
  }

  /// Every identification read at the chosen same-species identity (the
  /// answers themselves do not change, so nothing is queried again).
  void _applySameSpeciesIdentity() {
    final t = speciesIdOptions.sameSpeciesIdentity;
    for (final r in [...speciesIds.values, ...barcodeIds.values, for (final m in tipIds.values) ...m.values]) {
      r.minIdentity = t;
    }
  }

  /// How many queries for [genes] are already in the cache, per source
  /// (GenBank, BOLD) and how many would be sent.
  ({int cached, int total}) speciesIdCacheCoverage(List<String> genes) {
    final cache = _speciesIdCache;
    var cached = 0, total = 0;
    final seqs = catalog == null ? const <String, Map<String, String>>{} : _geneSequences(genes);
    for (final e in seqs.entries) {
      for (final g in e.value.entries) {
        if (g.value.length < 100) continue;
        for (final s in [IdSource.genbank, if (speciesIdOptions.boldAccepts(g.key)) IdSource.bold]) {
          total++;
          if (cache.containsKey(SpeciesIdentifier.cacheKey(s, e.key, g.key, g.value, speciesIdOptions))) cached++;
        }
      }
    }
    return (cached: cached, total: total);
  }

  int get speciesIdCacheSize => _speciesIdCache.length;

  Future<void> clearSpeciesIdCache() async {
    _idCache = {};
    try {
      if (_idCacheFile.existsSync()) await _idCacheFile.delete();
    } catch (_) {}
    log('Species identification cache cleared');
    _notify();
  }

  /// Sends [genes] of every record to GenBank (BLAST) and COI to BOLD;
  /// answers already in the cache are reused.
  Future<bool> identifySpecies(List<String> genes) async {
    if (catalog == null || genes.isEmpty) return false;
    final o = speciesIdOptions;
    final toBold = genes.any(o.boldAccepts);
    final ok = await _task('Identifying species with GenBank${toBold ? ' and BOLD' : ''} (${genes.join(', ')})', (cancel) async {
      // The bar is the mean of the sources in use (BOLD only with its markers).
      final share = {IdSource.genbank: 0.0, if (toBold) IdSource.bold: 0.0};
      final id = SpeciesIdentifier(
        options: o,
        onStatus: (m) {
          modal?.current = m;
          _notify();
        },
        onProgress: (source, f) {
          share[source] = f;
          final mean = share.values.fold(0.0, (a, v) => a + v) / share.length;
          _progress((mean * 1000).round(), 1000);
        },
      );
      try {
        log('Species identification: ${records.length} record(s), genes ${genes.join(', ')}; '
            'GenBank BLAST (${o.blastProgram}, ${o.blastDatabase}, e ≤ ${o.expect}, ${o.hitlistSize} hits${o.entrezQuery.trim().isEmpty ? '' : ', ${o.entrezQuery.trim()}'})'
            '${toBold ? ' and BOLD ID engine (${o.boldDatabase}, ≥ ${(o.boldMinIdentity * 100).round()} %, ${o.boldMaxHits} hits)' : ''}');
        final cache = _speciesIdCache;
        try {
          speciesIds = await id.identify(records, _geneSequences(genes),
              cancel: cancel, log: (m) => log(m, level: LogLevel.warn), cache: cache);
        } finally {
          // Answers received before a cancel or failure are kept too.
          await _saveSpeciesIdCache();
        }
        modal?.current = 'GBIF synonyms';
        await _mergeIdSynonyms(speciesIds.values);
        if (id.reused > 0) log('Species identification: ${id.reused} quer${id.reused == 1 ? 'y' : 'ies'} reused from the cache, ${id.sent} sent');
        speciesIdGenes = genes;
        speciesIdFailures = Map.of(id.failures);
        final disagree = speciesIds.values.where((r) => r.disagrees).length;
        modal?.say(UiText(
          'speciesIdDone',
          '$disagree of ${speciesIds.length} record(s) may be misidentified${id.reused == 0 ? '' : ' · ${id.reused} result(s) reused from the cache'}',
          ['$disagree', '${speciesIds.length}', '${id.reused}'],
        ));
        log(modal!.result!, level: disagree == 0 ? LogLevel.success : LogLevel.warn);
        return true;
      } finally {
        id.close();
      }
    }, modal: TaskModal(ModalKind.speciesId, genes.join(', ')));
    return ok ?? false;
  }

  /// Writes every record as a corrected GenBank file (one per record,
  /// `<accession>_<Genus_species>.gb`) in [folder] and in the project's
  /// `00_genbank_corrected`: the organism as identified or edited, the
  /// lineage from the taxonomy, and the gene names standardized by SynGenes
  /// (the original name kept in a /note). [version] is SPLACE's, for the
  /// COMMENT. Returns the number of files written.
  /// Every record in one zip at [zipPath] (a copy of the files goes to the
  /// project folder).
  Future<int?> exportCorrectedGenBank(String zipPath, {required String version}) => _task('Exporting corrected GenBank', (cancel) async {
        final cat = catalog;
        final what = <String>[
          if (records.any((r) => r.editedOrganism != null)) 'organism name from the species identification or edited by the user',
          if (taxonomyResolved) 'lineage from $_sourceLabel (dataFishing tool)',
          if (cat != null) 'gene names standardized with SynGenes',
        ];
        final note = 'Corrected with SPLACE v$version${what.isEmpty ? '' : ': ${what.join('; ')}'}.';
        final project = dir('00_genbank_corrected');
        var n = 0;
        final used = <String>{};
        final archive = Archive();
        String safe(String v) => v.trim().replaceAll(RegExp(r'[^A-Za-z0-9._-]+'), '_').replaceAll(RegExp(r'^_+|_+$'), '');
        for (var ri = 0; ri < records.length; ri++) {
          if (cancel.isCancelled) return n;
          final r = records[ri];
          modal
            ?..species = r.organismName
            ..voucher = r.accession;
          final text = writeGenBank(r, geneNames: cat == null || ri >= cat.recordGenes.length ? const {} : cat.recordGenes[ri], note: note);
          var name = [safe(r.accession), safe(r.organismName)].where((x) => x.isNotEmpty).join('_');
          if (name.isEmpty) name = 'record_${ri + 1}';
          while (!used.add(name)) {
            name = '${name}_${ri + 1}';
          }
          await File(p.join(project, '$name.gb')).writeAsString(text);
          archive.addFile(ArchiveFile.bytes('$name.gb', utf8.encode(text)));
          n++;
          _progress(n, records.length + 1, r.organismName);
          // Lets the window draw the progress between records.
          await Future<void>.delayed(Duration.zero);
        }
        modal?.species = null;
        _progress(records.length, records.length + 1, p.basename(zipPath));
        await File(zipPath).writeAsBytes(ZipEncoder().encodeBytes(archive));
        _progress(records.length + 1, records.length + 1, p.basename(zipPath));
        modal?.result = '$n · ${p.basename(zipPath)}';
        log('Corrected GenBank files: $n written to $zipPath (copy in $project)', level: LogLevel.success);
        return n;
      }, modal: TaskModal(ModalKind.exportGenBank, p.basename(zipPath))..total = records.length + 1);

  void setBarcodingMode(bool v) {
    barcodingMode = v;
    _notify();
  }

  List<String> get barcodeLoci => organized?.loci ?? const [];

  /// [barcodeLocus], or the COI-like locus, or the first one.
  String? get barcodeLocusShown {
    final loci = barcodeLoci;
    if (loci.isEmpty) return null;
    if (barcodeLocus != null && loci.contains(barcodeLocus)) return barcodeLocus;
    return loci.where(ProjectController.isCoiLocus).firstOrNull ?? loci.first;
  }

  void setBarcodeLocus(String? v) {
    barcodeLocus = v;
    _notify();
  }

  /// Sample → sequence (gaps removed) of the barcode locus.
  Map<String, String> get barcodeSequences {
    final locus = barcodeLocusShown;
    final cells = locus == null ? null : organized?.byLocus[locus];
    if (cells == null) return const {};
    return {for (final e in cells.entries) e.key: e.value.record.sequence.replaceAll(RegExp(r'[-.\s]'), '')};
  }

  /// Synonyms in the identification: the record's name and the best
  /// species of each record are looked up in GBIF, and the hits that came
  /// under a synonym count for the accepted species (Bufo marinus and
  /// Chaunus marinus hits for Rhinella marina). Without GBIF the names stay
  /// as they are.
  Future<void> _mergeIdSynonyms(Iterable<RecordIdentification> ids) async {
    final names = <String>{
      for (final r in ids) ...[
        if (isSpeciesName(binomialOf(r.currentName))) binomialOf(r.currentName),
        for (final c in r.shortlist(perSource: 6)) if (isSpeciesName(binomialOf(c.species))) binomialOf(c.species),
      ],
    }.where((n) => !_acceptedNames.containsKey(n)).toList();
    var failed = 0;
    // Four at a time: GBIF answers quickly and has no key.
    for (var i = 0; i < names.length; i += 4) {
      await Future.wait([
        for (final n in names.skip(i).take(4))
          ncbi.gbifAccepted(n).then((a) => _acceptedNames[n] = a).catchError((Object _) {
            failed++;
            return null;
          }),
      ]);
    }
    if (failed > 0) log('GBIF could not be reached for $failed name(s): their synonyms are not grouped', level: LogLevel.warn);
    final map = <String, String>{
      for (final e in _acceptedNames.entries)
        if (e.value != null) e.key.toLowerCase(): e.value!,
    };
    var merged = 0;
    for (final r in ids) {
      final before = r.candidates.length;
      r.mergeSynonyms(map);
      merged += before - r.candidates.length;
    }
    final renamed = ids.where((r) => r.currentAccepted != null).length;
    log('Species identification: synonyms checked in GBIF (${names.length} name(s)); $merged synonym match(es) joined to the accepted species'
        '${renamed == 0 ? '' : ', $renamed record(s) named with a synonym'}');
  }

  /// Sends every barcode to GenBank BLAST and, for COI, to BOLD; each
  /// sample gets the best match at a same-species identity (98 % unless
  /// the user chose another) as its name, which the user can change.
  Future<bool> identifyBarcodes() async {
    final seqs = barcodeSequences;
    final locus = barcodeLocusShown;
    if (seqs.isEmpty || locus == null) return false;
    final gene = ProjectController.barcodeGene(locus);
    final o = speciesIdOptions;
    final toBold = o.boldAccepts(gene);
    final ok = await _task('Identifying ${seqs.length} barcode(s) with GenBank${toBold ? ' and BOLD' : ''}', (cancel) async {
      final share = {IdSource.genbank: 0.0, if (toBold) IdSource.bold: 0.0};
      final id = SpeciesIdentifier(
        options: o,
        onStatus: (m) {
          modal?.current = m;
          _notify();
        },
        onProgress: (source, f) {
          share[source] = f;
          _progress((share.values.fold(0.0, (a, v) => a + v) / share.length * 1000).round(), 1000);
        },
      );
      try {
        // Each sample as a minimal record: identify() needs only its id
        // and name.
        final records = [
          for (final sample in seqs.keys)
            GbRecord(accession: sample, organism: barcodeNames[sample] ?? '', lineage: '', definition: '', features: const [], sequence: seqs[sample]!),
        ];
        final cache = _speciesIdCache;
        try {
          barcodeIds = await id.identify(records, {for (final e in seqs.entries) e.key: {gene: e.value}},
              cancel: cancel, log: (m) => log(m, level: LogLevel.warn), cache: cache);
        } finally {
          await _saveSpeciesIdCache();
        }
        modal?.current = 'GBIF synonyms';
        await _mergeIdSynonyms(barcodeIds.values);
        speciesIdFailures = Map.of(id.failures);
        var named = 0;
        for (final e in barcodeIds.entries) {
          final best = e.value.candidates.firstOrNull;
          if ((barcodeNames[e.key] ?? '').isEmpty && best != null && best.bestIdentity >= o.sameSpeciesIdentity) {
            barcodeNames[e.key] = binomialOf(best.species);
            named++;
          }
        }
        final pct = formatIdentity(o.sameSpeciesIdentity);
        modal?.say(UiText('barcodesDone', '$named of ${seqs.length} barcode(s) matched a species at ≥ $pct %', ['$named', '${seqs.length}', pct]));
        log(modal!.result!, level: LogLevel.success);
        return true;
      } finally {
        id.close();
      }
    }, modal: TaskModal(ModalKind.speciesId, gene));
    return ok ?? false;
  }

  /// Sequence of [tip] in [marker] (its alignment without gaps, else its
  /// raw sequence), or null when the tip has none. Tip names are the
  /// alignment headers (also with the characters a tree program changes).
  String? tipSequence(String marker, String tip) {
    final l = loci[marker];
    if (l == null || l.isProtein) return null;
    String norm(String s) => s.replaceAll(RegExp(r'[^A-Za-z0-9.]+'), '_');
    for (final list in [l.aligned, l.raw]) {
      if (list == null) continue;
      final r = list.where((x) => x.header == tip).firstOrNull ?? list.where((x) => norm(x.header) == norm(tip)).firstOrNull;
      if (r == null) continue;
      final seq = r.sequence.replaceAll(RegExp(r'[-.?\s]'), '');
      if (seq.isNotEmpty) return seq;
    }
    return null;
  }

  /// DNA markers with a sequence of at least 100 bases for some of [tips],
  /// with how many tips have it (most first).
  List<({String marker, int tips})> tipMarkers(List<String> tips) {
    final out = [
      for (final l in loci.values)
        if (!l.isProtein)
          (marker: l.name, tips: tips.where((t) => (tipSequence(l.name, t)?.length ?? 0) >= 100).length),
    ].where((m) => m.tips > 0).toList()
      ..sort((a, b) => b.tips != a.tips ? b.tips - a.tips : a.marker.compareTo(b.marker));
    return out;
  }

  /// Identifies [tips] with their [marker] sequence: GenBank BLAST and, for
  /// the markers BOLD identifies, BOLD (the options of step 2; answers in
  /// the cache are reused). The record a tip came from is not evidence.
  /// [onProgress] gets the share done and what is being done (the tree
  /// editor covers the progress window). Null when it could not run.
  Future<Map<String, RecordIdentification>?> identifyTips(List<String> tips, String marker, {void Function(double share, String status)? onProgress}) async {
    final seqs = {for (final t in tips) if (tipSequence(marker, t) case final s? when s.length >= 100) t: s};
    if (seqs.isEmpty) return null;
    final gene = ProjectController.barcodeGene(marker);
    final o = speciesIdOptions;
    final toBold = o.boldAccepts(gene);
    final info = tipInfo();
    final byAccession = {for (final r in records) r.accession: r};
    var status = '';
    return _task('Identifying ${seqs.length} tip(s) of the tree with $marker (GenBank${toBold ? ' and BOLD' : ''})', (cancel) async {
      final share = {IdSource.genbank: 0.0, if (toBold) IdSource.bold: 0.0};
      double mean() => share.values.fold(0.0, (a, v) => a + v) / share.length;
      final id = SpeciesIdentifier(
        options: o,
        onStatus: (m) {
          status = m;
          onProgress?.call(mean(), m);
        },
        onProgress: (source, f) {
          share[source] = f;
          _progress((mean() * 1000).round(), 1000);
          onProgress?.call(mean(), status);
        },
      );
      try {
        // Each tip as a minimal record named after it, with the record it
        // came from (and that one's INSDC sources) as "itself".
        final queryRecords = [
          for (final tip in seqs.keys)
            () {
              final i = info[tip];
              final r = i == null ? null : byAccession[i.accession];
              final name = (i?.species ?? '').isNotEmpty ? i!.species : ProjectController._plainTip(tip);
              return GbRecord(
                accession: tip,
                organism: name,
                lineage: '',
                definition: '',
                features: const [],
                sequence: seqs[tip]!,
                sourceAccessions: [if (r != null) r.accession, ...?r?.sourceAccessions],
              );
            }(),
        ];
        log('Tree identification: ${seqs.length} tip(s), $marker; GenBank BLAST (${o.blastProgram}, ${o.blastDatabase})${toBold ? ' and BOLD (${o.boldDatabase})' : ''}');
        final cache = _speciesIdCache;
        Map<String, RecordIdentification> ids;
        try {
          ids = await id.identify(queryRecords, {for (final e in seqs.entries) e.key: {gene: e.value}},
              cancel: cancel, log: (m) => log(m, level: LogLevel.warn), cache: cache);
        } finally {
          await _saveSpeciesIdCache();
        }
        onProgress?.call(1, 'GBIF synonyms');
        await _mergeIdSynonyms(ids.values);
        speciesIdFailures = Map.of(id.failures);
        tipIds.putIfAbsent(marker, () => {}).addAll(ids);
        final disagree = ids.values.where((r) => r.disagrees).length;
        log('Tree identification ($marker): $disagree of ${ids.length} tip(s) may be another species'
            '${id.reused == 0 ? '' : ' · ${id.reused} reused from the cache'}', level: disagree == 0 ? LogLevel.success : LogLevel.warn);
        return ids;
      } finally {
        id.close();
      }
    });
  }

  void setBarcodeName(String sample, String name) {
    barcodeNames[sample] = name.trim();
    _notify();
  }

  /// Ranks (phylum to family) of the chosen names from GBIF, for the BOLD
  /// sheet (dataFishing method).
  Future<void> fetchBarcodeTaxonomy() => _task('Fetching taxonomy of the barcodes from GBIF', (cancel) async {
        final names = {for (final n in barcodeNames.values) if (n.trim().isNotEmpty) n.trim()}.toList();
        var done = 0;
        for (final name in names) {
          if (cancel.isCancelled) break;
          try {
            final t = await ncbi.gbif(name);
            if (t != null) barcodeTaxa[name] = t;
          } catch (e) {
            log('GBIF failed for $name: $e', level: LogLevel.warn, source: 'GBIF');
          }
          _progress(++done, names.length, name);
        }
        log('Taxonomy of ${barcodeTaxa.length} of ${names.length} name(s) from GBIF', level: LogLevel.success);
      });

  /// Writes the BOLD5 single-page specimen sheet ([path], .xlsx) and, next
  /// to it, the sequences with the sample ids as headers (`.fas`) for
  /// BOLD's sequence upload. Returns the number of specimens.
  Future<int> exportBoldSubmission(String path) async {
    final seqs = barcodeSequences;
    final locus = barcodeLocusShown ?? '';
    final specimens = <BoldSpecimen>[];
    for (final sample in seqs.keys) {
      final name = (barcodeNames[sample] ?? '').trim();
      final words = name.split(RegExp(r'\s+'));
      final t = barcodeTaxa[name];
      final id = barcodeIds[sample];
      final best = id?.candidates.where((c) => sameSpecies(c.species, name)).firstOrNull;
      String pct(double v) => '${v.toStringAsFixed(2)} %';
      final evidence = [
        if (best != null && best.bold != null) 'BOLD ID Engine ${pct(best.bold!.identity)}',
        if (best != null && best.inGenbank) 'GenBank BLAST ${pct(best.genbankIdentity)}',
      ];
      specimens.add(BoldSpecimen(
        sampleId: sample,
        phylum: t?.phylum ?? '',
        klass: t?.klass ?? '',
        order: t?.order ?? '',
        family: t?.family ?? '',
        genus: name.isEmpty ? '' : words.first,
        species: words.length >= 2 ? name : '',
        identificationMethod: evidence.isEmpty ? '' : 'DNA barcode ($locus) similarity: ${evidence.join('; ')} (SPLACE)',
        taxonomyNotes: evidence.isEmpty ? '' : 'Best match ${binomialOf(best!.species)}${t == null ? '' : '; ranks from GBIF'}',
      ));
    }
    final target = path.toLowerCase().endsWith('.xlsx') ? path : '$path.xlsx';
    await File(target).writeAsBytes(buildXlsx(boldSheet, boldSheetRows(specimens)));
    final fas = '${target.substring(0, target.length - 5)}_sequences.fas';
    await File(fas).writeAsString('${boldFasta(seqs)}\n');
    log('BOLD submission: ${specimens.length} specimen(s) in $target; sequences in $fas', level: LogLevel.success);
    return specimens.length;
  }
}
