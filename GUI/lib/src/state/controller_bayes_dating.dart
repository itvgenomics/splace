part of 'project_controller.dart';

/// Bayesian inference (MrBayes) and molecular dating (MCMCtree of PAML and
/// r8s) of step 7: the programs run on the supermatrix and on the trees
/// of the finished runs; their files go to the run folders of 06_trees and
/// 08_dating.
extension BayesDatingSteps on ProjectController {
  // ----------------------------------------------------------- MrBayes ---

  /// The commands MrBayes will run (its `mrbayes` block), for the card.
  /// How MrBayes will run: with the bundled MPI (one process per chain), its
  /// independent runs side by side (one MrBayes each, joined by sump/sumt) or
  /// one process.
  ({({String mpiexec, String mb})? mpi, int procs, bool parallel}) mrbayesPlan(ResolvedTool? mb, MrBayesOptions o) {
    final mpi = mb == null ? null : _mrbayesMpi(mb);
    return (
      mpi: mpi,
      procs: math.max(1, math.min(o.runs * o.chains, Platform.numberOfProcessors)),
      parallel: mpi == null && o.runs > 1 && !o.stopRule,
    );
  }

  /// The commands MrBayes runs with [o], then its MrBayes block ([block]:
  /// the one written; otherwise a summary of the options).
  String mrbayesCommandPreview(MrBayesOptions o, {String? block}) {
    final mb = tools[ExternalTool.mrbayes];
    final plan = mrbayesPlan(mb, o);
    final exe = p.basename(mb?.executable ?? 'mb');
    final lines = <String>[
      if (plan.mpi case final mpi?)
        '${p.basename(mpi.mpiexec)} -n ${plan.procs} ${p.basename(mpi.mb)} splace.nex    # MPI: ${plan.procs} processes (${o.runs} runs × ${o.chains} chains)'
      else if (plan.parallel) ...[
        for (var i = 1; i <= o.runs; i++) '$exe splace_r$i.nex    # run $i (seed ${o.seed + 7919 * (i - 1)}), all at the same time',
        '$exe splace.nex    # sump + sumt of the ${o.runs} runs',
      ] else
        '$exe splace.nex',
      '',
      block?.trim() ??
          [
            'begin mrbayes;',
            '  mcmcp ngen=${o.generations} nruns=${o.runs} nchains=${o.chains} samplefreq=${o.sampleFreq}',
            '        burninfrac=${o.burnin}${o.stopRule ? ' stoprule=yes stopval=${o.stopValue}' : ''} seed=${o.seed}',
            '  mcmc; sump; sumt conformat=simple;',
            'end;',
          ].join('\n'),
    ];
    return lines.join('\n');
  }

  /// The `begin mrbayes; … end;` block of a NEXUS text.
  static String _mbBlock(String nexus) {
    final i = nexus.toLowerCase().indexOf('begin mrbayes;');
    return i < 0 ? '' : nexus.substring(i).trim();
  }

  /// Bayesian tree of the supermatrix with MrBayes. With
  /// [MrBayesModels.modelFinder], IQ-TREE's ModelFinder first chooses the
  /// scheme and models among those MrBayes has (`--mset mrbayes`).
  Future<void> runMrBayes(MrBayesOptions options) {
    if (!_namesOk('MrBayes')) return Future.value();
    // The stages of a tree run, as the IQ-TREE and RAxML-NG modals.
    final modal = TaskModal(ModalKind.mrbayes, '${options.runs} × ${options.chains} · ${options.generations}')
      ..tree = TreeProgress(
        stages: [
          TreeStage.prepare,
          if (options.models == MrBayesModels.modelFinder) TreeStage.modelFinder,
          TreeStage.search,
          TreeStage.support,
          TreeStage.finish,
        ],
        generations: options.generations,
      );
    return _task(modal: modal, 'MrBayes', (cancel) async {
      final mb = await _require(ExternalTool.mrbayes);
      if (matrix == null || matrixFiles['fasta'] == null) throw StateError('Build the supermatrix first.');
      final run = TreeRun('MrBayes', _runDir('mrbayes'))
        ..mrbayes = options
        ..data = runData;
      treeRuns.insert(0, run);
      _notify();
      await _failRun(run, () => _mrbayesBody(mb, run, options, cancel));
      final s = run.stats;
      modal.say(UiText('mrbayesDone', 'Bayesian tree done${s['asdsf'] == null ? '' : ' · ASDSF ${_g(s['asdsf']!)}'}', [_g(s['asdsf'] ?? double.nan)]));
      _notify();
    });
  }

  static String _g(double v) => v.isNaN ? '' : v.toStringAsPrecision(3);

  Future<TreeRun> _mrbayesBody(ResolvedTool mb, TreeRun run, MrBayesOptions options, CancelToken cancel) async {
    void mlog(String m) {
      log(m, source: 'MrBayes');
      run.addTail(m);
    }

    final protein = matrix!.isProtein;
    final outgroup = [
      for (final o in concat.outgroups)
        if (matrix!.taxa.contains(o)) o,
    ];
    final o = options.copyWith(outgroup: outgroup);
    var partitions = <MbPartition>[];
    var single = mrbayesModelFromIqtree(options.fixedModel) ?? const MrBayesModel();

    // ModelFinder's scheme of a mixed matrix counts each file apart: the
    // partitions of the matrix are used (DNA: the fixed model; amino acids:
    // aamodelpr=mixed).
    final mixed = matrix!.isMixed;
    if (mixed && options.models == MrBayesModels.modelFinder) {
      mlog('Mixed DNA + amino-acid matrix: one partition per marker, the DNA ones with ${single.source}, the amino-acid ones with aamodelpr=mixed');
    }
    if (options.models == MrBayesModels.modelFinder && !protein && !mixed) {
      final iq = await _require(ExternalTool.iqtree);
      final prefix = p.join(run.directory, 'modelfinder');
      final args = IqtreeOptions(
        model: _partitioned ? 'MF+MERGE' : 'MF',
        threads: '$threads',
      ).args(alignment: matrixFiles['phylip']!, partitions: _partitioned ? matrixFiles['iqtree'] : null, prefix: prefix, partitionCount: _partitionCount);
      final mf = await runTool(
        iq,
        [...args, '--mset', 'mrbayes'],
        workingDirectory: run.directory,
        cancel: cancel,
        onLog: (m) {
          log(m, source: 'ModelFinder');
          modal?.addTail(m);
          if (modal?.tree?.add(m) ?? false) _notifySoon();
        },
      );
      if (!mf.ok) throw StateError(mf.cancelled ? 'cancelled' : 'ModelFinder failed (${mf.describe}).');
      final scheme = File('$prefix.best_scheme.nex');
      if (scheme.existsSync()) {
        for (final e in parseIqtreeNexusScheme(await scheme.readAsString())) {
          final m = mrbayesModelFromIqtree(e.model);
          if (m == null) run.notes.add('${e.name}: ${e.model} → GTR+I+G');
          partitions.add(MbPartition(e.name, e.ranges, m ?? const MrBayesModel()));
        }
      } else {
        final report = await File('$prefix.iqtree').readAsString();
        final best = RegExp(r'Best-fit model according to \w+:\s*(\S+)').firstMatch(report)?.group(1);
        single = (best == null ? null : mrbayesModelFromIqtree(best)) ?? const MrBayesModel();
        run.bestModel = best;
      }
      run.mooseModels.addAll([for (final x in partitions) '${x.name}: ${x.model.source}']);
      modal?.tree
        ?..modelsDone = modal?.tree?.modelsTotal
        ..bestModel = partitions.isEmpty ? (run.bestModel ?? single.source) : null;
    } else if (_partitioned) {
      partitions = [for (final e in matrix!.partitions) MbPartition(e.name, e.rangeString, single, protein: matrix!.proteinPartition(e))];
    }

    final aln = [for (final r in parseFasta(await File(matrixFiles['fasta']!).readAsString())) (r.header.split(RegExp(r'\s')).first, r.sequence)];
    final nex = p.join(run.directory, 'splace.nex');
    String nexus(MrBayesOptions opts, {String prefix = 'splace', bool summarize = true, int? summaryOfRuns}) => mrbayesNexus(
          alignment: aln,
          options: opts,
          partitions: partitions,
          single: single,
          protein: protein,
          mixedDnaLength: mixed ? matrix!.dnaLength : 0,
          prefix: prefix,
          summarize: summarize,
          summaryOfRuns: summaryOfRuns,
        );
    // Several runs (and no stop rule, which compares them while they run):
    // each run is its own MrBayes process, all at the same time, joined at
    // the end by sump and sumt (ASDSF, PSRF and ESS across the runs).
    // MrBayes with MPI bundled next to mb (mb_mpi and its mpiexec): one
    // process per chain, the runs compared as they go (the stop rule works).
    final plan = mrbayesPlan(mb, o);
    final (:mpi, :procs, :parallel) = plan;
    final mainNexus = parallel ? nexus(o, summaryOfRuns: o.runs) : nexus(o);
    await File(nex).writeAsString(mainNexus);
    // One run's NEXUS when they run side by side (each its own seed).
    String runNexus(int i) => nexus(o.copyWith(runs: 1, seed: o.seed + 7919 * i, stopRule: false), prefix: 'splace_r${i + 1}', summarize: false);
    final mainTool = mpi == null ? mb : ResolvedTool(mb.tool, mpi.mpiexec, mb.runtime, version: mb.version);
    final mainArgs = mpi == null ? ['splace.nex'] : ['-n', '$procs', mpi.mb, 'splace.nex'];
    if (mpi != null) mlog('MPI: $procs process(es) (${o.runs} run(s) × ${o.chains} chain(s)) with the bundled MPI');
    run
      ..command = '${mainTool.description} ${mainArgs.join(' ')}'
      ..execution = mpi != null ? 'mpi:$procs' : (parallel ? 'parallel:${o.runs}' : 'single')
      ..commandDisplay = mrbayesCommandPreview(o,
          block: parallel ? '${_mbBlock(runNexus(0))}\n\n# splace.nex\n${_mbBlock(mainNexus)}' : _mbBlock(mainNexus));
    modal?.tree?.stage = TreeStage.search;
    _notify();
    final logFile = File(p.join(run.directory, 'mrbayes.log')).openWrite();
    final out = StringBuffer();
    void onLine(String m, {bool progress = true, String? tag}) {
      logFile.writeln(tag == null ? m : '[$tag] $m');
      out.writeln(m);
      final changed = progress && (modal?.tree?.add(m) ?? false);
      // The modal shows all that MrBayes prints (of the first run when they
      // run side by side).
      if (progress) modal?.addTail(m);
      if (mrbayesGeneration(m) == null) {
        if (m.contains('Average standard deviation') || m.contains('Error') || m.contains('error')) {
          log(tag == null ? m : '[$tag] $m', source: 'MrBayes');
        }
        run.addTail(m);
      }
      if (changed) _notifySoon();
    }

    if (parallel) {
      mlog('${o.runs} independent runs at the same time (one MrBayes each), joined at the end by sump and sumt');
      final runs = await Future.wait([
        for (var i = 0; i < o.runs; i++)
          () async {
            final name = 'splace_r${i + 1}.nex';
            await File(p.join(run.directory, name)).writeAsString(runNexus(i));
            // The progress follows the first run (they run side by side).
            return runTool(mb, [name], workingDirectory: run.directory, cancel: cancel, onLog: (m) => onLine(m, progress: i == 0, tag: 'run ${i + 1}'));
          }(),
      ]);
      final failed = runs.where((r) => !r.ok).toList();
      if (failed.isNotEmpty) {
        await logFile.close();
        throw StateError(failed.first.cancelled ? 'cancelled' : 'MrBayes ${failed.first.describe}');
      }
      // run i → splace.run<i>.t/.p, what sump and sumt of nruns read.
      for (var i = 1; i <= o.runs; i++) {
        for (final ext in const ['t', 'p']) {
          final f = File(p.join(run.directory, 'splace_r$i.$ext'));
          if (f.existsSync()) await f.copy(p.join(run.directory, 'splace.run$i.$ext'));
        }
      }
      modal?.tree?.add('Summarizing trees');
      _notifySoon();
    }
    final res = await runTool(
      mainTool,
      mainArgs,
      workingDirectory: run.directory,
      cancel: cancel,
      onLog: onLine,
    );
    await logFile.close();
    _collectOutputs(run, {'conTre': 'splace.con.tre', 'pstat': 'splace.pstat', 'trprobs': 'splace.trprobs', 'log': 'mrbayes.log', 'nexus': 'splace.nex'});
    final con = run.outputs['conTre'];
    final newick = con == null ? null : mrbayesConsensusNewick(await File(con).readAsString());
    if (newick != null) {
      final f = p.join(run.directory, 'splace.consensus.nwk');
      await File(f).writeAsString('$newick\n');
      run.outputs['consensus'] = f;
      run.treeFile = f;
    }
    final pstat = run.outputs['pstat'];
    final s = parseMrBayes(out.toString(), pstat: pstat == null ? null : await File(pstat).readAsString());
    run.stats
      ..clear()
      ..addAll({'asdsf': ?s.asdsf, 'maxPsrf': ?s.maxPsrf, 'minEss': ?s.minEss, 'marginalLnL': ?s.marginalLnL});
    run.notes.insertAll(0, [
      if (s.asdsf != null) 'ASDSF ${_g(s.asdsf!)}',
      if (s.maxPsrf != null) 'max PSRF ${_g(s.maxPsrf!)}',
      if (s.minEss != null) 'min ESS ${s.minEss!.round()}',
    ]);
    if (!s.converged) {
      run.notes.add('Not converged by the usual thresholds (ASDSF < 0.01, PSRF < 1.02, ESS ≥ 200): run more generations');
      log(
        'MrBayes: the runs did not converge by the usual thresholds (ASDSF ${_g(s.asdsf ?? double.nan)}, '
        'max PSRF ${_g(s.maxPsrf ?? double.nan)}, min ESS ${s.minEss?.round() ?? '?'}); run more generations.',
        level: LogLevel.warn,
        source: 'MrBayes',
      );
    }
    run.status = res.ok && run.treeFile != null ? StepStatus.done : StepStatus.error;
    if (run.status == StepStatus.done) {
      modal?.tree
        ?..stage = TreeStage.finish
        ..asdsf = s.asdsf ?? modal?.tree?.asdsf;
    }
    _notify();
    if (run.status == StepStatus.error) {
      throw StateError(res.cancelled ? 'cancelled' : (res.ok ? 'MrBayes wrote no consensus tree' : 'MrBayes ${res.describe}'));
    }
    return run;
  }

  // ------------------------------------------------------------ dating ---

  /// Tree runs whose tree can be dated: their ML tree (or MrBayes'
  /// consensus) with branch lengths.
  List<TreeRun> get datableRuns => [
    for (final r in treeRuns)
      if (r.status == StepStatus.done && _treeToDate(r) != null && File(_treeToDate(r)!).existsSync()) r,
  ];

  String? _treeToDate(TreeRun r) => r.engine == 'MrBayes' ? r.outputs['consensus'] : mlTreeOf(r);

  /// Tips of the trees that can be dated (for the calibration pickers).
  List<String> get datingTips => matrix?.taxa.toList() ?? const [];

  /// [cal] dates the root of the trees: one of its tips is an outgroup
  /// and the other is not (the trees are rooted on the outgroup).
  bool isRootCalibration(Calibration cal) {
    final og = concat.outgroups.toSet();
    return og.isNotEmpty && cal.tips.any(og.contains) && cal.tips.any((t) => !og.contains(t));
  }

  void setCalibrations(List<Calibration> list) {
    calibrations
      ..clear()
      ..addAll(list);
    if (_watchUnsaved) _scheduleUnsavedCheck();
    _notify();
  }

  /// Dates the tree of [source] with MCMCtree ([mcmctree]) or r8s ([r8s]),
  /// with the [calibrations]. The tree is rooted on the outgroup (kept: the
  /// dating needs the root).
  Future<void> runDating({required TreeRun source, McmctreeOptions? mcmctree, R8sOptions? r8s}) {
    if (!_namesOk('Molecular dating')) return Future.value();
    final program = mcmctree != null ? 'MCMCtree' : 'r8s';
    final modal = TaskModal(ModalKind.dating, '$program · ${source.engine} ${ProjectController._runTime(source)}');
    if (mcmctree != null) {
      if (mcmctree.approximate) modal.items['BASEML'] = ModalItem();
      modal.items['MCMCtree'] = ModalItem();
    } else {
      if (r8s!.method == R8sMethod.pl && r8s.crossValidate) modal.items['r8s CV'] = ModalItem();
      modal.items['r8s'] = ModalItem();
    }
    return _task(modal: modal, 'Molecular dating ($program)', (cancel) async {
      final stamp = DateTime.now().toIso8601String().replaceAll(RegExp(r'[:.]'), '-').substring(0, 19);
      final d = DatingRun(program: program, source: source, directory: dir(p.join('08_dating', '${program.toLowerCase()}_$stamp')))
        ..mcmctree = mcmctree
        ..r8s = r8s
        ..calibrations.addAll(calibrations.where((c) => c.valid));
      datingRuns.insert(0, d);
      _notify();
      try {
        if (mcmctree != null) {
          await _mcmctreeRun(d, mcmctree, cancel);
        } else {
          await _r8sRun(d, r8s!, cancel);
        }
      } catch (e) {
        d
          ..status = StepStatus.error
          ..error ??= ProjectController._errorText(e);
        _notify();
        rethrow;
      }
      final root = d.rootAge;
      modal.say(UiText('datingDone', '$program: root ${root == null ? '?' : fmtAge(root)} Ma', [program, root == null ? '?' : fmtAge(root)]));
      _notify();
    });
  }

  /// The rooted binary tree of [source] and its alignment.
  Future<(TreeNode, List<(String, String)>)> _datingInput(TreeRun source) async {
    final file = _treeToDate(source);
    if (file == null || matrixFiles['fasta'] == null) throw StateError('Infer a tree first.');
    final tree = datingTree(parseNewick(await File(file).readAsString()), outgroup: concat.outgroups);
    final aln = [for (final r in parseFasta(await File(matrixFiles['fasta']!).readAsString())) (r.header.split(RegExp(r'\s')).first, r.sequence)];
    final tips = {for (final t in tree.tips) t.name};
    return (
      tree,
      [
        for (final a in aln)
          if (tips.contains(a.$1)) a,
      ],
    );
  }

  Future<void> _mcmctreeRun(DatingRun d, McmctreeOptions o, CancelToken cancel) async {
    final mcmctree = await _require(ExternalTool.mcmctree);
    if (matrix!.isProtein || matrix!.isMixed) throw StateError('MCMCtree is run here on nucleotide matrices only.');
    final (tree, aln) = await _datingInput(d.source);
    final rootAge = rootAgeGuess(tree, d.calibrations, o.rootMaxAge);
    if (rootAge == null) throw StateError('Give at least one calibration or a maximum age for the root.');
    final rate = o.rateMean ?? meanRootToTip(tree) / (rootAge / o.timeUnit);
    d.rateMean = rate;
    await File(p.join(d.directory, 'alignment.phy')).writeAsString(mcmctreePhylip(aln));
    try {
      await File(p.join(d.directory, 'tree.tre')).writeAsString(mcmctreeTree(tree, d.calibrations, unit: o.timeUnit, rootMaxAge: o.rootMaxAge));
    } on ArgumentError catch (e) {
      throw StateError('${e.message}');
    }
    void mlog(String m) {
      log(m, source: 'MCMCtree');
      d.addTail(m);
    }

    // BASEML is called by MCMCtree by name: it must be found next to it.
    final env = <String, String>{};
    if (o.approximate) {
      final baseml = await _require(ExternalTool.baseml);
      env['PATH'] = [p.dirname(baseml.executable), d.directory, Platform.environment['PATH'] ?? ''].join(Platform.isWindows ? ';' : ':');
      final step1 = p.join(d.directory, 'hessian');
      Directory(step1).createSync(recursive: true);
      for (final f in ['alignment.phy', 'tree.tre']) {
        File(p.join(d.directory, f)).copySync(p.join(step1, f));
      }
      if (baseml.runtime == ToolRuntime.native) File(baseml.executable).copySync(p.join(step1, p.basename(baseml.executable)));
      await File(p.join(step1, 'mcmctree.ctl')).writeAsString(mcmctreeCtl(o: o, usedata: 3, rateMean: rate));
      _item('BASEML', state: ItemState.running, progress: 0.2, note: 'gradient + Hessian');
      final r1 = await runTool(mcmctree, ['mcmctree.ctl'], workingDirectory: step1, cancel: cancel, environment: env, onLog: mlog);
      final bv = File(p.join(step1, 'out.BV'));
      if (!r1.ok || !bv.existsSync() || bv.lengthSync() == 0) {
        throw StateError(r1.cancelled ? 'cancelled' : 'BASEML wrote no out.BV (${r1.describe}).');
      }
      bv.copySync(p.join(d.directory, 'in.BV'));
      _item('BASEML', state: ItemState.done, progress: 1);
    }
    final ctl = mcmctreeCtl(o: o, usedata: o.usedata, rateMean: rate);
    await File(p.join(d.directory, 'mcmctree.ctl')).writeAsString(ctl);
    d.command = '${mcmctree.description} mcmctree.ctl';
    _item('MCMCtree', state: ItemState.running, progress: 0.01, note: 'MCMC');
    final logFile = File(p.join(d.directory, 'mcmctree.log')).openWrite();
    final r2 = await runTool(
      mcmctree,
      ['mcmctree.ctl'],
      workingDirectory: d.directory,
      cancel: cancel,
      environment: env,
      onLog: (m) {
        logFile.writeln(m);
        final f = mcmctreeProgress(m);
        if (f != null) {
          _item('MCMCtree', progress: f.clamp(0.01, 0.99), note: '${(f * 100).round()}%');
          _notifySoon();
        } else {
          d.addTail(m);
        }
      },
    );
    await logFile.close();
    final outTxt = File(p.join(d.directory, 'out.txt'));
    final fig = File(p.join(d.directory, 'FigTree.tre'));
    if (!r2.ok || !outTxt.existsSync() || !fig.existsSync()) {
      throw StateError(r2.cancelled ? 'cancelled' : 'MCMCtree ${r2.ok ? 'wrote no FigTree.tre' : r2.describe}');
    }
    final summary = parseMcmctree(await outTxt.readAsString(), unit: o.timeUnit);
    final dated = mcmctreeDatedNewick(await fig.readAsString(), unit: o.timeUnit);
    if (dated == null) throw StateError('MCMCtree: the dated tree could not be read.');
    final nwk = p.join(d.directory, 'dated_tree.nwk');
    await File(nwk).writeAsString('$dated\n');
    final tsv = p.join(d.directory, 'node_ages.tsv');
    await File(tsv).writeAsString(
      '${['node\tmean_Ma\thpd95_low_Ma\thpd95_high_Ma', for (final a in summary.ages) '${a.node}\t${a.mean.toStringAsFixed(3)}\t${a.low.toStringAsFixed(3)}\t${a.high.toStringAsFixed(3)}'].join('\n')}\n',
    );
    d
      ..chronogram = nwk
      ..outputs.addAll({
        'out': outTxt.path,
        'figtree': fig.path,
        'tsv': tsv,
        'mcmc': p.join(d.directory, 'mcmc.txt'),
        'log': p.join(d.directory, 'mcmctree.log'),
      })
      ..rootAge = summary.root?.mean
      ..rootLow = summary.root?.low
      ..rootHigh = summary.root?.high
      ..minEff = summary.minEff
      ..status = StepStatus.done;
    d.source.outputs['datedMCMCtree'] = nwk;
    if ((summary.minEff ?? 1) < 0.1) {
      d.notes.add('Low efficiency of some parameters (Eff ${_g(summary.minEff!)}): run a longer chain');
    }
    _item('MCMCtree', state: ItemState.done, progress: 1, note: summary.root == null ? null : '${fmtAge(summary.root!.mean)} Ma');
    log(
      'MCMCtree: root ${summary.root == null ? '?' : '${summary.root!.mean.toStringAsFixed(2)} Ma (95% HPD ${summary.root!.low.toStringAsFixed(2)}–${summary.root!.high.toStringAsFixed(2)})'}',
      level: LogLevel.success,
      source: 'MCMCtree',
    );
    _notify();
  }

  Future<void> _r8sRun(DatingRun d, R8sOptions o, CancelToken cancel) async {
    final r8s = await _require(ExternalTool.r8s);
    final (tree, aln) = await _datingInput(d.source);
    final nsites = aln.isEmpty ? (matrix?.length ?? 1000) : aln.first.$2.length;
    void rlog(String m) => d.addTail(m);
    String nexus({bool cv = false, double? smoothing}) {
      try {
        return r8sNexus(rooted: tree, nsites: nsites, calibrations: d.calibrations, o: o, crossValidate: cv, smoothing: smoothing);
      } on ArgumentError catch (e) {
        throw StateError('${e.message}');
      }
    }

    var smoothing = o.smoothing;
    if (o.method == R8sMethod.pl && o.crossValidate) {
      _item('r8s CV', state: ItemState.running, progress: 0.1, note: '${o.cvSteps} smoothing values');
      await File(p.join(d.directory, 'r8s_cv.nex')).writeAsString(nexus(cv: true));
      final out = StringBuffer();
      final cv = await runTool(
        r8s,
        ['-b', '-f', 'r8s_cv.nex'],
        workingDirectory: d.directory,
        cancel: cancel,
        onLog: (m) {
          out.writeln(m);
          rlog(m);
        },
      );
      await File(p.join(d.directory, 'r8s_cv.log')).writeAsString(out.toString());
      final res = parseR8sCrossValidation(out.toString());
      if (cv.cancelled) throw StateError('cancelled');
      final allFailed = res.rows.isNotEmpty && res.rows.every((r) => !r.ok);
      if (res.optimum == null || allFailed) {
        // r8s's cross-validation prunes one tip at a time and stops on some
        // trees (identical sequences give zero-length terminal branches):
        // said, and dated with the smoothing of the form.
        final zero = out.toString().contains('ZERO-LENGTH TERMINAL BRANCHES');
        d.notes.add(
          'r8s cross-validation ${allFailed ? 'failed at every smoothing value' : 'gave no optimum'}${zero ? ' (the tree has zero-length terminal branches, e.g. identical sequences)' : ''}: '
          'the smoothing $smoothing was used',
        );
        _item('r8s CV', state: ItemState.failed, progress: 1, note: 'smoothing $smoothing');
      } else {
        smoothing = res.optimum!;
        d.cvRows
          ..clear()
          ..addAll(res.rows);
        _item('r8s CV', state: ItemState.done, progress: 1, note: 'smoothing $smoothing');
      }
    }
    d.smoothing = o.method == R8sMethod.pl ? smoothing : null;
    await File(p.join(d.directory, 'r8s.nex')).writeAsString(nexus(smoothing: smoothing));
    d.command = '${r8s.description} -b -f r8s.nex';
    _item('r8s', state: ItemState.running, progress: 0.3, note: o.method.label);
    final out = StringBuffer();
    final res = await runTool(
      r8s,
      ['-b', '-f', 'r8s.nex'],
      workingDirectory: d.directory,
      cancel: cancel,
      onLog: (m) {
        out.writeln(m);
        rlog(m);
      },
    );
    final logPath = p.join(d.directory, 'r8s.log');
    await File(logPath).writeAsString(out.toString());
    final r = parseR8s(out.toString());
    // r8s ends with exit code 1 even when it worked (main.c returns 1): its
    // output says whether it dated the tree.
    if (res.cancelled) throw StateError('cancelled');
    if (r.chronogram == null || (rootAge(r.chronogram!) ?? 0) <= 0) {
      throw StateError('r8s gave no dated tree (times unavailable; see r8s.log).');
    }
    final nwk = p.join(d.directory, 'dated_tree.nwk');
    await File(nwk).writeAsString('${r.chronogram}\n');
    d
      ..chronogram = nwk
      ..outputs.addAll({'log': logPath, 'nexus': p.join(d.directory, 'r8s.nex')})
      ..rootAge = rootAge(r.chronogram!)
      ..r8sPassed = r.passed
      ..r8sMethod = r.method
      ..rateMean = r.rateMean
      ..status = StepStatus.done;
    if (r.ratogram != null) {
      final f = p.join(d.directory, 'ratogram.nwk');
      await File(f).writeAsString('${r.ratogram}\n');
      d.outputs['ratogram'] = f;
    }
    if (o.method == R8sMethod.pl && (r.method ?? '').contains('Langley')) {
      d.notes.add(
        'Penalized likelihood did not pass the gradient check: the ages are those of the clock (Langley–Fitch) r8s uses to start; try another smoothing or the clock',
      );
    } else if (!r.passed) {
      d.notes.add('The optimisation did not pass r8s’s gradient check: read the ages with care');
    }
    for (final n in d.notes) {
      log(n, level: LogLevel.warn, source: 'r8s');
    }
    d.source.outputs['datedR8s'] = nwk;
    _item('r8s', state: ItemState.done, progress: 1, note: d.rootAge == null ? null : '${fmtAge(d.rootAge!)} Ma');
    log(
      'r8s (${o.method.label}${d.smoothing == null ? '' : ', smoothing ${d.smoothing}'}): root ${d.rootAge?.toStringAsFixed(2) ?? '?'} Ma',
      level: LogLevel.success,
      source: 'r8s',
    );
    _notify();
  }

  /// MrBayes built with MPI and the MPI launcher, bundled next to [mb]
  /// (tool/dating/build_mpi.sh): null when either is missing.
  ({String mpiexec, String mb})? _mrbayesMpi(ResolvedTool mb) {
    if (mb.runtime != ToolRuntime.native) return null;
    // The macOS build is for Apple silicon only (the CI runner).
    if (Platform.isMacOS && Abi.current() != Abi.macosArm64) return null;
    final dir = p.dirname(mb.executable);
    final exe = Platform.isWindows ? '.exe' : '';
    final launcher = p.join(dir, 'mpiexec$exe'), mbMpi = p.join(dir, 'mb_mpi$exe');
    return File(launcher).existsSync() && File(mbMpi).existsSync() ? (mpiexec: launcher, mb: mbMpi) : null;
  }
}
