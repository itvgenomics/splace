part of 'project_controller.dart';

/// Step 5: substitution saturation test by codon position (PhyKIT).
extension SaturationSteps on ProjectController {

  /// DNA loci without codon positions (non-coding, or trimmed without
  /// keeping the frame): their saturation is tested on all sites.
  List<LocusState> get _wholeSiteLoci =>
      loci.values.where((l) => l.included && _saturationTested(l) && !codonPositionsUsable(l) && _aln(l) != null).toList();

  /// GenBank data: only protein-coding markers (CDS) are tested; rRNA and
  /// other non-coding markers are not. FASTA loci (nothing tells which are
  /// coding) are all tested.
  /// Amino-acid alignments (of CDS) are tested on all their sites.
  bool _saturationTested(LocusState l) => lociMode || l.coding || l.isProtein;

  /// The model of the trees of the test: [satModel] for DNA, LG+G4 for
  /// amino acids.
  String _satModelFor(LocusState l) => l.isProtein ? 'LG+G4' : satModel;

  /// Step 7 waits for the saturation test: GenBank data with a complete
  /// protein-coding marker. Loci from FASTA files and markers with partial
  /// sequences (individual-marker searches bring fragments) can skip it.
  bool get saturationRequired =>
      !lociMode && loci.values.any((l) => l.included && !l.mostlyPartial && codonPositionsUsable(l) && l.alignment != null);

  /// Coding markers made mostly of partial sequences (their test is optional).
  List<LocusState> get partialLoci =>
      [for (final l in loci.values) if (l.included && l.mostlyPartial && codonPositionsUsable(l) && l.alignment != null) l];

  /// Something can be tested in step 6.
  bool get canTestSaturation => loci.values.any((l) => l.included && _saturationTested(l) && _aln(l) != null);

  /// The results on screen were made with other parameters.
  bool get saturationStale {
    final tested = [for (final l in loci.values) if (l.saturation != null) l];
    if (tested.isEmpty) return false;
    if (_satParamsUsed != _satParams) return true;
    // A marker whose tested alignment changed (aligned or trimmed again).
    // Choosing the other one for the matrix (step 6) does not undo the
    // test: both come from the same alignment and the test stays valid.
    final used = _satInputs;
    return used != null &&
        tested.any((l) {
          final a = used[l.name];
          return a == null || !(identical(a, l.alignment) || identical(a, l.aligned));
        });
  }

  /// The saturation of [l] was tested on its trimmed alignment.
  bool saturationOnTrimmed(LocusState l) {
    if (l.trimmed == null) return false;
    final a = _satInputs?[l.name];
    return a == null ? useTrimmed : identical(a, l.alignment) && !identical(a, l.aligned);
  }

  String get _satParams {
    final th = saturationThresholds;
    return [th.slopeModerate, th.slopeSaturated, th.minPairs, th.minSites, th.lowDivergence, satPlotPoints, satModel, satExcludeGaps].join('|');
  }

  void setSaturationParams({SaturationThresholds? thresholds, int? replicates, int? plotPoints, String? model, bool? excludeGaps}) {
    if (thresholds != null) saturationThresholds = thresholds;
    if (replicates != null) issReplicates = replicates;
    if (plotPoints != null) satPlotPoints = plotPoints;
    if (model != null && model.trim().isNotEmpty) satModel = model.trim();
    if (excludeGaps != null) satExcludeGaps = excludeGaps;
    _notify();
  }

  void resetSaturationParams() {
    saturationThresholds = phykitThresholds;
    issReplicates = 400;
    satPlotPoints = 3000;
    satModel = 'GTR+G';
    satExcludeGaps = false;
    _notify();
  }

  /// Genes tested at the same time by [runSaturation].
  static const saturationParallel = 2;

  Future<void> runSaturation() {
    if (!_namesOk('Saturation test')) return Future.value();
    final coding = loci.values.where((l) => l.included && codonPositionsUsable(l) && _aln(l) != null).toList();
    final whole = _wholeSiteLoci;
    final steps = coding.length + whole.length;
    final modal = TaskModal(ModalKind.saturation, '${coding.length + whole.length}')
      ..total = steps
      // Shown in the modal: only CDS are tested.
      ..excluded = [for (final l in loci.values) if (l.included && !_saturationTested(l) && _aln(l) != null) l.name];
    for (final l in [...coding, ...whole]) {
      modal.items[l.name] = ModalItem();
    }
    return _task(modal: modal, 'Saturation test', (cancel) async {
        if (coding.isEmpty && whole.isEmpty) throw StateError('No aligned DNA loci to test. Align first.');
        final skipped = loci.values.where((l) => l.included && l.coding && !l.isProtein && _aln(l) != null && !codonPositionsUsable(l));
        if (skipped.isNotEmpty) {
          log('Saturation: ${skipped.map((l) => l.name).join(', ')} left out — trimming removed single columns, so codon positions are unknown',
              level: LogLevel.warn);
        }
        // Non-coding markers (rRNA) are not tested: earlier results go.
        final noncoding = loci.values.where((l) => l.included && !_saturationTested(l)).toList();
        for (final l in noncoding) {
          l.saturation = null;
        }
        if (noncoding.isNotEmpty) {
          log('Saturation: only protein-coding markers (CDS) are tested; left out: ${noncoding.map((l) => l.name).join(', ')}');
        }
        final outDir = dir('04_saturation');
        _satParamsUsed = _satParams;
        _satInputs = {
          for (final l in loci.values)
            if (_aln(l) != null) l.name: _aln(l),
        };
        final th = saturationThresholds;
        final iqtree = await _require(ExternalTool.iqtree);
        final phykit = tools[ExternalTool.phykit] ?? await locator.resolve(ExternalTool.phykit);
        if (phykit == null) throw StateError('PhyKIT is not installed (step 5a: Install PhyKIT). ${ExternalTool.phykit.installHint}');
        tools[ExternalTool.phykit] = phykit;
        log('Saturation by PhyKIT ${phykit.version ?? ''} (Philippe et al. 2011): gene trees and branch lengths of each codon subset by IQ-TREE '
            '($satModel), thresholds: moderate below ${th.slopeModerate}, saturated below ${th.slopeSaturated}; low divergence p < ${th.lowDivergence}; '
            'min. ${th.minSites} sites and ${th.minPairs} pairs${satExcludeGaps ? '; sites with gaps excluded' : ''}', source: 'PhyKIT');
        var done = 0;
        String note(SaturationReport r) => r.subsets.entries.map((e) => '${e.key.label}: ${e.value.verdict.name}').join(' · ');
        final wholeSet = whole.toSet();
        // Two genes at a time: each one runs IQ-TREE and PhyKIT (a ~150 MB
        // process), and one per core ran computers with little memory out
        // of it, closing SPLACE.
        await _pool([...coding, ...whole], saturationParallel, cancel, (l) async {
          final aln = _aln(l)!;
          _item(l.name, state: ItemState.running, progress: 0.02, text: UiText('seqLen', '${aln.length} seq · ${aln.first.length} bp', ['${aln.length}', '${aln.first.length}', 'bp']));
          try {
            l.saturation = await _phykitSaturation(l, aln, wholeSet.contains(l) ? null : _frame(l), iqtree, phykit, outDir, cancel,
                (f, [note]) => _item(l.name, progress: f, note: note));
            _item(l.name, state: ItemState.done, progress: 1, note: note(l.saturation!));
          } catch (e) {
            log('${l.name}: $e', source: 'PhyKIT', error: true);
            _item(l.name, state: cancel.isCancelled ? ItemState.skipped : ItemState.failed, progress: 1, note: '$e');
          }
          _progress(++done, steps, l.name);
        }, label: (l) => l.name, reportProgress: false);
        if (cancel.isCancelled) return;
        if (coding.isEmpty) {
          await File(p.join(outDir, 'saturation_summary.tsv')).writeAsString(saturationTsv());
          final saturated = whole.where((l) => l.saturation?.subsets[CodonSubset.all]?.verdict == SaturationVerdict.saturated).length;
          log('Saturation (all sites): $saturated of ${whole.length} loci saturated');
          modal.say(UiText('saturationWhole', 'All sites of ${whole.length} loci: $saturated saturated', ['${whole.length}', '$saturated']));
          _notify();
          return;
        }
        await File(p.join(outDir, 'saturation_summary.tsv')).writeAsString(saturationTsv());
        final pooled = pooledSaturation;
        if (pooled == null) return;
        final rec = pooled.recommendation;
        log('Saturation: ${rec.kind.name}${rec.exclude.isEmpty ? '' : ' → exclude codon position(s) ${rec.exclude.join(', ')}'}');
        modal.say(UiText(
          'saturationRec',
          'Recommendation: ${switch (rec.kind) {
            RecommendationKind.keepAll => 'keep all codon positions',
            RecommendationKind.excludePositions => 'exclude codon position(s) ${rec.exclude.join('+')}',
            RecommendationKind.useAminoAcids => 'use amino acids',
            RecommendationKind.undetermined => 'undetermined',
          }}',
          [rec.kind.name, rec.exclude.join('+')],
        ));
        _notify();
      });
  }

  /// Saturation of one marker by PhyKIT: an IQ-TREE tree of all its sites
  /// ([satModel], fast search), the branch lengths of each codon subset on
  /// that topology (`-te`), then `phykit saturation -v --json` on each
  /// subset with its tree. [frame] null: non-coding, all sites only. Taxa
  /// are renamed S1, S2… in the files so every program reads the same
  /// names.
  Future<SaturationReport> _phykitSaturation(LocusState l, List<SeqRecord> aln, int? frame, ResolvedTool iqtree, ResolvedTool phykit,
      String outDir, CancelToken cancel, void Function(double f, [String? note]) stage) async {
    final work = Directory(p.join(outDir, sanitizeTaxonName(l.name)))..createSync(recursive: true);
    final length = aln.first.length;
    final ids = [for (var i = 0; i < aln.length; i++) 'S${i + 1}'];
    await File(p.join(work.path, 'taxa.tsv')).writeAsString([for (final (i, r) in aln.indexed) '${ids[i]}\t${r.header}'].join('\n'));
    final subsets = frame == null ? const [CodonSubset.all] : CodonSubset.values;
    Future<String> write(CodonSubset sub) async {
      final cols = subsetColumns(sub, length, frame ?? 0);
      final path = p.join(work.path, '${sub.name}.fasta');
      await File(path).writeAsString(writeFasta([
        for (final (i, r) in aln.indexed) SeqRecord(ids[i], String.fromCharCodes(cols.map((c) => c < r.sequence.length ? r.sequence.codeUnitAt(c) : 0x2d))),
      ]));
      return path;
    }

    Future<void> run(ResolvedTool tool, List<String> args, String what) async {
      final out = await runTool(tool, args, workingDirectory: work.path, cancel: cancel, captureStdout: tool == phykit, onLog: (_) {});
      if (!out.ok) throw StateError(out.cancelled ? 'cancelled' : '$what exit code ${out.exitCode}');
    }

    // PhyKIT's saturation value (`--json`) and its pairs (`-v --json`),
    // both saved next to the subset.
    Future<PhykitSaturation> saturation(CodonSubset sub, String fasta, String tree) async {
      Future<String> call(bool verbose) async {
        final out = await runTool(phykit, ['saturation', '-a', fasta, '-t', tree, if (verbose) '-v', '--json', if (satExcludeGaps) '-e'],
            workingDirectory: work.path, cancel: cancel, captureStdout: true, onLog: (_) {});
        if (!out.ok) throw StateError(out.cancelled ? 'cancelled' : 'PhyKIT exit code ${out.exitCode}');
        await File(p.join(work.path, '${sub.name}_phykit${verbose ? '_pairs' : ''}.json')).writeAsString(out.stdout);
        return out.stdout;
      }

      return parsePhykitSaturation(await call(false), await call(true));
    }

    // 1. Tree of all sites.
    final model = _satModelFor(l);
    stage(0.05, 'IQ-TREE $model');
    final allFasta = await write(CodonSubset.all);
    await run(iqtree, ['-s', allFasta, '-m', model, '-fast', '-nt', '1', '--prefix', 'all', '-redo', '-quiet'], 'IQ-TREE');
    final allTree = p.join(work.path, 'all.treefile');
    final runs = <CodonSubset, PhykitSaturation>{};
    final cells = <CodonSubset, int>{};
    final per = 0.9 / subsets.length;
    var at = 0.3;
    stage(at, 'PhyKIT');
    for (final sub in subsets) {
      if (cancel.isCancelled) throw StateError('cancelled');
      final fasta = sub == CodonSubset.all ? allFasta : await write(sub);
      var tree = allTree;
      if (sub != CodonSubset.all) {
        // 2. Branch lengths of this subset on the same topology.
        stage(at, 'IQ-TREE ${sub.label}');
        await run(iqtree, ['-s', fasta, '-te', allTree, '-m', model, '-nt', '1', '--prefix', sub.name, '-redo', '-quiet'], 'IQ-TREE');
        tree = p.join(work.path, '${sub.name}.treefile');
      }
      // 3. PhyKIT.
      stage(at + per * 0.5, 'PhyKIT ${sub.label}');
      runs[sub] = await saturation(sub, fasta, tree);
      cells[sub] = subsetColumns(sub, length, frame ?? 0).length;
      at = math.min(0.97, at + per * 0.7);
      stage(at);
    }
    final seqs = [for (final r in aln) r.sequence];
    final out = <CodonSubset, SubsetSaturation>{
      for (final sub in subsets)
        sub: () {
          final (variable, informative) = variableInformative(seqs, subsetColumns(sub, length, frame ?? 0), protein: l.isProtein);
          return phykitSubset(sub, cells[sub]!, runs[sub]!, saturationThresholds,
              model: model, maxPoints: satPlotPoints, variableSites: variable, informativeSites: informative);
        }(),
    };
    final positions = frame == null
        ? const <PositionPair>[]
        : phykitPositionPairs(runs[CodonSubset.all]!, runs[CodonSubset.pos1]!, runs[CodonSubset.pos2]!, runs[CodonSubset.pos3]!);
    return SaturationReport(l.name, aln.length, length, frame ?? 0, out, null, positions);
  }

  String saturationTsv() {
    final b = StringBuffer('locus\tsubset\tsites\tpairs\tmean_p\tmean_patristic\tphykit_saturation\tone_minus_saturation\tmodel\tverdict\t'
        'variable_sites\tinformative_sites\n');
    final reports = [
      ...loci.values.map((l) => l.saturation).whereType<SaturationReport>(),
    ];
    String f(double? v) => v == null ? 'NA' : v.toStringAsFixed(4);
    for (final r in reports) {
      for (final s in r.subsets.values) {
        b.writeln('${r.name}\t${s.subset.label}\t${s.sites}\t${s.pairs}\t${f(s.meanP)}\t${f(s.meanDistance)}\t'
            '${f(s.slope)}\t${f(s.slope == null ? null : (1 - s.slope!).abs())}\t${s.model}\t${s.verdict.name}\t'
            '${s.variableSites}\t${s.informativeSites}');
      }
    }
    return b.toString();
  }

  /// Applies the saturation recommendation to the concatenation settings,
  /// globally or per locus.
  void applySaturationRecommendation({required bool perLocus}) {
    concat = perLocus
        ? concat.copyWith(excludePositions: const {}, perLocusExclude: {
            for (final l in loci.values)
              if (l.saturation != null && l.saturation!.recommendation.exclude.isNotEmpty) l.name: l.saturation!.recommendation.exclude,
          })
        : concat.copyWith(perLocusExclude: const {}, excludePositions: pooledSaturation?.recommendation.exclude ?? const {});
    log('Concatenation will exclude: ${describeExclusions()}');
    _notify();
  }

  /// Taxonomy, accession and voucher of every tip name the GenBank records
  /// produce (the FASTA header of 5a, with the `_2`, `_3`… suffixes of
  /// duplicated headers), for the tree viewer's labels and row colours.
  Map<String, TipInfo> tipInfo() {
    // Same records, header and taxonomy: the same map (the viewer keeps its
    // caches while the identity holds).
    final key = Object.hash(header.separator, Object.hashAll(header.fields),
        Object.hashAll(records.map((r) => '${r.accession}|${r.organismName}|${r.ranks.family}|${r.ranks.order}|${r.ranks.klass}|${r.editedFamily}|${r.salve?.code}')));
    if (key == _tipInfoKey && _tipInfo != null) return _tipInfo!;
    final out = <String, TipInfo>{};
    final count = <String, int>{};
    for (final r in records) {
      final h = header.build(r);
      final n = count.update(h, (v) => v + 1, ifAbsent: () => 1);
      final t = r.taxonomy;
      out[n == 1 ? h : '${h}_$n'] = TipInfo(
        species: t.binomial,
        genus: t.genus,
        family: t.family,
        order: t.order,
        klass: t.klass,
        phylum: t.phylum,
        kingdom: t.kingdom,
        accession: r.accession,
        voucher: (r.voucher ?? '').replaceFirst(RegExp(r'^(specimen\s+)?(voucher|isolate|strain|specimen)\s+', caseSensitive: false), ''),
        locality: r.locality ?? '',
        latLon: r.latLon ?? '',
        status: r.salve?.code ?? '',
        statusName: r.salve?.categoryName ?? '',
        commonName: (r.salve?.commonNames ?? '').split(',').first.trim(),
        endemic: r.salve?.endemic ?? '',
        biomes: r.salve?.biomes ?? '',
        trend: r.salve?.populationTrend ?? '',
        officialList: r.salve?.officialList ?? '',
        threats: r.salve?.threats.length ?? 0,
      );
    }
    _tipInfoKey = key;
    return _tipInfo = out;
  }

  String describeExclusions() {
    if (concat.excludePositions.isEmpty && concat.perLocusExclude.isEmpty) return 'nothing';
    final parts = <String>[
      if (concat.excludePositions.isNotEmpty) 'position(s) ${concat.excludePositions.join('+')} in all coding loci',
      for (final e in concat.perLocusExclude.entries) '${e.key}: ${e.value.join('+')}',
    ];
    return parts.join('; ');
  }
}
