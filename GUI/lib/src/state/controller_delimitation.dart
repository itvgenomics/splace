part of 'project_controller.dart';

/// Species delimitation: mPTP and GMYC on trees, ASAP and ABGD on
/// alignments.
extension DelimitationSteps on ProjectController {
  /// Finished delimitations, for the buttons of the tree viewer.
  List<DelimitationRun> get delimitationsDone => [for (final d in delimitations) if (d.status == StepStatus.done && d.result != null) d];

  /// ML tree of a finished run (branch lengths in substitutions per site):
  /// IQ-TREE's `.treefile`, RAxML-NG's best tree.
  String? mlTreeOf(TreeRun r) => r.engine == 'RAxML-NG' ? (r.outputs['bestTree'] ?? r.treeFile) : (r.outputs['tree'] ?? r.treeFile);

  /// Every tip of the supermatrix is a different species (one sequence
  /// per species): PTP, mPTP and GMYC look for the change from branching
  /// between species to branching within them, so without several
  /// individuals of a species their test tends to fail.
  bool get oneSequencePerSpecies {
    final taxa = matrix?.taxa;
    if (taxa == null || taxa.length < 4) return false;
    final info = tipInfo();
    final seen = <String>{};
    for (final t in taxa) {
      final s = info[t]?.species ?? '';
      if (s.isEmpty || !seen.add(s.toLowerCase())) return false;
    }
    return true;
  }

  /// Runs whose ML tree can be delimited.
  List<TreeRun> get delimitableRuns => [
        for (final r in treeRuns)
          if (r.status == StepStatus.done && mlTreeOf(r) != null && File(mlTreeOf(r)!).existsSync()) r,
      ];

  /// DNA alignments ASAP and ABGD can read: the supermatrix and each
  /// included marker (as used downstream: trimmed or MAFFT).
  List<String> get delimitableAlignments => [
        if (matrix != null && !matrix!.isProtein && matrixFiles['fasta'] != null) ProjectController.supermatrixAlignment,
        for (final l in loci.values)
          if (l.included && !l.isProtein && _aln(l) != null && _aln(l)!.length >= 3) l.name,
      ];

  Future<List<(String, String)>> _alignmentForDelimitation(String name) async {
    if (name == ProjectController.supermatrixAlignment) {
      return [for (final r in parseFasta(await File(matrixFiles['fasta']!).readAsString())) (r.header.split(RegExp(r'\s')).first, r.sequence)];
    }
    return [for (final r in _aln(loci[name]!)!) (r.header.split(RegExp(r'\s')).first, r.sequence)];
  }

  /// Delimits species on the ML tree of each of [runs] with mPTP, with
  /// each of [models]. With [autoMinbr], the minimum branch length comes
  /// from the p-distances of the supermatrix (`--minbr_auto`); with
  /// [cropOutgroup], the outgroups root the tree and are left out.
  /// With [alignments] and [distanceMethods] (ASAP, ABGD), each alignment
  /// is also delimited from its pairwise [distance]s.
  Future<void> runDelimitation({
    List<TreeRun> runs = const [],
    Set<PtpModel> models = const {},
    bool gmyc = false,
    double gmycPvalue = gmycDefaultPvalue,
    double mptpPvalue = mptpDefaultPvalue,
    bool autoMinbr = true,
    bool cropOutgroup = true,
    List<String> alignments = const [],
    Set<DelimMethod> distanceMethods = const {},
    DelimDistance distance = DelimDistance.jc69,
    double abgdPMin = 0.001,
    double abgdPMax = 0.1,
    int abgdSteps = 10,
    double abgdSlope = 1.5,
  }) {
    if (!_namesOk('Species delimitation')) return Future.value();
    final methods = [for (final m in PtpModel.values) if (models.contains(m)) m.label, if (gmyc) 'GMYC', for (final m in distanceMethods) m.label];
    final modal = TaskModal(ModalKind.delimitation, methods.join(' + '));
    for (final r in runs) {
      for (final m in PtpModel.values.where(models.contains)) {
        modal.items['${m.label} · ${r.engine} ${ProjectController._runTime(r)}'] = ModalItem();
      }
      if (gmyc) modal.items['GMYC · ${r.engine} ${ProjectController._runTime(r)}'] = ModalItem();
    }
    for (final a in alignments) {
      for (final m in distanceMethods) {
        modal.items['${m.label} · $a'] = ModalItem();
      }
    }
    return _task(modal: modal, 'Species delimitation', (cancel) async {
      var failed = 0;
      if (runs.isNotEmpty && models.isNotEmpty) {
        final tool = await _require(ExternalTool.mptp);
        for (final r in runs) {
          if (cancel.isCancelled) break;
          try {
            await _delimitRun(tool, r, models, autoMinbr: autoMinbr, cropOutgroup: cropOutgroup, pvalue: mptpPvalue, cancel: cancel);
          } catch (e) {
            failed++;
            log('mPTP on the ${r.engine} tree failed: ${ProjectController._errorText(e)}', error: true);
          }
        }
      }
      if (runs.isNotEmpty && gmyc) {
        for (final r in runs) {
          if (cancel.isCancelled) break;
          try {
            await _gmycRun(r, gmycPvalue, cropOutgroup: cropOutgroup, cancel: cancel);
          } catch (e) {
            failed++;
            _item('GMYC · ${r.engine} ${ProjectController._runTime(r)}', state: ItemState.failed, note: ProjectController._errorText(e));
            log('GMYC on the ${r.engine} tree failed: ${ProjectController._errorText(e)}', error: true);
          }
        }
      }
      for (final a in alignments) {
        for (final m in [DelimMethod.asap, DelimMethod.abgd].where(distanceMethods.contains)) {
          if (cancel.isCancelled) break;
          try {
            await _delimitAlignment(a, m, distance, cancel,
                pMin: abgdPMin, pMax: abgdPMax, steps: abgdSteps, slope: abgdSlope);
          } catch (e) {
            failed++;
            _item('${m.label} · $a', state: ItemState.failed, note: ProjectController._errorText(e));
            log('${m.label} on $a failed: ${ProjectController._errorText(e)}', error: true);
          }
        }
      }
      final done = delimitations.where((d) => d.status == StepStatus.done).length;
      modal.say(UiText('delimDone', '$done delimitation(s)${failed > 0 ? ' · $failed failed' : ''}', ['$done', '$failed']));
      _notify();
    });
  }

  Future<void> _delimitRun(ResolvedTool tool, TreeRun r, Set<PtpModel> models,
      {required bool autoMinbr, required bool cropOutgroup, required double pvalue, required CancelToken cancel}) async {
    final out = p.join(r.directory, 'delimitation');
    Directory(out).createSync(recursive: true);
    final tree = parseNewick(await File(mlTreeOf(r)!).readAsString());
    final tips = {for (final t in tree.tips) t.name};
    final input = p.join(out, 'ml_tree_for_mptp.nwk');
    await File(input).writeAsString('${mptpNewick(tree)}\n');
    final outgroup = [for (final o in concat.outgroups) if (tips.contains(o)) o];
    // Cropping needs tips left on both sides.
    final crop = cropOutgroup && outgroup.isNotEmpty && outgroup.length < tips.length - 2;
    void mlog(String m) => log(m, source: 'mPTP');

    // Minimum branch length from the p-distances of the supermatrix.
    double? minbr;
    String? minbrCommand;
    final fasta = matrixFiles['fasta'];
    if (autoMinbr && fasta != null && File(fasta).existsSync() && !(matrix?.isProtein ?? false)) {
      final prefix = p.join(out, 'minbr');
      final args = mptpMinbrArgs(tree: input, fasta: fasta, prefix: prefix, outgroup: outgroup);
      minbrCommand = '${tool.description} ${args.join(' ')}';
      final res = await runTool(tool, args, workingDirectory: out, cancel: cancel, onLog: mlog);
      final file = File('$prefix.txt');
      if (res.ok && file.existsSync()) minbr = parseMinbr(await file.readAsString());
      if (minbr == null) log('mPTP could not detect the minimum branch length; its default (0.0001) is used', level: LogLevel.warn, source: 'mPTP');
    }

    for (final model in PtpModel.values.where(models.contains)) {
      if (cancel.isCancelled) return;
      final method = DelimMethod.ofModel(model);
      final item = '${model.label} · ${r.engine} ${ProjectController._runTime(r)}';
      _item(item, state: ItemState.running, progress: 0.2);
      delimitations.removeWhere((d) => identical(d.run, r) && d.method == method);
      final d = DelimitationRun(method: method, source: r.engine, run: r, tree: input, directory: out)
        ..minbrAuto = minbr
        ..minbrCommand = minbrCommand
        ..outgroup = outgroup
        ..cropped = crop;
      delimitations.insert(0, d);
      _notify();
      final prefix = p.join(out, model == PtpModel.single ? 'ptp' : 'mptp');
      final args = mptpArgs(tree: input, prefix: prefix, model: model, outgroup: outgroup, cropOutgroup: crop, minbr: minbr, pvalue: pvalue);
      d.command = '${tool.description} ${args.join(' ')}';
      final res = await runTool(tool, args, workingDirectory: out, cancel: cancel, onLog: mlog);
      final txt = File('$prefix.txt');
      if (!res.ok || !txt.existsSync()) {
        d
          ..status = StepStatus.error
          ..error = res.cancelled ? 'cancelled' : 'mPTP ${res.describe}';
        _item(item, state: res.cancelled ? ItemState.skipped : ItemState.failed, note: d.error);
        _notify();
        continue;
      }
      final result = parseMptp(await txt.readAsString(), model, alpha: pvalue)..minbr = minbr;
      final tsv = '$prefix.species.tsv';
      await File(tsv).writeAsString('${delimitationTsv(result)}\n');
      d
        ..result = result
        ..status = StepStatus.done
        ..outputs['txt'] = txt.path
        ..outputs['tsv'] = tsv;
      if (File('$prefix.svg').existsSync()) d.outputs['svg'] = '$prefix.svg';
      _item(item, state: ItemState.done, progress: 1, text: UiText('speciesN', '${result.species.length} species', ['${result.species.length}']));
      log('${d.label}: ${result.species.length} species (${result.singletons} with one tip)'
          '${result.lrtPassed == false ? ' — LRT failed, the null model (one species) is preferred' : ''}', level: LogLevel.success, source: 'mPTP');
      _notify();
    }
  }

  /// GMYC on the ML tree of [r]: LSD2 dates the tree (relative dates, so it
  /// becomes ultrametric), rooted on the outgroups and without them when
  /// there are outgroups; then the pGMYC command line delimits the species.
  Future<void> _gmycRun(TreeRun r, double pvalue, {required bool cropOutgroup, required CancelToken cancel}) async {
    final lsd2 = await _require(ExternalTool.lsd2);
    final gmyc = await _require(ExternalTool.gmyc);
    final item = 'GMYC · ${r.engine} ${ProjectController._runTime(r)}';
    _item(item, state: ItemState.running, progress: 0.1);
    final out = p.join(r.directory, 'delimitation', 'gmyc');
    Directory(out).createSync(recursive: true);
    final tree = parseNewick(await File(mlTreeOf(r)!).readAsString());
    final tips = {for (final t in tree.tips) t.name};
    final input = p.join(out, 'ml_tree.nwk');
    await File(input).writeAsString('${mptpNewick(tree)}\n');
    final outgroup = [for (final o in concat.outgroups) if (tips.contains(o)) o];
    final useOutgroup = cropOutgroup && outgroup.isNotEmpty && outgroup.length < tips.length - 2;
    String? ogFile;
    if (useOutgroup) {
      ogFile = p.join(out, 'outgroup.txt');
      await File(ogFile).writeAsString(lsd2OutgroupFile(outgroup));
    }
    delimitations.removeWhere((d) => identical(d.run, r) && d.method == DelimMethod.gmyc);
    final d = DelimitationRun(method: DelimMethod.gmyc, source: r.engine, run: r, tree: input, directory: out)
      ..outgroup = outgroup
      ..cropped = useOutgroup;
    delimitations.insert(0, d);
    _notify();
    void fail(String why) {
      d
        ..status = StepStatus.error
        ..error = why;
      _item(item, state: cancel.isCancelled ? ItemState.skipped : ItemState.failed, note: why);
      _notify();
    }

    // 1. LSD2: ultrametric tree with relative dates.
    final prefix = p.join(out, 'lsd2');
    final lsdArgs = lsd2Args(tree: input, prefix: prefix, seqLength: matrix?.length ?? 1000, outgroupFile: ogFile);
    d.minbrCommand = '${lsd2.description} ${lsdArgs.join(' ')}';
    final lsdRes = await runTool(lsd2, lsdArgs, workingDirectory: out, cancel: cancel, onLog: (m) => log(m, source: 'LSD2'));
    final nexus = File('$prefix.date.nexus');
    final um = nexus.existsSync() ? ultrametricFromNexus(await nexus.readAsString()) : null;
    if (!lsdRes.ok || um == null) return fail(lsdRes.cancelled ? 'cancelled' : 'LSD2 ${lsdRes.ok ? 'wrote no dated tree' : lsdRes.describe}');
    final umFile = p.join(out, 'ultrametric_tree.nwk');
    await File(umFile).writeAsString('$um\n');
    d.outputs['ultrametric'] = umFile;
    _item(item, progress: 0.4);

    // 2. GMYC (single threshold).
    final json = p.join(out, 'gmyc.json');
    final args = gmycArgs(tree: umFile, out: json, pvalue: pvalue);
    d.command = '${gmyc.description} ${args.join(' ')}';
    final res = await runTool(gmyc, args, workingDirectory: out, cancel: cancel, captureStdout: true, onLog: (m) => log(m, source: 'GMYC'));
    if (!res.ok || !File(json).existsSync()) return fail(res.cancelled ? 'cancelled' : 'GMYC ${res.describe}');
    final result = parseGmyc(await File(json).readAsString(), alpha: pvalue);
    final tsv = p.join(out, 'gmyc.species.tsv');
    await File(tsv).writeAsString('${delimitationTsv(result)}\n');
    d
      ..result = result
      ..status = StepStatus.done
      ..outputs['json'] = json
      ..outputs['tsv'] = tsv;
    _item(item, state: ItemState.done, progress: 1, text: UiText('speciesN', '${result.species.length} species', ['${result.species.length}']));
    log('${d.label}: ${result.species.length} species${result.lrtPassed == false ? ' — LRT failed, one species preferred' : ''}', level: LogLevel.success, source: 'GMYC');
    _notify();
  }

  /// ASAP or ABGD on one alignment: the sequences are written with short
  /// ids, the program runs in its own folder of `07_delimitation`, and its
  /// SPART partitions are read back with the sample names.
  Future<void> _delimitAlignment(String name, DelimMethod method, DelimDistance distance, CancelToken cancel,
      {required double pMin, required double pMax, required int steps, required double slope}) async {
    final tool = await _require(method == DelimMethod.asap ? ExternalTool.asap : ExternalTool.abgd);
    final item = '${method.label} · $name';
    _item(item, state: ItemState.running, progress: 0.2);
    final stamp = DateTime.now().toIso8601String().replaceAll(RegExp(r'[:.]'), '-').substring(0, 19);
    final out = dir(p.join('07_delimitation', '${method.name}_${sanitizeTaxonName(name)}_$stamp'));
    final (fasta, names) = delimitationFasta(await _alignmentForDelimitation(name));
    await File(p.join(out, 'input.fasta')).writeAsString(fasta);
    await File(p.join(out, 'input_names.tsv')).writeAsString('${['id\tname', for (final e in names.entries) '${e.key}\t${e.value}'].join('\n')}\n');
    final abgdDistance = distance.abgd ? distance : DelimDistance.jc69;
    final args = method == DelimMethod.asap
        ? asapArgs(fasta: 'input.fasta', outDir: 'asap', distance: distance)
        : abgdArgs(fasta: 'input.fasta', outDir: 'abgd', distance: abgdDistance, pMin: pMin, pMax: pMax, steps: steps, slope: slope);
    delimitations.removeWhere((d) => d.run == null && d.method == method && d.source == name);
    final d = DelimitationRun(method: method, source: name, directory: out)
      ..distance = method == DelimMethod.abgd ? abgdDistance : distance
      ..command = '${tool.description} ${args.join(' ')}';
    delimitations.insert(0, d);
    _notify();
    final output = StringBuffer();
    final res = await runTool(tool, args, workingDirectory: out, cancel: cancel, onLog: (m) {
      output.writeln(m);
      log(m, source: method.label);
    });
    final sub = Directory(p.join(out, method == DelimMethod.asap ? 'asap' : 'abgd'));
    final sparts = sub.existsSync()
        ? (sub.listSync().whereType<File>().where((f) => f.path.endsWith('.spart')).toList()..sort((a, b) => a.path.compareTo(b.path)))
        : <File>[];
    if (res.cancelled) {
      d
        ..status = StepStatus.error
        ..error = 'cancelled';
      _item(item, state: ItemState.skipped);
      _notify();
      return;
    }
    if (method == DelimMethod.asap) {
      if (sparts.isNotEmpty) {
        d.partitions.addAll(parseSpart(await sparts.first.readAsString(), names));
        d.outputs['spart'] = sparts.first.path;
      }
    } else {
      final priors = abgdPriors(pMin, pMax, steps);
      // ABGD writes "<name>.spart" (initial partitions) and
      // "<name>.rec.spart" (recursive partitions).
      for (final f in sparts) {
        final recursive = f.path.endsWith('.rec.spart');
        final parts = parseSpart(await f.readAsString(), names);
        for (final (i, sp) in parts.indexed) {
          d.partitions.add(sp);
          d.partitionNotes.add('${recursive ? 'rec' : 'init'}|${i < priors.length ? priors[i] : ''}');
        }
        d.outputs[recursive ? 'spartRec' : 'spart'] = f.path;
      }
      // Only one group at every prior: ABGD writes no SPART. Said in the log
      // with ABGD's own advice, so one "species" is not taken as a result.
      if (d.partitions.isEmpty && res.ok && output.toString().contains('Only one partition')) {
        d.partitions.add(Spartition('one group', [names.values.toList()]));
        d.partitionNotes.add('init|');
        log('ABGD found a single group in $name at every prior with the relative gap width X = $slope; ABGD advises a '
            'lower X (for example 1.0) when a barcode gap is expected.', source: 'ABGD', level: LogLevel.warn);
      }
      // Shown first: the initial partition at the prior nearest 0.01.
      var best = 0;
      var gap = double.infinity;
      for (final (i, n) in d.partitionNotes.indexed) {
        final parts = n.split('|');
        final prior = double.tryParse(parts.last);
        if (parts.first != 'init' || prior == null) continue;
        final g = (math.log(prior) - math.log(0.01)).abs();
        if (g < gap) {
          gap = g;
          best = i;
        }
      }
      d.chosen = best;
    }
    if (!res.ok || d.partitions.isEmpty) {
      d
        ..status = StepStatus.error
        ..error = res.ok ? '${method.label} wrote no partition' : '${method.label} ${res.describe}';
      _item(item, state: ItemState.failed, note: d.error);
      _notify();
      return;
    }
    _applyPartition(d);
    d.status = StepStatus.done;
    _item(item, state: ItemState.done, progress: 1, note: '${d.result!.species.length} species');
    log('${d.label}: ${d.partitions.length} partition(s); shown: ${d.result!.species.length} species', level: LogLevel.success, source: method.label);
    _notify();
  }

  void _applyPartition(DelimitationRun d) {
    final sp = d.partitions[d.chosen.clamp(0, d.partitions.length - 1)];
    d.result = Delimitation(species: sp.species);
    final tsv = p.join(d.directory, '${d.method.name}.species.tsv');
    File(tsv).writeAsStringSync('${delimitationTsv(d.result!)}\n');
    d.outputs['tsv'] = tsv;
  }

  /// Shows partition [index] of an ASAP or ABGD run (on the tree, in the
  /// methods text and in its tip → species table).
  void choosePartition(DelimitationRun d, int index) {
    if (index < 0 || index >= d.partitions.length) return;
    d.chosen = index;
    _applyPartition(d);
    _notify();
  }
}
