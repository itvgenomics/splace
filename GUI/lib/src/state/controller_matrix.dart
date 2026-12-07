part of 'project_controller.dart';

/// Step 6: the supermatrix, its partitions and outgroups.
extension MatrixSteps on ProjectController {
  void setUseTrimmed(bool v) {
    useTrimmed = v;
    matrix = null;
    overview = null;
    _notify();
  }

  List<SeqRecord>? _aln(LocusState l) => useTrimmed ? l.alignment : l.aligned;

  int _frame(LocusState l) => useTrimmed ? l.alignmentFrame : l.frame;

  /// Codon positions of the alignment used downstream are known.
  bool codonPositionsUsable(LocusState l) => useTrimmed ? l.codonPositionsKnown : l.coding && !l.isProtein;

  bool get proteinData => loci.values.any((l) => l.included && l.isProtein && l.aligned != null);

  /// Amino-acid and DNA alignments together (CDS as amino acids, rRNA as
  /// DNA): a mixed matrix.
  bool get mixedData => proteinData && loci.values.any((l) => l.included && !l.isProtein && l.aligned != null);

  int get _alignmentsKey => Object.hashAll([
        useTrimmed,
        for (final l in loci.values)
          if (l.included && _aln(l) != null) identityHashCode(_aln(l)),
      ]);

  /// Computes [outgroupSuggestion] when the alignments changed.
  Future<void> suggestOutgroups() async {
    final key = _alignmentsKey;
    if (outgroupSuggesting || key == _outgroupKey) return;
    final input = [
      for (final l in loci.values)
        if (l.included && _aln(l) != null) LocusAlignment(l.name, _aln(l)!),
    ];
    if (input.isEmpty) return;
    outgroupSuggesting = true;
    _notify();
    try {
      outgroupSuggestion = await Isolate.run(() => suggestOutgroup(input));
      _outgroupKey = key;
      final s = outgroupSuggestion;
      if (s != null) {
        log('Outgroup suggested from the p-distances of ${s.loci} alignment(s): ${s.taxa.join(', ')} '
            '(mean distance to the ingroup ${s.between.toStringAsFixed(3)}, within the ingroup ${s.within.toStringAsFixed(3)})'
            '${s.confident ? '' : ' — no clearly separate group; the most distant taxon is offered'}');
      }
    } catch (e) {
      log('Outgroup suggestion failed: $e', level: LogLevel.warn);
    } finally {
      outgroupSuggesting = false;
      _notify();
    }
  }

  /// What the matrix depends on besides the alignments: the alignments
  /// used (trimmed or not), the partitions, exclusions, taxa kept and the
  /// outgroup.
  String get _matrixParams {
    final o = concat;
    return [
      useTrimmed,
      effectiveScheme.name,
      (o.excludePositions.toList()..sort()).join(','),
      (o.perLocusExclude.entries.map((e) => '${e.key}:${(e.value.toList()..sort()).join(',')}').toList()..sort()).join(';'),
      o.minLociPerTaxon,
      o.missingPolicy.name,
      o.replaceGapsWithMissing,
      o.outgroups.join(','),
    ].join('|');
  }

  /// The matrix was made with other options: build it again (the trees
  /// wait).
  bool get matrixStale =>
      matrix != null && ((_matrixParamsUsed != null && _matrixParamsUsed != _matrixParams) || !_sameInputs(_matrixInputs, _matrixInputsNow));

  /// The alignment each included marker gives the supermatrix now.
  Map<String, List<SeqRecord>?> get _matrixInputsNow => {
        for (final l in loci.values)
          if (l.included && _aln(l) != null) l.name: _aln(l),
      };

  /// [used] (what a result was made from) is what there is [now]: the same
  /// markers, each with the very same alignment.
  static bool _sameInputs(Map<String, List<SeqRecord>?>? used, Map<String, List<SeqRecord>?> now) =>
      used == null || (used.length == now.length && used.entries.every((e) => now.containsKey(e.key) && identical(now[e.key], e.value)));

  void setConcat(ConcatOptions o) {
    concat = o;
    _notify();
  }

  /// The partition schemes that mean something for these alignments, the
  /// recommended first:
  /// - one marker: by codon position when its codon positions are known
  ///   (by locus would be a single partition), else one partition;
  /// - several markers without known codon positions (non-coding, protein,
  ///   fragments without a confirmed frame, frame lost in trimming): by
  ///   locus, or none;
  /// - several markers, some coding: every scheme.
  List<PartitionScheme> get partitionSchemes {
    final inc = loci.values.where((l) => l.included && (l.aligned != null)).toList();
    final codons = inc.any((l) => codonPositionsUsable(l));
    if (inc.length <= 1) return codons ? const [PartitionScheme.byCodonPosition, PartitionScheme.none] : const [PartitionScheme.none];
    return codons
        ? const [PartitionScheme.byLocusAndCodon, PartitionScheme.byLocus, PartitionScheme.byCodonPosition, PartitionScheme.none]
        : const [PartitionScheme.byLocus, PartitionScheme.none];
  }

  /// The scheme used: the one chosen when it applies, else the recommended
  /// one for these alignments (one gene chosen "by locus and codon" is
  /// partitioned by codon position).
  PartitionScheme get effectiveScheme {
    final allowed = partitionSchemes;
    if (allowed.contains(concat.scheme)) return concat.scheme;
    // The nearest meaning: codons kept when asked for and possible.
    if (concat.scheme == PartitionScheme.byLocusAndCodon && allowed.contains(PartitionScheme.byCodonPosition)) return PartitionScheme.byCodonPosition;
    if (concat.scheme == PartitionScheme.byCodonPosition && allowed.contains(PartitionScheme.byLocus)) return PartitionScheme.byLocus;
    return allowed.first;
  }

  Future<void> buildMatrix() async {
    if (!_namesOk('Supermatrix')) return;
    await _buildMatrix();
  }

  Future<void> _buildMatrix() => _task(modal: TaskModal(ModalKind.matrix, '')..total = 2, 'Building supermatrix', (_) async {
        final included = loci.values.where((l) => l.included && _aln(l) != null).toList();
        if (included.isEmpty) throw StateError('No alignments available.');
        final mixed = mixedData;
        final protein = proteinData && !mixed;
        final scheme = effectiveScheme;
        if (scheme != concat.scheme) log('Partitions: ${concat.scheme.name} does not apply to these alignments; ${scheme.name} is used');
        if (mixed) {
          log('Mixed matrix: ${included.where((l) => !l.isProtein).length} DNA marker(s) first, then '
              '${included.where((l) => l.isProtein).length} amino-acid marker(s); each partition keeps its type '
              '(IQ-TREE reads one file per type, RAxML-NG one file with a DNA or protein model per partition, MrBayes datatype=mixed)');
        }
        final options = concat.copyWith(dataType: mixed ? SeqDataType.mixed : (protein ? SeqDataType.protein : SeqDataType.dna), scheme: scheme);
        final m = await _matrixInIsolate([
          // Loci whose frame was lost in trimming are one partition.
          for (final l in included) LocusAlignment(l.name, _aln(l)!, coding: codonPositionsUsable(l), frame: _frame(l), protein: l.isProtein),
        ], options);
        matrix = m;
        _matrixParamsUsed = _matrixParams;
        _matrixInputs = _matrixInputsNow;
        _progress(1, 2, 'writing PHYLIP, FASTA, NEXUS and partition files');
        final out = dir('05_matrix');
        final files = {
          'phylip': p.join(out, 'concatenated.phy'),
          'fasta': p.join(out, 'concatenated.fasta'),
          'nexus': p.join(out, 'concatenated.nex'),
          'partition': p.join(out, 'partitions.txt'),
          'raxml': p.join(out, 'partitions_raxml.txt'),
          'iqtree': p.join(out, 'partitions_iqtree.nex'),
        };
        await File(files['phylip']!).writeAsString(m.toPhylip());
        await File(files['fasta']!).writeAsString(m.toFasta());
        await File(files['nexus']!).writeAsString(m.toNexus());
        await File(files['partition']!).writeAsString(m.toPartitionTable());
        await File(files['raxml']!).writeAsString(m.toRaxmlPartitions());
        // A mixed matrix: IQ-TREE reads one file per type, named in its
        // partition file (it runs from this folder).
        if (m.isMixed) {
          files['phylip_dna'] = p.join(out, 'concatenated_dna.phy');
          files['phylip_protein'] = p.join(out, 'concatenated_protein.phy');
          await File(files['phylip_dna']!).writeAsString(m.toPhylipPart(protein: false));
          await File(files['phylip_protein']!).writeAsString(m.toPhylipPart(protein: true));
        }
        await File(files['iqtree']!).writeAsString(m.toIqtreePartitions());
        // Bases and gaps of every taxon in every locus (step 7 table).
        files['overview'] = p.join(out, 'matrix_overview.tsv');
        overview = await _overviewInIsolate(m);
        await File(files['overview']!).writeAsString(overview!.toTsv());
        matrixFiles
          ..clear()
          ..addAll(files);
        _progress(2, 2);
        modal?.say(UiText('matrixDone', '${m.taxa.length} taxa × ${m.length} sites · ${m.partitions.length} partition(s)',
            ['${m.taxa.length}', '${m.length}', '${m.partitions.length}']));
        log('Supermatrix: ${m.taxa.length} taxa × ${m.length} sites, ${m.partitions.length} partition(s), '
            '${(m.missingFraction * 100).toStringAsFixed(1)}% missing. Excluded: ${describeExclusions()}', level: LogLevel.success);
        if (m.droppedLoci.isNotEmpty) log('Dropped loci: ${m.droppedLoci.join(', ')}', level: LogLevel.warn);
        if (m.droppedTaxa.isNotEmpty) log('Dropped taxa: ${m.droppedTaxa.join(', ')}', level: LogLevel.warn);
        _notify();
      });

  Future<void> saveMatrixFile(String key, String target) async {
    final src = matrixFiles[key];
    if (src == null) return;
    await File(src).copy(target);
    log('Saved $target', level: LogLevel.success);
  }
}
