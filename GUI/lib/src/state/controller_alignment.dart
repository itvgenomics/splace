part of 'project_controller.dart';

/// Step 4: FASTA headers, the per-marker sequence sets and the MAFFT
/// alignment (nucleotide, amino-acid or codon-aware).
extension AlignmentSteps on ProjectController {
  /// Coding genes keep whole codons when trimmed.
  bool get codonAwareTrimming => trimTool != TrimTool.trimalColumns;

  set codonAwareTrimming(bool v) => trimTool = v ? (trimTool == TrimTool.trimalColumns ? TrimTool.trimalCodon : trimTool) : TrimTool.trimalColumns;

  /// The coding genes' saturation results, summed up per codon position
  /// (the suggestion of step 6).
  PooledSaturation? get pooledSaturation => PooledSaturation.of(loci.values.where((l) => l.included).map((l) => l.saturation).whereType<SaturationReport>());

  void setHeader(HeaderTemplate h) {
    header = h;
    headerConfirmed = false;
    _notify();
  }

  void confirmHeader() {
    final dups = headerConflicts();
    if (dups.isNotEmpty) {
      headerConfirmed = false;
      log('FASTA header ${header.fields.join(header.separator)}: ${dups.length} header(s) repeat inside the same marker '
          '(${dups.keys.take(5).join(', ')}${dups.length > 5 ? '…' : ''}) — add Accession or Voucher to tell them apart',
          level: LogLevel.error);
      _notify();
      return;
    }
    headerConfirmed = true;
    log('FASTA header: ${header.fields.join(header.separator)}'
        '${dups.isEmpty ? '' : ' — ${dups.length} taxa with several records, joined into one sample each'}',
        level: LogLevel.success);
    _notify();
  }

  /// FASTA headers that two records would share inside the same marker
  /// (the selected markers, or all while none is selected): MAFFT, trimAl
  /// and the tree programs could not tell those sequences apart. The same
  /// header in different markers is fine: it is how a sample's markers are
  /// joined in the matrix. header → accessions.
  ///
  /// With one sample per taxon, records of the same species sharing a
  /// header is the point (their markers are joined); records not named to
  /// species (Rhinella sp., cf., aff., a genus) are different specimens and
  /// still conflict. A FASTA sample named like a GenBank header conflicts
  /// too.
  Map<String, List<String>> headerConflicts([HeaderTemplate? template]) {
    final h = template ?? header;
    final cat = catalog;
    final visible = cat?.visible(featureTypes) ?? const <String, GeneSummary>{};
    if (visible.isEmpty) return onePerTaxonMode ? const {} : h.duplicates(records);
    final genes = selectedMarkers.isEmpty ? visible.keys : selectedMarkers.where(visible.containsKey);
    final names = <int, String>{};
    final out = <String, Set<String>>{};
    for (final g in genes) {
      final seen = <String, List<int>>{};
      for (final ri in visible[g]!.byRecord.keys) {
        seen.putIfAbsent(names[ri] ??= h.build(records[ri]), () => []).add(ri);
      }
      for (final e in seen.entries) {
        // Same specimen (header with the specimen), or same species.
        final joinable = onePerTaxonMode && (h.fields.contains('specimen') || e.value.every((ri) => isDeterminateSpecies(records[ri].organismName)));
        if (e.value.length > 1 && !joinable) (out[e.key] ??= {}).addAll(e.value.map((ri) => records[ri].accession));
      }
      // FASTA samples of the same marker with a GenBank header's name.
      final cells = organized?.byLocus[g];
      if (cells != null) {
        for (final sample in cells.keys) {
          final clash = seen[sample];
          if (clash != null) (out[sample] ??= {}).addAll([...clash.map((ri) => records[ri].accession), 'FASTA $sample']);
        }
      }
    }
    return {for (final e in out.entries) e.key: e.value.toList()};
  }

  /// Records in a name conflict that are not named to species (Caranx sp.,
  /// cf., aff.): with one sample per species they cannot be joined.
  List<GbRecord> get undeterminedConflicts {
    final acc = {for (final v in headerConflicts().values) ...v};
    return [for (final r in records) if (acc.contains(r.accession) && !isDeterminateSpecies(r.organismName)) r];
  }

  /// Leaves out [undeterminedConflicts] (one click instead of removing them
  /// one by one in the records table).
  void removeUndeterminedConflicts() {
    final gone = undeterminedConflicts;
    if (gone.isEmpty) return;
    records.removeWhere(gone.toSet().contains);
    _forgetRecords(gone);
    _rebuildCatalog();
    loci.clear();
    log('Left out ${gone.length} record(s) not identified to species: '
        '${gone.take(8).map((r) => '${r.organismName} (${r.accession})').join(', ')}${gone.length > 8 ? '…' : ''}', level: LogLevel.warn);
    _notify();
  }

  /// Steps that use the sequence names (alignment onwards) stop while two
  /// sequences of one marker would share a name.
  bool _namesOk(String what) {
    if (!headerBlocked) return true;
    final dups = headerConflicts();
    log('$what blocked: ${dups.length} FASTA name(s) repeat inside the same marker (${dups.keys.take(5).join(', ')}${dups.length > 5 ? '…' : ''}); '
        'fix the names in 4a (add Accession or Voucher) or in step 2 before going on',
        level: LogLevel.error);
    _notify();
    return false;
  }

  /// Repeated headers stop the alignment, unless one sample per taxon joins
  /// them on purpose.
  bool get headerBlocked => headerRequired && headerConflicts().isNotEmpty;

  /// GenBank data uses a FASTA header (5a); the default one
  /// (family_genus_species_accession) is used until the user changes it.
  bool get headerRequired => records.isNotEmpty;

  bool get _anyAligned => loci.values.any((l) => l.aligned != null);

  /// The data changed after the alignment (records added or removed,
  /// taxonomy or names, markers, feature types, chosen copies…): the
  /// alignments and everything built on them belong to the old data set.
  /// Step 4 says so and the steps after it are locked until it is aligned
  /// again.
  bool get analysesStale =>
      _anyAligned &&
      ((_lociBuiltFrom != null && _lociBuiltFrom != _lociSignature) || (_alignParamsUsed != null && _alignParamsUsed != _alignParams));

  /// What the alignment depends on besides the data: the sequence type, the
  /// MAFFT options (not the threads), the genetic code and the translation
  /// options.
  String get _alignParams {
    final args = mafft.args('').where((a) => a.isNotEmpty).toList();
    final t = args.indexOf('--thread');
    if (t >= 0) args.removeRange(t, t + 2);
    return [seqMode.name, args.join(' '), if (seqMode != SeqMode.nucleotide) geneticCode, allowPseudo, allowInternalStops, allowBacktranslationWarnings].join('|');
  }

  /// What the trimming depends on: the tool, its method and options.
  String get _trimParams => [trimTool.name, trimal.flags.join(' '), clipkitMode].join('|');

  /// The trimming was made with other parameters: trim again (the steps
  /// after it are locked).
  bool get trimStale =>
      !analysesStale && loci.values.any((l) => l.trimmed != null) && _trimParamsUsed != null && _trimParamsUsed != _trimParams;

  /// Some markers are trimmed and others, aligned since (a marker added),
  /// are not: trim them too (the steps after it are locked until then).
  bool get trimIncomplete =>
      !analysesStale &&
      !trimStale &&
      loci.values.any((l) => l.included && l.trimmed != null) &&
      loci.values.any((l) => l.included && l.aligned != null && l.trimmed == null && l.trimStatus != StepStatus.error);

  /// GenBank markers chosen in 3b that are not protein-coding (rRNA,
  /// tRNA…): they cannot be translated in the amino-acid mode.
  List<String> get nonCodingMarkers => [
        if (records.isNotEmpty)
          for (final m in activeMarkers)
            if ((markers[m]?.sources ?? const <String>{}).isNotEmpty && !markers[m]!.sources.contains('CDS')) m,
      ];

  /// Panels 5a–5c show together with their defaults, so aligning takes
  /// one click (the run button ends 5c); 5d (trimming parameters) appears
  /// when the user chooses to trim after aligning, or once something was
  /// trimmed.
  bool alignPanelVisible(String id) => switch (id) {
        '4a' => headerRequired,
        // The rest waits while 5a has repeated names.
        _ when headerBlocked => false,
        '4b' || '4c' => true,
        // The data changed: the trimming of the old alignments is hidden
        // (it comes back if the change is undone).
        _ when analysesStale => false,
        _ => _anyAligned && (trimOpen || loci.values.any((l) => l.trimmed != null)),
      };

  /// Shows the trimming parameters (5d).
  void openTrim() {
    trimOpen = true;
    trimPrompt = false;
    trimSkipped = false;
    _notify();
  }

  void setSeqMode(SeqMode m) {
    seqMode = m;
    _notify();
  }

  void setCodonPolicy({bool? pseudo, bool? internalStops, bool? backtranslationWarnings}) {
    allowPseudo = pseudo ?? allowPseudo;
    allowInternalStops = internalStops ?? allowInternalStops;
    allowBacktranslationWarnings = backtranslationWarnings ?? allowBacktranslationWarnings;
    _notify();
  }

  void setMafft(MafftOptions o) {
    mafft = o;
    _notify();
  }

  void setTrimal(TrimalOptions o) {
    trimal = o;
    trimChosen = true;
    _notify();
  }

  void setClipkitMode(String mode) {
    clipkitMode = mode;
    trimChosen = true;
    _notify();
  }

  void setCodonAwareTrimming(bool v) {
    codonAwareTrimming = v;
    _notify();
  }

  void setTrimTool(TrimTool t) {
    trimTool = t;
    trimChosen = true;
    _notify();
  }

  void setLocusIncluded(String locus, bool included) {
    loci[locus]!.included = included;
    _notify();
  }

  void setLocusCoding(String locus, {bool? coding, int? frame}) {
    final l = loci[locus]!;
    if (coding != null) l.coding = coding;
    if (frame != null) l.frame = frame;
    l.saturation = null;
    _notify();
  }

  void dismissTrimPrompt({required bool skip}) {
    trimPrompt = false;
    trimSkipped = skip;
    if (skip) log('Trimming skipped; the MAFFT alignments will be concatenated');
    _notify();
  }

  /// Builds the per-marker sequence sets from GenBank records (with the
  /// confirmed header) and FASTA loci. Called before aligning.
  Future<void> prepareLoci() async {
    _lociBuiltFrom = _lociSignature;
    final names = activeMarkers;
    final cat = catalog;
    // Copies: isolate closures must not capture the controller.
    final recs = List.of(records), types = Set.of(featureTypes), h = header, choices = Map.of(duplicateChoices);
    final wanted = names.toSet();
    var gb = cat == null
        ? const <String, List<SeqRecord>>{}
        : await _geneFastasInIsolate(recs, cat, types, wanted, h, choices);
    if (onePerTaxonMode) {
      final joined = onePerTaxon(gb);
      gb = joined.fastas;
      if (joined.dropped.isNotEmpty) {
        log('One sample per taxon: kept the longest sequence of each marker '
            '(${joined.dropped.entries.map((e) => '${e.key}: ${e.value} shorter left out').join('; ')})');
      }
    }
    final org = organized;
    loci.clear();
    matrix = null;
    overview = null;
    trimPrompt = false;
    trimSkipped = false;
    for (final name in names) {
      final seqs = <SeqRecord>[...?gb[name]];
      final cells = org?.byLocus[name];
      if (cells != null) {
        for (final s in cells.keys.toList()..sort()) {
          seqs.add(SeqRecord(s, cells[s]!.record.sequence.replaceAll('-', '')));
        }
      }
      if (seqs.isEmpty) continue;
      loci[name] = LocusState(name, _uniqueHeaders(seqs, name), sources: markers[name]?.sources ?? const {});
    }
    if (cat != null) {
      final partial = partialCounts(recs, cat, types, wanted, choices);
      for (final e in partial.entries) {
        final l = loci[e.key];
        if (l == null) continue;
        l.partial = math.min(e.value, l.raw.length);
        log('${l.name}: ${e.value} partial record(s) (incomplete feature, < or > in the location)'
            '${l.mostlyPartial ? ' — mostly fragments, the saturation test is optional for it' : ''}');
      }
    }
    final out = dir('01_loci');
    for (final l in loci.values) {
      await File(p.join(out, '${sanitizeTaxonName(l.name)}.fasta')).writeAsString(writeFasta(l.raw));
    }
    if (org != null) await File(p.join(out, 'splace_locus_mapping.tsv')).writeAsString(org.mappingTsv());
    log('${loci.length} marker(s) ready for alignment → $out');
  }

  /// Duplicated headers get `_2`, `_3`… (MAFFT and IQ-TREE need unique
  /// names). The alignment is blocked before it gets here ([headerBlocked]);
  /// a repeat that still reaches it is reported, never silent.
  List<SeqRecord> _uniqueHeaders(List<SeqRecord> seqs, [String locus = '']) {
    final count = <String, int>{};
    final out = [
      for (final s in seqs)
        () {
          final n = count.update(s.header, (v) => v + 1, ifAbsent: () => 1);
          return n == 1 ? s : SeqRecord('${s.header}_$n', s.sequence);
        }(),
    ];
    final repeated = [for (final e in count.entries) if (e.value > 1) e.key];
    if (repeated.isNotEmpty) {
      log('$locus: repeated FASTA name(s) renamed with _2, _3…: ${repeated.take(5).join(', ')}${repeated.length > 5 ? '…' : ''}', level: LogLevel.warn);
    }
    return out;
  }

  /// FASTA-only projects: use the organized loci (all selected).
  Future<void> useOrganizedLoci() async {
    await prepareLoci();
    _notify();
  }

  /// FASTA-only projects whose selected loci are already aligned (every
  /// sequence of a locus has the same length): MAFFT can be skipped.
  bool get inputLooksAligned {
    final org = organized;
    if (org == null || records.isNotEmpty) return false;
    final names = activeMarkers.where(org.byLocus.containsKey).toList();
    return names.isNotEmpty &&
        names.every((m) {
          final seqs = [for (final c in org.byLocus[m]!.values) c.record];
          return seqs.length > 1 && isAligned(seqs);
        });
  }

  /// Uses the imported sequences, gaps kept, as alignments (skips MAFFT).
  Future<void> useInputAsAlignment() async {
    if (loci.isEmpty || _lociBuiltFrom != _lociSignature) await prepareLoci();
    await _task('Reading alignments', (_) async {
      final org = organized;
      for (final l in loci.values) {
        final cells = org?.byLocus[l.name];
        final input = cells == null ? l.raw : _uniqueHeaders([for (final s in cells.keys.toList()..sort()) SeqRecord(s, cells[s]!.record.sequence)]);
        final r = await _postAlignInIsolate(writeFasta(input), l.name, geneticCode);
        final coding = l.sources.contains('CDS') || (r.coding && _mayGuessCoding(l));
        l
          ..aligned = r.records
          ..stats = r.stats
          ..coding = coding
          ..frame = r.frame
          ..frameShifted = coding ? r.shifted : const []
          ..alignStatus = StepStatus.skipped;
      }
      _notify();
    });
  }

  /// Loci read only from FASTA files have no annotation: short non-coding
  /// loci (UCEs, target capture) often have a frame without stop codons by
  /// chance, so only known protein-coding gene names are taken as coding;
  /// the user can mark others as coding in step 5.
  bool _mayGuessCoding(LocusState l) => l.sources.any((t) => t != 'FASTA') || knownCodingName(l.name);

  /// FASTA-only project (loci from per-sample or per-marker FASTA files).
  bool get lociMode => organized != null && records.isEmpty;

  String _alignKey(LocusState l) {
    final args = mafft.args('').where((a) => a.isNotEmpty).toList();
    final t = args.indexOf('--thread');
    if (t >= 0) args.removeRange(t, t + 2);
    return [seqMode.name, args.join(' '), geneticCode, allowPseudo, allowInternalStops, allowBacktranslationWarnings, fingerprint(l.raw)].join('|');
  }

  String? _trimKey(LocusState l) {
    final a = _alignCache[l.name];
    if (a == null) return null;
    return [
      a.key,
      trimmedByClipkit(l)
          ? 'clipkit $clipkitMode ${codonTrimmed(l) ? '--codon ${l.frame}' : ''}'
          : 'trimal ${trimal.args('', '').join(' ')}${trimmedByBacktrans(l) ? ' -backtrans ${l.frame} $geneticCode' : ''}',
    ].join('|');
  }

  void _item(String name, {double? progress, ItemState? state, String? note, UiText? text}) {
    final it = modal?.items[name];
    if (it == null) return;
    if (state != null) it.state = state;
    // One pass per marker: while it runs its bar only moves forward
    // through all of its stages.
    if (progress != null) it.progress = it.state == ItemState.running ? math.max(it.progress, progress) : progress;
    if (text != null) {
      it
        ..text = text
        ..note = text.en;
    } else if (note != null) {
      it
        ..note = note
        ..text = ProjectController._noteKeys[note] == null ? null : UiText(ProjectController._noteKeys[note]!, note);
    }
    _notifySoon();
  }

  /// Progress of many markers at once (parallel jobs, each reporting its
  /// stages) would rebuild the whole page dozens of times a second: with
  /// more than 24 markers the updates are gathered and shown about ten
  /// times a second.
  void _notifySoon() {
    // A task with its modal open: only the modal is refreshed.
    if (modal != null) {
      _modalSoon();
      return;
    }
    if ((modal?.items.length ?? 0) <= 24) {
      _notify();
      return;
    }
    if (_notifyTimer?.isActive ?? false) return;
    _notifyTimer = Timer(const Duration(milliseconds: 100), _notify);
  }

  /// Runs MAFFT for every included marker in the selected sequence mode.
  /// Markers whose sequences and settings did not change since their last
  /// alignment are taken from the cache, unless [replace]: then every
  /// marker is aligned again and its files overwritten.
  ///
  /// [nucleotideForNonCoding] (amino-acid mode): the non-coding markers are
  /// aligned as nucleotides instead of left out.
  Future<void> alignAll({bool replace = false, bool nucleotideForNonCoding = false}) async {
    if (headerRequired && !headerConfirmed) confirmHeader();
    if (!_namesOk('Alignment')) return;
    if (duplicatesBlocked) {
      log('Alignment blocked: choose the copy of each duplicated gene in 3b (${undecidedDuplicates.length} left)', level: LogLevel.error);
      _notify();
      return;
    }
    log('Sequence type: ${seqMode.name}${seqMode == SeqMode.nucleotide ? '' : ', genetic code $geneticCode'}');
    if (loci.isEmpty || _lociBuiltFrom != _lociSignature) await prepareLoci();
    final included = loci.values.where((l) => l.included).toList();
    final modal = TaskModal(ModalKind.alignment, seqMode.name)..total = included.length;
    for (final l in included) {
      modal.items[l.name] = ModalItem();
    }
    await _task(modal: modal, 'MAFFT alignment (${seqMode.name})', (cancel) async {
      final tool = await _require(ExternalTool.mafft);
      final keys = {for (final l in included) l.name: _alignKey(l)};
      // Unchanged markers come from the cache (none when replacing).
      if (replace) {
        log('Replacing the existing alignments: every marker is aligned again', source: 'MAFFT');
        // The matrix was built from the old alignments.
        matrix = null;
        overview = null;
      }
      final cached = [
        if (!replace)
          for (final l in included)
            if (_alignCache[l.name]?.key == keys[l.name]) l,
      ];
      for (final l in cached) {
        _alignCache[l.name]!.restore(l);
        _restoreTrim(l);
        await File(p.join(dir('02_aligned'), '${sanitizeTaxonName(l.name)}_aligned.fasta')).writeAsString(writeFasta(l.aligned!));
        _item(l.name, progress: 1, state: ItemState.cached, text: _alignedNote(l));
      }
      final items = included.where((l) => !cached.contains(l)).toList();
      final cores = math.max(1, Platform.numberOfProcessors - 2);
      // The threads per job of 4c, and as many jobs at once as the cores
      // allow with them (what 4c shows: cores ÷ threads).
      final perJob = math.max(1, math.min(mafft.threads, cores));
      _mafftThreads = perJob;
      final jobs = math.max(1, math.min(math.max(1, items.length), cores ~/ perJob));
      if (cached.isNotEmpty) {
        log('${cached.length} marker(s) unchanged since the last alignment, reused'
            '${cached.length <= 20 ? ': ${cached.map((l) => l.name).join(', ')}' : ''}', source: 'MAFFT');
      }
      log('Aligning ${items.length} marker(s): $jobs parallel job(s) × $perJob thread(s)', source: 'MAFFT');
      final codonLog = <String>[];
      var finished = cached.length;
      _progress(finished, included.length);
      await _pool(items, jobs, cancel, (l) async {
        l
          ..alignStatus = StepStatus.running
          ..trimmed = null
          ..trimmedColumns = null
          ..trimStatus = StepStatus.idle
          ..trimMethod = null
          ..saturation = null
          ..message = null
          ..pipeline.clear();
        _item(l.name, state: ItemState.running, progress: 0.01);
        void stage(double f, String note) => _item(l.name, progress: f, note: note);
        try {
          switch (seqMode) {
            case SeqMode.nucleotide:
              await _alignNucleotide(tool, l, cancel, stage);
            case SeqMode.aminoAcid when nucleotideForNonCoding && l.sources.isNotEmpty && !l.sources.contains('CDS'):
              // Not protein-coding: aligned as DNA, as the user chose.
              await _alignNucleotide(tool, l, cancel, stage);
            case SeqMode.aminoAcid:
              await _alignProtein(tool, l, cancel, backTranslate: false, logLines: codonLog, stage: stage);
            case SeqMode.codon:
              await _alignProtein(tool, l, cancel, backTranslate: true, logLines: codonLog, stage: stage);
          }
          if (l.alignStatus == StepStatus.done) {
            _alignCache[l.name] = _AlignSnapshot(l, keys[l.name]!);
            _item(l.name, progress: 1, state: ItemState.done, text: _alignedNote(l));
          } else {
            _item(l.name, progress: 1, state: ItemState.skipped, note: l.message);
          }
        } catch (e) {
          l
            ..alignStatus = StepStatus.error
            ..message = '$e';
          log('${l.name}: $e', source: 'MAFFT', error: true);
          _item(l.name, progress: 1, state: cancel.isCancelled ? ItemState.skipped : ItemState.failed, note: '$e');
        }
        _progress(++finished, included.length);
      }, label: (l) => l.name, reportProgress: false);
      if (codonLog.isNotEmpty) {
        await File(p.join(dir('02_aligned'), 'codon_validation.log')).writeAsString(codonLog.join('\n'));
      }
      final ok = included.where((l) => l.alignStatus == StepStatus.done).length;
      modal
        ..say(UiText('alignedDone', 'Aligned $ok of ${included.length} marker(s)${cached.isEmpty ? '' : ' (${cached.length} from the cache)'}',
            ['$ok', '${included.length}', '${cached.length}']))
        ..failed = ok == 0;
      // What these alignments were made with (a change later asks for a
      // new alignment).
      _alignParamsUsed = _alignParams;
      _lociBuiltFrom = _lociSignature;
      trimPrompt = ok > 0 && included.any((l) => l.trimmed == null && l.alignStatus == StepStatus.done);
      log('Aligned $ok/${included.length} marker(s) → ${dir('02_aligned')}', source: 'MAFFT', level: ok == included.length ? LogLevel.success : LogLevel.warn);
    });
  }

  UiText _alignedNote(LocusState l) => UiText('seqLen', '${l.aligned!.length} seq · ${l.aligned!.first.length} ${l.isProtein ? 'aa' : 'bp'}',
      ['${l.aligned!.length}', '${l.aligned!.first.length}', l.isProtein ? 'aa' : 'bp']);

  /// Puts back the cached trimming of [l] when it matches its alignment.
  void _restoreTrim(LocusState l) {
    final t = _trimCache[l.name];
    if (t == null || t.key != _trimKey(l)) return;
    l
      ..trimmed = t.trimmed
      ..trimMethod = t.method
      ..trimmedFrameLost = t.frameLost
      ..trimmedColumns = t.columns
      ..stats = alignmentStats(t.trimmed)
      ..trimStatus = StepStatus.done;
  }

  /// What the loci were built from: the selected markers, the FASTA
  /// header of each record, the chosen copies of duplicated genes and the
  /// FASTA loci. Aligning rebuilds the loci when it changed.
  String get _lociSignature => [
        activeMarkers.join(','),
        [for (final r in records) header.build(r)].join(','),
        featureTypes.join(','),
        (duplicateChoices.entries.map((e) => '${e.key}=${e.value}').toList()..sort()).join(','),
        identityHashCode(catalog),
        identityHashCode(organized),
      ].join('|');

  Future<String> _runMafft(ResolvedTool tool, LocusState l, String input, CancelToken cancel,
      {bool amino = false, int sequences = 2, void Function(double)? onProgress}) async {
    final progress = MafftProgress(sequences);
    final tail = <String>[];
    var strategy = false;
    final out = await runTool(tool, mafft.copyWith(amino: amino, threads: _mafftThreads ?? mafft.threads, maxIterate: math.min(mafft.maxIterate, 1000)).args(input),
        workingDirectory: dir('02_aligned'), captureStdout: true, cancel: cancel, onLog: (m) {
      if (MafftProgress.isProgressLine(m)) {
        if (progress.add(m)) onProgress?.call(progress.value);
        return;
      }
      tail.add(m);
      if (tail.length > 25) tail.removeAt(0);
      final notable = m.startsWith(r'$ ') || strategy || RegExp(r'strategy|error|warning|cannot|not found', caseSensitive: false).hasMatch(m);
      strategy = m.trim() == 'Strategy:';
      if (notable && m.trim().isNotEmpty) log(m.trim(), source: 'MAFFT ${l.name}');
    });
    if (!out.ok || out.stdout.trim().isEmpty) {
      for (final m in tail) {
        log(m, source: 'MAFFT ${l.name}', level: LogLevel.warn);
      }
      throw StateError(out.cancelled ? 'cancelled' : 'MAFFT exit code ${out.exitCode}');
    }
    return out.stdout;
  }

  Future<void> _alignNucleotide(ResolvedTool tool, LocusState l, CancelToken cancel, void Function(double, String) stage) async {
    final name = sanitizeTaxonName(l.name);
    final input = p.join(dir('01_loci'), '$name.fasta');
    await File(input).writeAsString(writeFasta(l.raw));
    stage(0.03, 'MAFFT');
    final text = await _runMafft(tool, l, input, cancel, sequences: l.raw.length, onProgress: (f) => stage(0.03 + 0.9 * f, 'MAFFT'));
    stage(0.95, 'checking frame and orientation');
    await File(p.join(dir('02_aligned'), '${name}_aligned.fasta')).writeAsString(text);
    final r = await _postAlignInIsolate(text, l.name, geneticCode);
    if (r.reversed.isNotEmpty) {
      log('${l.name}: reverse-complemented ${r.reversed.length} sequence(s): ${r.reversed.take(5).join(', ')}', source: 'MAFFT');
    }
    final types = l.sources;
    final rnaOnly = types.isNotEmpty && types.every((t) => t == 'rRNA' || t == 'tRNA');
    // Fragments (partial CDS, e.g. barcodes) start at different codon
    // positions: their codon positions are only used when the alignment
    // reads in one frame without stops. Otherwise the marker is trimmed
    // column by column and stays one partition (no codon positions).
    final partialCds = types.contains('CDS') && l.partial > 0;
    final coding = !rnaOnly && (partialCds ? r.coding : (types.contains('CDS') || (r.coding && _mayGuessCoding(l))));
    if (partialCds && !r.coding) {
      log('${l.name}: the partial sequences do not read in one frame without stop codons in the nucleotide alignment, so its codon '
          'positions are unknown: it is trimmed column by column and kept as one partition. The Codon-aware mode (4b) aligns the '
          'translated fragments and keeps the codon positions.', source: 'MAFFT', level: LogLevel.warn);
    }
    l
      ..aligned = r.records
      ..isProtein = false
      ..stats = r.stats
      ..coding = coding
      ..frame = r.frame
      ..frameShifted = coding ? r.shifted : const []
      ..alignStatus = StepStatus.done
      ..pipeline.addAll(['MAFFT ${mafft.strategy.split(' ').first}', 'DNA']);
    if (l.frameShifted.isNotEmpty) {
      log('${l.name}: ${l.frameShifted.length} sequence(s) have gaps that are not multiples of 3 (frame shifts): '
          '${l.frameShifted.take(5).join(', ')}${l.frameShifted.length > 5 ? '…' : ''}. Their codon positions are shifted in the '
          'nucleotide alignment; the Codon-aware mode avoids this.', source: 'MAFFT', level: LogLevel.warn);
    }
  }

  /// Amino-acid and codon-aware modes: validate and translate the CDS,
  /// align the proteins with `mafft --amino`, and (codon mode)
  /// back-translate to a codon-preserving DNA alignment.
  Future<void> _alignProtein(ResolvedTool tool, LocusState l, CancelToken cancel,
      {required bool backTranslate, required List<String> logLines, required void Function(double, String) stage}) async {
    final name = sanitizeTaxonName(l.name);
    void clog(String m) {
      logLines.add(m);
      log(m, source: 'Codon ${l.name}');
    }

    stage(0.02, 'CDS validation');
    l.frameShifted = const [];
    final cdsList = await _cdsFor(l, clog);
    if (cdsList == null) {
      l
        ..alignStatus = StepStatus.skipped
        ..message = 'not protein-coding (skipped in ${backTranslate ? 'codon-aware' : 'amino-acid'} mode)'
        ..messageText = UiText('notCoding', 'not protein-coding (skipped in ${backTranslate ? 'codon-aware' : 'amino-acid'} mode)', [backTranslate ? 'codon' : 'amino']);
      log('${l.name}: ${l.message}', source: 'MAFFT', level: LogLevel.warn);
      return;
    }
    final policy = allowInternalStops ? InternalStopPolicy.allowWithWarning : InternalStopPolicy.exclude;
    final proteins = <SeqRecord>[];
    final cds = <String, String>{};
    final codes = <String, int>{};
    var skipped = 0, normalized = 0, stops = 0;
    for (final c in cdsList) {
      final v = validateCds(l.name, c.header, c.dna, c.code, stopPolicy: policy, log: clog);
      if (v == null) {
        skipped++;
        continue;
      }
      if (v.normalized) normalized++;
      if (v.terminalStopRemoved) stops++;
      proteins.add(SeqRecord(c.header, v.protein));
      cds[c.header] = v.validDna;
      codes[c.header] = v.code;
    }
    clog('[CDS validation] [${l.name}] ${cdsList.length} raw | ${proteins.length} valid | $skipped skipped | '
        '$normalized incomplete stop(s) completed | $stops terminal stop(s) removed');
    if (proteins.length < 2) throw StateError('fewer than 2 valid CDS after validation');
    final aligned = dir('02_aligned');
    await File(p.join(aligned, '${name}_cds_validated.fasta')).writeAsString(writeFasta([for (final e in cds.entries) SeqRecord(e.key, e.value)]));
    final protIn = p.join(aligned, '${name}_protein.fasta');
    await File(protIn).writeAsString(writeFasta(proteins));
    stage(0.1, 'MAFFT --amino');
    final span = backTranslate ? 0.8 : 0.88;
    final protAln = parseFasta(await _runMafft(tool, l, protIn, cancel,
        amino: true, sequences: proteins.length, onProgress: (f) => stage(0.1 + span * f, 'MAFFT --amino')));
    await File(p.join(aligned, '${name}_protein_aligned.fasta')).writeAsString(writeFasta(protAln));
    l
      ..proteinAligned = protAln
      ..cds = cds
      ..codes = codes
      ..pipeline.addAll(['CDS ${proteins.length}/${cdsList.length}', 'translate (code ${codes.values.toSet().join('/')})', 'MAFFT --amino']);
    if (!backTranslate) {
      l
        ..aligned = protAln
        ..isProtein = true
        ..coding = false
        ..frame = 0
        ..stats = alignmentStats(protAln)
        ..alignStatus = StepStatus.done;
      return;
    }
    stage(0.92, 'back-translation');
    final bt = backTranslateAlignment(protAln, cds, codes, geneticCode);
    final integrity = codonIntegrity(bt.dna);
    final problems = [...integrity.issues(frameDisrupted: bt.frameDisrupted), if (bt.mismatches > 0) '${bt.mismatches} amino-acid/codon mismatch(es)'];
    for (final i in bt.issues.take(10)) {
      clog('[Back-translation] [${l.name}] $i');
    }
    if (problems.isNotEmpty) {
      final msg = problems.join('; ');
      if (!allowBacktranslationWarnings || !integrity.ok) throw StateError('codon integrity check failed: $msg');
      log('${l.name}: back-translation warnings kept by policy: $msg', source: 'Codon', level: LogLevel.warn);
    }
    await File(p.join(aligned, '${name}_aligned.fasta')).writeAsString(writeFasta(bt.dna));
    l
      ..aligned = bt.dna
      ..isProtein = false
      ..coding = true
      ..frame = 0
      ..stats = alignmentStats(bt.dna)
      ..alignStatus = StepStatus.done
      ..pipeline.add('back-translate');
  }

  /// CDS for a marker: GenBank CDS features (codon_start, transl_table)
  /// and FASTA sequences of coding loci, shifted to their best frame.
  Future<List<CodonCandidate>?> _cdsFor(LocusState l, void Function(String) clog) async {
    final out = <CodonCandidate>[];
    final cat = catalog;
    if (cat != null && l.sources.contains('CDS')) {
      final names = {l.name};
      final recs = List.of(records), h = header, choices = Map.of(duplicateChoices);
      final code = geneticCode, pseudo = allowPseudo;
      final c = await _codonCandidatesInIsolate(recs, cat, names, h, choices, code, pseudo);
      out.addAll(onePerTaxonMode ? oneCdsPerTaxon(c[l.name] ?? const []) : (c[l.name] ?? const []));
    }
    final org = organized;
    if (org != null && l.sources.contains('FASTA')) {
      final cells = org.byLocus[l.name] ?? const {};
      final seqs = [for (final e in cells.entries) SeqRecord(e.key, e.value.record.sequence.replaceAll('-', ''))];
      // Whole codons only: a fragment's last bases are not a codon.
      String codons(String dna, int frame) {
        final body = dna.substring(math.min(frame, dna.length));
        return body.substring(0, body.length - body.length % 3);
      }

      final guess = guessCoding(l.name, seqs, geneticCode);
      if (guess.coding) {
        for (final s in seqs) {
          out.add(CodonCandidate(s.header, codons(s.sequence, guess.frame), geneticCode, false));
        }
        if (guess.frame > 0) clog('[CDS extraction] [${l.name}] FASTA sequences read from frame +${guess.frame + 1}');
      } else if (knownCodingName(l.name)) {
        // Fragments (barcodes) start at different codon positions, so no
        // frame suits them all: each one is read in the frame where it has
        // no stop codon; those with none, or with several, are left out.
        var own = 0;
        for (final s in seqs) {
          final f = stopFreeFrame(s.sequence, geneticCode);
          if (f == null) continue;
          out.add(CodonCandidate(s.header, codons(s.sequence, f), geneticCode, false));
          own++;
        }
        clog('[CDS extraction] [${l.name}] FASTA fragments read each in its own frame: $own of ${seqs.length} without stop codons');
      }
    }
    if (out.isEmpty) return null;
    final seen = <String, int>{};
    return [
      for (final c in out)
        () {
          final n = seen.update(c.header, (v) => v + 1, ifAbsent: () => 1);
          return n == 1 ? c : CodonCandidate('${c.header}_$n', c.dna, c.code, c.codeFromFeature);
        }(),
    ];
  }
}
