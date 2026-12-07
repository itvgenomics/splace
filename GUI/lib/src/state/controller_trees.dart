part of 'project_controller.dart';

/// Step 7: maximum-likelihood trees (IQ-TREE, RAxML-NG), gene trees and
/// the trees shown in step 8.
extension TreeSteps on ProjectController {

  String _runDir(String engine) {
    final stamp = DateTime.now().toIso8601String().replaceAll(RegExp(r'[:.]'), '-').substring(0, 19);
    return dir(p.join('06_trees', '${engine}_$stamp'));
  }

  int get _partitionCount => _partitioned ? matrix!.partitions.length : 0;

  /// A mixed matrix is always partitioned (one partition per type at least).
  bool get _partitioned => matrix != null && matrix!.partitions.isNotEmpty && (effectiveScheme != PartitionScheme.none || matrix!.isMixed);

  /// What IQ-TREE reads: the PHYLIP and the partition file; a mixed matrix
  /// only its partition file (which names one file per type), so it runs
  /// from the folder of the matrix ([cwd]).
  ({String? alignment, String? partitions, String? cwd}) get _iqInput {
    if (matrix?.isMixed ?? false) {
      final part = matrixFiles['iqtree']!;
      return (alignment: null, partitions: p.basename(part), cwd: p.dirname(part));
    }
    return (alignment: matrixFiles['phylip'], partitions: _partitioned ? matrixFiles['iqtree'] : null, cwd: null);
  }

  /// The RAxML-NG `--data-type` of the matrix (none for a mixed one).
  String? get _raxmlDataType => (matrix?.isMixed ?? false) ? null : (matrix?.isProtein ?? false ? 'AA' : 'DNA');

  String iqtreeCommandPreview(IqtreeOptions options) {
    final exe = tools[ExternalTool.iqtree]?.executable ?? 'iqtree3';
    return multilineCommand(
      p.basename(exe),
      options.args(
        alignment: (matrix?.isMixed ?? false) ? null : (matrixFiles['phylip'] ?? 'concatenated.phy'),
        partitions: _partitioned ? (matrixFiles['iqtree'] ?? 'partitions_iqtree.nex') : null,
        prefix: '06_trees/iqtree/splace',
        partitionCount: _partitionCount,
      ),
    );
  }

  /// The RAxML-NG tree search as it will run (the `--parse` check and,
  /// with ModelFinder, IQ-TREE's model selection come before it).
  String raxmlCommandPreview(RaxmlOptions options, {required RaxmlModels models, String? fixedModel}) {
    final exe = tools[ExternalTool.raxmlng]?.executable ?? 'raxml-ng';
    const prefix = '06_trees/raxmlng/splace';
    final args = switch (models) {
      RaxmlModels.moose => options.allArgs(
          msa: matrixFiles['phylip'] ?? 'concatenated.phy',
          model: _partitioned ? 'auto=${matrixFiles['raxml'] ?? 'partitions_raxml.txt'}' : (matrix?.isProtein ?? false ? 'AA' : 'DNA'),
          prefix: prefix,
          moose: true,
          dataType: _raxmlDataType),
      _ => options.allArgs(msa: '$prefix.raxml.rba', prefix: prefix),
    };
    return multilineCommand(p.basename(exe), args);
  }

  /// Feeds one line of IQ-TREE/RAxML-NG output to the progress modal.
  void _treeLine(String line, [TreeProgress? progress, String? item]) {
    final m = modal;
    if (m == null) return;
    m.addTail(line, item);
    final p = progress ?? m.tree;
    if (p == null) return;
    if (p.add(line) || item == null) {
      if (item != null) _item(item, progress: p.fraction);
      _notify();
    }
  }

  List<SeqRecord> _geneTreeInput(LocusState l) => _aln(l)!;

  TreeProgress _iqProgress(IqtreeOptions o) => TreeProgress(stages: [
        TreeStage.prepare,
        if (ProjectController._usesModelFinder(o.model)) TreeStage.modelFinder,
        TreeStage.search,
        if (o.ufboot > 0 || o.alrt > 0 || o.classicBootstrap > 0) TreeStage.support,
        TreeStage.finish,
      ]);

  Future<void> runIqtree(IqtreeOptions options, {bool perGene = false}) {
    if (!_namesOk('IQ-TREE')) return Future.value();
    final modal = TaskModal(ModalKind.iqtree, options.model)..tree = _iqProgress(options);
    if (perGene) {
      for (final l in loci.values.where((l) => l.included && _aln(l) != null && _geneTreeInput(l).length >= 4)) {
        modal.items[l.name] = ModalItem();
      }
    }
    return _task(modal: modal, 'IQ-TREE', (cancel) async {
        final run = await _iqtreeRun(options, cancel, modal.tree!);
        final t = modal.tree!;
        final done = UiText('treeDone', 'ML tree done${t.bestModel == null ? '' : ' · ${t.bestModel}'}${t.bestLogL == null ? '' : ' · lnL ${t.bestLogL}'}',
            [t.bestModel ?? '', '${t.bestLogL ?? ''}', '0']);
        // A result ends the modal (full bar, "done"): with per-gene trees it
        // waits for the last gene; until then the line only reports it.
        if (perGene && !cancel.isCancelled) {
          modal.message = done;
          _notify();
          await _geneTrees(await _require(ExternalTool.iqtree), run, options, cancel);
        }
        modal.say(done);
        _notify();
      });
  }

  /// One IQ-TREE analysis of the supermatrix; [item] names the line of a
  /// shared modal that shows its progress (both programs at once).
  Future<TreeRun> _iqtreeRun(IqtreeOptions options, CancelToken cancel, TreeProgress progress, {String? item}) async {
    final tool = await _require(ExternalTool.iqtree);
    if (matrix == null) throw StateError('Build the supermatrix first.');
    final run = TreeRun('IQ-TREE', _runDir('iqtree'))
      ..iqtree = options
      ..data = runData;
    treeRuns.insert(0, run);
    _notify();
    return _failRun(run, () => _iqtreeBody(tool, run, options, cancel, progress, item: item));
  }

  /// The supermatrix a tree run uses now, with its options.
  RunData? get runData {
    final m = matrix;
    if (m == null) return null;
    final o = concat;
    return RunData(
      taxa: m.taxa.length,
      sites: m.length,
      partitions: m.partitions.length,
      loci: m.locusRanges.keys.toList(),
      dataType: m.dataType,
      scheme: effectiveScheme,
      trimmed: useTrimmed && loci.values.any((l) => l.included && l.trimmed != null),
      excluded: o.excludePositions,
      perLocusExcluded: o.perLocusExclude.length,
      outgroups: m.outgroups,
    );
  }

  /// Marks [run] as failed, with the reason, when [body] throws.
  Future<TreeRun> _failRun(TreeRun run, Future<TreeRun> Function() body) async {
    try {
      return await body();
    } catch (e) {
      run
        ..status = StepStatus.error
        ..error ??= ProjectController._errorText(e);
      _notify();
      rethrow;
    }
  }

  Future<TreeRun> _iqtreeBody(ResolvedTool tool, TreeRun run, IqtreeOptions options, CancelToken cancel, TreeProgress progress, {String? item}) async {
    final input = _iqInput;
    final args = options.args(
      alignment: input.alignment,
      partitions: input.partitions,
      prefix: p.join(run.directory, 'splace'),
      partitionCount: _partitionCount,
    );
    run.command = '${tool.description} ${args.join(' ')}';
    run.commandDisplay = multilineCommand(tool.description, args);
    final out = await runTool(tool, args, workingDirectory: input.cwd ?? run.directory, cancel: cancel, onLog: (m) {
      log(m, source: 'IQ-TREE');
      run.addTail(m);
      _treeLine(m, progress, item);
    });
    progress.finish();
    _collectOutputs(run, {
      'tree': 'splace.treefile',
      'consensus': 'splace.contree',
      'report': 'splace.iqtree',
      'log': 'splace.log',
    });
    run.status = out.ok && run.treeFile != null ? StepStatus.done : StepStatus.error;
    _notify();
    if (run.status == StepStatus.error) {
      throw StateError(out.cancelled ? 'cancelled' : (out.ok ? 'IQ-TREE wrote no tree' : 'IQ-TREE ${out.describe}'));
    }
    run.bestModel = progress.bestModel;
    return run;
  }

  /// IQ-TREE and RAxML-NG at the same time on the supermatrix, each with
  /// half of the threads, so the computer is not overloaded.
  Future<void> runBoth(IqtreeOptions iq, RaxmlOptions rx, {RaxmlModels models = RaxmlModels.moose, String? fixedModel}) {
    if (!_namesOk('Tree inference')) return Future.value();
    final total = math.max(2, threads);
    final forIq = total ~/ 2, forRx = total - total ~/ 2;
    final iqo = iq.copyWith(threads: '$forIq', maxThreads: forIq);
    final rxo = rx.copyWith(maxThreads: forRx);
    final modal = TaskModal(ModalKind.bothTrees, '$forIq + $forRx')
      ..items['IQ-TREE'] = ModalItem()
      ..items['RAxML-NG'] = ModalItem();
    return _task(modal: modal, 'IQ-TREE + RAxML-NG', (cancel) async {
        log('Running IQ-TREE ($forIq threads) and RAxML-NG ($forRx threads) together', source: 'Trees');
        final pi = _iqProgress(iqo), pr = _rxProgress(rxo, models);
        modal.trees
          ..['IQ-TREE'] = pi
          ..['RAxML-NG'] = pr;
        _notify();
        var failed = 0;
        Future<void> one(String name, TreeProgress p, Future<TreeRun> Function() body) async {
          _item(name, state: ItemState.running, progress: 0.01);
          try {
            await body();
            _item(name, state: ItemState.done, progress: 1, note: [?p.bestModel, if (p.bestLogL != null) 'lnL ${p.bestLogL}'].join(' · '));
          } catch (e) {
            failed++;
            _item(name, state: cancel.isCancelled ? ItemState.skipped : ItemState.failed, note: ProjectController._errorText(e));
            _notify();
          }
        }

        await Future.wait([
          one('IQ-TREE', pi, () => _iqtreeRun(iqo, cancel, pi, item: 'IQ-TREE')),
          one('RAxML-NG', pr, () => _raxmlRun(rxo, cancel, pr, models: models, fixedModel: fixedModel, item: 'RAxML-NG', threads: forRx)),
        ]);
        if (failed == 2) throw StateError(cancel.isCancelled ? 'cancelled' : 'both analyses failed');
        modal.say(failed == 0 ? const UiText('bothDone', 'Both trees done') : const UiText('bothOneFailed', 'One analysis failed'));
        _notify();
      });
  }

  /// "Also infer per-gene trees": one IQ-TREE run per marker alignment.
  Future<void> _geneTrees(ResolvedTool tool, TreeRun run, IqtreeOptions options, CancelToken cancel) async {
    final genesDir = p.join(run.directory, 'gene_trees');
    Directory(genesDir).createSync(recursive: true);
    final genes = loci.values.where((l) => l.included && _aln(l) != null && _aln(l)!.length >= 4).toList();
    // A gene alignment is short: many threads on one of them slow it down
    // (IQ-TREE warns "Number of threads seems too high for short
    // alignments"). The genes run side by side instead, one or two threads
    // each, within the threads of the run.
    final budget = math.max(1, options.maxThreads ?? int.tryParse(options.threads) ?? threads);
    final perGene = budget >= 8 ? 2 : 1;
    final parallel = math.max(1, budget ~/ perGene);
    log('Per-gene trees: ${genes.length} gene(s), $parallel at a time, $perGene thread(s) each', source: 'IQ-TREE');
    var done = 0;
    await _pool(genes, parallel, cancel, reportProgress: false, (l) async {
      final name = sanitizeTaxonName(l.name);
      final fasta = p.join(genesDir, '$name.fasta');
      await File(fasta).writeAsString(writeFasta(_aln(l)!));
      final geneOptions = IqtreeOptions(
        model: options.model.contains('MERGE') ? options.model.replaceAll('+MERGE', '') : options.model,
        ufboot: options.ufboot,
        alrt: options.alrt,
        classicBootstrap: options.classicBootstrap,
        threads: '$perGene',
        seed: options.seed,
        outgroup: options.outgroup.where((o) => _aln(l)!.any((r) => r.header == o)).toList(),
        bnni: options.bnni,
        nstop: options.nstop,
        perturbation: options.perturbation,
        extra: options.extra,
      );
      final progress = TreeProgress(stages: [
        TreeStage.prepare,
        if (ProjectController._usesModelFinder(geneOptions.model)) TreeStage.modelFinder,
        TreeStage.search,
        if (geneOptions.ufboot > 0 || geneOptions.alrt > 0 || geneOptions.classicBootstrap > 0) TreeStage.support,
        TreeStage.finish,
      ]);
      _item(l.name, state: ItemState.running, progress: 0.01, note: 'IQ-TREE');
      final out = await runTool(tool, geneOptions.args(alignment: fasta, prefix: p.join(genesDir, '${name}_tree')),
          workingDirectory: genesDir, cancel: cancel, onLog: (m) {
        log(m, source: 'IQ-TREE ${l.name}');
        _treeLine(m, progress, l.name);
      });
      run.geneTrees[l.name] = out.ok;
      _item(l.name,
          progress: 1,
          state: out.ok ? ItemState.done : (cancel.isCancelled ? ItemState.skipped : ItemState.failed),
          note: out.ok ? (progress.bestModel ?? 'ML tree') : 'exit code ${out.exitCode}');
      _progress(++done, genes.length, l.name);
      _notify();
    });
    // In the order of the markers, whichever finished first.
    final byGene = {for (final l in genes) if (run.geneTrees.containsKey(l.name)) l.name: run.geneTrees[l.name]!};
    run.geneTrees
      ..clear()
      ..addAll(byGene);
    log('Per-gene trees: ${run.geneTrees.values.where((v) => v).length}/${genes.length} → $genesDir',
        source: 'IQ-TREE', level: LogLevel.success);
  }

  /// RAxML-NG with the models chosen by its own MOOSE (RAxML-NG 2), by
  /// IQ-TREE's ModelFinder (restricted to models RAxML-NG supports) or one
  /// fixed model for every partition.
  Future<void> runRaxml(RaxmlOptions options, {RaxmlModels models = RaxmlModels.moose, String? fixedModel}) {
    if (!_namesOk('RAxML-NG')) return Future.value();
    final modal = TaskModal(ModalKind.raxml, switch (models) {
      RaxmlModels.moose => 'MOOSE',
      RaxmlModels.modelFinder => 'ModelFinder',
      RaxmlModels.fixed => fixedModel ?? 'GTR+G',
    })
      ..tree = _rxProgress(options, models);
    return _task(modal: modal, 'RAxML-NG', (cancel) async {
        await _raxmlRun(options, cancel, modal.tree!, models: models, fixedModel: fixedModel);
        final t = modal.tree!;
        modal.say(UiText('treeDone', 'ML tree done${t.bestLogL == null ? '' : ' · lnL ${t.bestLogL}'}${t.bootDone == null ? '' : ' · ${t.bootDone} bootstrap replicates'}',
            ['', '${t.bestLogL ?? ''}', '${t.bootDone ?? 0}']));
        _notify();
      });
  }

  TreeProgress _rxProgress(RaxmlOptions options, RaxmlModels models) {
    final boots = options.bootstraps.trim();
    final support = options.needsReplicates && boots.isNotEmpty && boots != '0';
    return TreeProgress(raxml: true, stages: [
      TreeStage.prepare,
      if (models != RaxmlModels.fixed) TreeStage.modelFinder,
      TreeStage.search,
      if (support || options.metrics.isNotEmpty) TreeStage.support,
      TreeStage.finish,
    ]);
  }

  /// One RAxML-NG analysis; [item] names its line in a shared modal and
  /// [threads] caps IQ-TREE's ModelFinder when both programs run together.
  Future<TreeRun> _raxmlRun(RaxmlOptions options, CancelToken cancel, TreeProgress progress,
      {required RaxmlModels models, String? fixedModel, String? item, int? threads}) async {
    final raxml = await _require(ExternalTool.raxmlng);
    if (matrix == null) throw StateError('Build the supermatrix first.');
    final major = int.tryParse(raxml.version?.split('.').first ?? '');
    if (major != null && major < 2 && (models == RaxmlModels.moose || options.fast || options.metrics.any((m) => m.index > 1))) {
      throw StateError('RAxML-NG ${raxml.version} found (${raxml.description}); MOOSE, --fast and the SH-aLRT/EBG/RBS supports need RAxML-NG 2.0 or newer.');
    }
    final defaultModel = fixedModel ?? (matrix!.isProtein ? 'LG+G' : 'GTR+G');
    final run = TreeRun('RAxML-NG', _runDir('raxmlng'))
      ..raxml = options
      ..data = runData
      ..models = models
      ..fixedModel = models == RaxmlModels.fixed ? defaultModel : null;
    treeRuns.insert(0, run);
    _notify();
    return _failRun(run, () => _raxmlBody(raxml, run, options, cancel, progress,
        models: models, defaultModel: defaultModel, item: item, threads: threads));
  }

  Future<TreeRun> _raxmlBody(ResolvedTool raxml, TreeRun run, RaxmlOptions options, CancelToken cancel, TreeProgress progress,
      {required RaxmlModels models, required String defaultModel, String? item, int? threads}) async {
    void rlog(String m) {
      log(m, source: 'RAxML-NG');
      run.addTail(m);
    }

    var model = _partitioned ? matrixFiles['raxml']! : defaultModel;
    if (_partitioned && models == RaxmlModels.fixed) {
      model = p.join(run.directory, 'partitions_fixed.txt');
      await File(model).writeAsString(matrix!.toRaxmlPartitions(defaultModel: defaultModel));
    }

    // A mixed matrix: ModelFinder's scheme counts the sites of each file
    // apart, so RAxML-NG chooses the models itself (MOOSE).
    if (models == RaxmlModels.modelFinder && matrix!.isMixed) {
      rlog('Mixed DNA + amino-acid matrix: the models are selected by RAxML-NG (MOOSE) instead of ModelFinder');
      models = RaxmlModels.moose;
    }
    if (models == RaxmlModels.modelFinder) {
      final iq = await _require(ExternalTool.iqtree);
      final mfPrefix = p.join(run.directory, 'modelfinder');
      rlog('Selecting partitioning scheme and models with IQ-TREE ModelFinder (--mset raxml)…');
      final input = _iqInput;
      final mf = await runTool(
        iq,
        IqtreeOptions(model: _partitioned ? 'MF+MERGE' : 'MF', raxmlModelsOnly: true, threads: '${threads ?? this.threads}')
            .args(alignment: input.alignment, partitions: input.partitions, prefix: mfPrefix, partitionCount: _partitionCount),
        workingDirectory: input.cwd ?? run.directory,
        cancel: cancel,
        onLog: (m) {
          log(m, source: 'ModelFinder');
          run.addTail(m);
          _treeLine(m, progress, item);
        },
      );
      if (!mf.ok) throw StateError(mf.cancelled ? 'cancelled' : 'ModelFinder failed (${mf.describe}).');
      final schemeFile = File('$mfPrefix.best_scheme.nex');
      if (schemeFile.existsSync()) {
        final converted = schemeToRaxml(parseIqtreeNexusScheme(await schemeFile.readAsString()));
        model = p.join(run.directory, 'partitions_modelfinder.txt');
        await File(model).writeAsString(converted.partitions);
        run.notes.addAll(converted.replaced);
        converted.replaced.forEach(rlog);
        rlog('Scheme for RAxML-NG:\n${converted.partitions}');
      } else {
        // Unpartitioned: read the single best model from the report.
        final report = await File('$mfPrefix.iqtree').readAsString();
        final best = RegExp(r'Best-fit model according to \w+:\s*(\S+)').firstMatch(report)?.group(1);
        model = (best == null ? null : iqtreeModelToRaxml(best)) ?? defaultModel;
        rlog('Best model: $best → RAxML-NG: $model');
      }
    }

    // MOOSE: `DNA`/`AA` for one partition, `auto=<file>` for several
    // (the models in the file are replaced by the selected ones).
    final moose = models == RaxmlModels.moose;
    if (moose) model = _partitioned ? 'auto=$model' : (matrix!.isProtein ? 'AA' : 'DNA');

    final prefix = p.join(run.directory, 'splace');
    final dataType = _raxmlDataType;
    final parse = await runTool(raxml, options.parseArgs(msa: matrixFiles['phylip']!, model: model, prefix: prefix, dataType: moose ? dataType : null),
        workingDirectory: run.directory, cancel: cancel, onLog: rlog);
    if (!parse.ok) throw StateError(parse.cancelled ? 'cancelled' : 'RAxML-NG could not read the alignment/partitions (${parse.describe}).');
    final logFile = File('$prefix.raxml.log');
    if (logFile.existsSync()) {
      final s = parseRaxmlLog(await logFile.readAsString());
      rlog('RAxML-NG recommends ${s.recommendedThreads ?? '?'} thread(s); memory ${s.memory ?? '?'}');
    }

    // The .rba keeps the models it was parsed with, so MOOSE reads the
    // PHYLIP file again.
    final allArgs = moose
        ? options.allArgs(msa: matrixFiles['phylip']!, model: model, prefix: prefix, moose: true, dataType: dataType)
        : options.allArgs(msa: '$prefix.raxml.rba', prefix: prefix);
    run.command = '${raxml.description} ${allArgs.join(' ')}';
    run.commandDisplay = multilineCommand(raxml.description, allArgs);
    final output = StringBuffer();
    void onLog(String m) {
      rlog(m);
      output.writeln(m);
      _treeLine(m, progress, item);
    }

    var all = await runTool(raxml, allArgs, workingDirectory: run.directory, cancel: cancel, onLog: onLog);
    // A crash (seen once after 40 min of bootstrapping, 0xC0000005 on
    // Windows) does not lose the work: RAxML-NG resumes from its
    // checkpoint when run again without --redo.
    for (var attempt = 1; !all.ok && !all.cancelled && attempt <= 2 && File('$prefix.raxml.ckp').existsSync(); attempt++) {
      final why = 'RAxML-NG stopped: ${all.describe}. Resuming from its checkpoint (attempt $attempt of 2)…';
      log(why, source: 'RAxML-NG', level: LogLevel.warn);
      run
        ..addTail(why)
        ..notes.add('Resumed from checkpoint after ${all.describe}');
      all = await runTool(raxml, [for (final a in allArgs) if (a != '--redo') a],
          workingDirectory: run.directory, cancel: cancel, onLog: onLog);
    }
    progress.finish();
    _collectOutputs(run, {
      'tree': 'splace.raxml.support',
      for (final m in RaxmlSupport.values) m.outputKey: 'splace.raxml.${m.suffix}',
      'bestTree': 'splace.raxml.bestTree',
      'bootstraps': 'splace.raxml.bootstraps',
      'model': 'splace.raxml.bestModel',
      'log': 'splace.raxml.log',
    });
    run.treeFile = run.outputs['tree'] ??
        [for (final m in options.metrics) run.outputs[m.outputKey]].nonNulls.firstOrNull ??
        run.outputs['bestTree'];
    // Majority-rule consensus of the bootstrap replicates (the tree step 9
    // shows first, as IQ-TREE's .contree).
    final reps = run.outputs['bootstraps'];
    if (all.ok && reps != null && !cancel.isCancelled) {
      final cPrefix = p.join(run.directory, 'splace_consensus');
      final cons = await runTool(raxml, ['--consense', 'MR', '--tree', reps, '--prefix', cPrefix, '--redo'],
          workingDirectory: run.directory, cancel: cancel, onLog: rlog);
      final file = File('$cPrefix.raxml.consensusTreeMR');
      if (cons.ok && file.existsSync()) {
        run.outputs['consensus'] = file.path;
        run.notes.add('Majority-rule consensus of the bootstrap replicates (--consense MR)');
      } else {
        rlog('RAxML-NG could not build the consensus tree (${cons.describe})');
      }
    }
    if (moose) {
      final chosen = parseMooseModels(output.toString());
      run.mooseModels.addAll(chosen);
      if (chosen.length == 1) {
        run.bestModel = chosen.single;
        run.notes.add('MOOSE: ${chosen.single}');
      } else if (chosen.isNotEmpty) {
        run.notes.add('MOOSE: ${chosen.length} partition models');
      }
    }
    if (run.outputs['log'] != null) {
      final s = parseRaxmlLog(await File(run.outputs['log']!).readAsString());
      if (s.finalLogLikelihood != null) run.notes.add('Final lnL ${s.finalLogLikelihood}');
      if (s.bootstrapTrees != null) run.notes.add('Bootstrap converged after ${s.bootstrapTrees} replicates');
    }
    run.status = all.ok && run.treeFile != null ? StepStatus.done : StepStatus.error;
    if (run.status == StepStatus.error) {
      throw StateError(all.cancelled ? 'cancelled' : (all.ok ? 'RAxML-NG wrote no tree' : 'RAxML-NG ${all.describe}'));
    }
    _notify();
    return run;
  }

  /// Trees that can be shown in step 9: (run, kind, gene, path). Kind is
  /// `tree`, `consensus`, `treeFBP`/`treeTBE`/`treeRBS`/`treeSH`/`treeEBG`,
  /// `bestTree`, `datedMCMCtree`/`datedR8s` (the run's tree dated, in Ma)
  /// or `gene`.
  List<({TreeRun run, String kind, String? gene, String path})> get viewableTrees => [
        for (final r in treeRuns.where((r) => r.status == StepStatus.done)) ...[
          for (final k in ['consensus', 'tree', for (final m in RaxmlSupport.values) m.outputKey, 'bestTree', 'datedMCMCtree', 'datedR8s'])
            if (r.outputs[k] != null) (run: r, kind: k, gene: null, path: r.outputs[k]!),
          for (final g in r.geneTrees.entries)
            if (g.value && File(p.join(r.directory, 'gene_trees', '${sanitizeTaxonName(g.key)}_tree.treefile')).existsSync())
              (run: r, kind: 'gene', gene: g.key, path: p.join(r.directory, 'gene_trees', '${sanitizeTaxonName(g.key)}_tree.treefile')),
        ],
      ];

  void viewTree(String? path) {
    treeToView = path;
    _notify();
  }

  /// Keeps the figure of [tree] (no rebuild: the viewer already shows it).
  void setTreeFigure(String tree, Map<String, dynamic> figure) {
    treeFigures[tree] = figure;
    if (_watchUnsaved) _scheduleUnsavedCheck();
  }

  void _collectOutputs(TreeRun run, Map<String, String> candidates) {
    for (final e in candidates.entries) {
      final f = p.join(run.directory, e.value);
      if (File(f).existsSync()) run.outputs[e.key] = f;
    }
    run.treeFile ??= run.outputs['tree'];
  }
}
