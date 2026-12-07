part of 'project_controller.dart';

/// Step 4d: trimming of the alignments with trimAl or ClipKIT.
extension TrimmingSteps on ProjectController {

  /// Trims every aligned marker: trimAl for nucleotide and amino-acid
  /// alignments, ClipKIT (on the protein, then back-translated) for
  /// codon-aware ones. Unchanged markers come from the cache.
  /// Trims the aligned markers, four at a time. Unchanged ones come from
  /// the cache, unless [replace]: then every one is trimmed again.
  Future<void> trimAll({bool replace = false}) async {
    if (!_namesOk('Trimming')) return;
    final items = loci.values.where((l) => l.included && l.aligned != null).toList();
    final modal = TaskModal(ModalKind.trimming, seqMode.name)..total = items.length;
    // Who each command trims, shown in the modal.
    String command(LocusState l) => trimmedByClipkit(l)
        ? 'ClipKIT $clipkitMode${codonTrimmed(l) ? ' --codon' : ''}'
        : 'trimAl ${trimal.label}${trimmedByBacktrans(l) ? ' -backtrans' : ''}';
    final groups = <(bool, String), List<String>>{};
    for (final l in items) {
      groups.putIfAbsent((codonTrimmed(l), command(l)), () => []).add(l.name);
    }
    modal.groups = [
      for (final e in groups.entries.toList()..sort((a, b) => (a.key.$1 ? 0 : 1).compareTo(b.key.$1 ? 0 : 1)))
        (coding: e.key.$1, command: e.key.$2, names: e.value),
    ];
    for (final l in items) {
      modal.items[l.name] = ModalItem();
    }
    await _task(modal: modal, 'Trimming', (cancel) async {
      trimPrompt = false;
      trimSkipped = false;
      final trimalTool = tools[ExternalTool.trimal] ?? await locator.resolve(ExternalTool.trimal);
      var finished = 0, cached = 0;
      _progress(0, items.length);
      final todo = <LocusState>[];
      for (final l in items) {
        final key = _trimKey(l);
        final t = _trimCache[l.name];
        if (!replace && key != null && t != null && t.key == key && l.trimmed != null) {
          cached++;
          _item(l.name, progress: 1, state: ItemState.cached, note: '${t.method} · ${l.trimmed!.first.length} ${l.isProtein ? 'aa' : 'bp'}');
          _progress(++finished, items.length);
        } else {
          todo.add(l);
        }
      }
      if (replace) {
        log('Replacing the existing trimming: every marker is trimmed again');
        // The matrix was built from the old trimming.
        matrix = null;
        overview = null;
      }
      // Four at a time, so a long list does not start every trimAl at once.
      await _pool(todo, math.min(4, math.max(1, Platform.numberOfProcessors - 2)), cancel, (l) async {
        l.trimStatus = StepStatus.running;
        final clip = trimmedByClipkit(l), codon = codonTrimmed(l);
        _item(l.name,
            state: ItemState.running,
            progress: 0.05,
            note: clip ? 'ClipKIT $clipkitMode${codon ? ' --codon' : ''}' : 'trimAl ${trimal.label}${trimmedByBacktrans(l) ? ' -backtrans' : ''}');
        try {
          if (clip) {
            await _trimClipkit(l, cancel, (f, [note]) => _item(l.name, progress: f, note: note), codon: codon);
          } else if (trimmedByBacktrans(l)) {
            if (trimalTool == null) throw StateError('trimAl not found. ${ExternalTool.trimal.installHint}');
            await _trimBacktrans(trimalTool, l, cancel, (f, [note]) => _item(l.name, progress: f, note: note));
          } else {
            if (trimalTool == null) throw StateError('trimAl not found. ${ExternalTool.trimal.installHint}');
            await _trimPlain(trimalTool, l, cancel, (f, [note]) => _item(l.name, progress: f, note: note));
          }
          l
            ..stats = alignmentStats(l.trimmed!)
            ..saturation = null
            ..trimStatus = StepStatus.done;
          final key = _trimKey(l);
          if (key != null) _trimCache[l.name] = (key: key, trimmed: l.trimmed!, method: l.trimMethod, frameLost: l.trimmedFrameLost, columns: l.trimmedColumns);
          final before = l.aligned!.first.length, after = l.trimmed!.first.length;
          _item(l.name, progress: 1, state: ItemState.done, note: '$before → $after ${l.isProtein ? 'aa' : 'bp'}');
        } catch (e) {
          l
            ..trimStatus = StepStatus.error
            ..message = '$e';
          log('${l.name}: $e', source: 'trimming', error: true);
          _item(l.name, progress: 1, state: cancel.isCancelled ? ItemState.skipped : ItemState.failed, note: '$e');
        }
        _progress(++finished, items.length);
      }, label: (l) => l.name, reportProgress: false);
      final ok = items.where((l) => l.trimStatus == StepStatus.done).length;
      if (ok > 0) _trimParamsUsed = _trimParams;
      final removed = items
          .where((l) => l.trimStatus == StepStatus.done && l.trimmed != null && l.aligned != null)
          .fold<int>(0, (a, l) => a + l.aligned!.first.length - l.trimmed!.first.length);
      if (ok > 0 && removed == 0) {
        log('No column was removed: the alignments have no gappy or poorly aligned regions for this method '
            '(the kpic modes of ClipKIT also remove sites without phylogenetic information).', source: 'trimming', level: LogLevel.warn);
      }
      modal
        ..say(UiText(
          'trimmedDone',
          'Trimmed $ok of ${items.length} marker(s)${cached == 0 ? '' : ' ($cached from the cache)'}'
              '${ok > 0 && removed == 0 ? ' — no column removed (nothing to trim for this method)' : ' — $removed column(s) removed'}',
          ['$ok', '${items.length}', '$cached', '$removed'],
        ))
        ..failed = ok == 0 && items.isNotEmpty;
    });
  }

  /// Coding DNA trimmed in whole codons by ClipKIT `--codon`: the codon-aware
  /// alignments (5b), and the coding markers of a nucleotide alignment when
  /// "Keep the reading frame" is on.
  bool codonTrimmed(LocusState l) =>
      !l.isProtein && codonAwareTrimming && ((l.proteinAligned != null && l.cds.isNotEmpty) || l.coding);

  /// The marker is trimmed by ClipKIT (with `--codon` when [codonTrimmed]):
  /// codon-aware alignments, and every DNA marker when ClipKIT is the
  /// trimming tool of a nucleotide alignment ([codonAwareTrimming]).
  /// trimAl trims the others (and amino-acid alignments).
  bool trimmedByClipkit(LocusState l) => !l.isProtein && trimTool == TrimTool.clipkitCodon;

  /// Coding DNA trimmed by trimAl in whole codons (`-backtrans`).
  bool trimmedByBacktrans(LocusState l) => trimTool == TrimTool.trimalCodon && codonTrimmed(l);

  /// Programs that print no progress: the bar eases from [from] towards
  /// [to] at a pace set by the size of the alignment, until [run] ends.
  Future<T> _eased<T>(LocusState l, double from, double to, void Function(double f, [String? note]) stage, Future<T> Function() run) async {
    final cells = l.aligned!.length * (l.aligned!.firstOrNull?.length ?? 0);
    final tau = (cells / 4e5).clamp(0.4, 30.0);
    final started = DateTime.now();
    final ticker = Timer.periodic(const Duration(milliseconds: 150), (_) {
      final s = DateTime.now().difference(started).inMilliseconds / 1000;
      stage(from + (to - from) * (1 - math.exp(-s / tau)));
    });
    try {
      return await run();
    } finally {
      ticker.cancel();
    }
  }

  /// trimAl on one alignment, column by column. In a coding DNA alignment
  /// this can remove single bases of a codon, so the frame is marked lost.
  Future<void> _trimPlain(ResolvedTool tool, LocusState l, CancelToken cancel, void Function(double f, [String? note]) stage) async {
    final name = sanitizeTaxonName(l.name);
    final input = p.join(dir('02_aligned'), '${name}_aligned.fasta');
    final output = p.join(dir('03_trimmed'), '${name}_trimmed.fasta');
    // A protein alignment: stops as X for trimAl (see _trimBacktrans).
    final stops = l.isProtein ? l.aligned!.fold<int>(0, (a, r) => a + '*'.allMatches(r.sequence).length) : 0;
    await File(input).writeAsString(writeFasta(stops == 0 ? l.aligned! : [for (final r in l.aligned!) SeqRecord(r.header, r.sequence.replaceAll('*', 'X'))]));
    if (stops > 0) log('${l.name}: $stops stop(s) (*) given to trimAl as X', source: 'trimAl', level: LogLevel.warn);
    l.trimmedFrameLost = false;
    stage(0.1, 'trimAl ${trimal.label}');
    // -colnumbering: the kept columns, to map the trimmed alignment back to
    // the MAFFT one.
    final out = await _eased(
        l,
        0.1,
        0.85,
        stage,
        () => runTool(tool, [...trimal.args(input, output), '-colnumbering'],
            workingDirectory: dir('03_trimmed'), captureStdout: true, cancel: cancel, onLog: _toolLog('trimAl ${l.name}')));
    if (!out.ok) throw StateError('trimAl exit code ${out.exitCode}');
    stage(0.9, 'reading the trimmed alignment');
    final kept = parseTrimalColumnMap(out.stdout);
    l
      ..trimmed = parseFasta(await File(output).readAsString())
      ..trimmedColumns = kept != null && l.trimmed != null && kept.length == l.trimmed!.firstOrNull?.length ? kept : null
      ..trimMethod = 'trimAl ${trimal.label}';
    // trimAl removes single columns: in a coding DNA alignment this shifts
    // the reading frame, so codon positions are unknown from here.
    if (l.coding && !l.isProtein) {
      l.trimmedFrameLost = true;
      log('${l.name}: trimAl removed single columns of a protein-coding DNA alignment; the reading frame is lost '
          '(${l.trimmed!.first.length} bp${l.trimmed!.first.length % 3 == 0 ? '' : ', not a multiple of 3'}). It will be one '
          'partition without codon positions and is left out of the saturation test. Turn on "Keep the reading frame" to avoid this.',
          source: 'trimAl', level: LogLevel.warn);
    }
  }

  /// Whole-codon trimming by trimAl (`-backtrans`, Capella-Gutiérrez et al.
  /// 2009): the DNA alignment is read codon by codon from its frame and
  /// translated with the project's genetic code; trimAl trims that protein
  /// alignment with the chosen method and writes back the codons of the
  /// kept amino acids, so whole codons go or stay. Codons broken by a gap
  /// (frameshifts) go in as X / NNN (logged). trimAl checks stops with the
  /// standard code, hence `-ignorestopcodon`. The kept columns come from a
  /// second run of the same method with `-colnumbering`.
  Future<void> _trimBacktrans(ResolvedTool tool, LocusState l, CancelToken cancel, void Function(double f, [String? note]) stage) async {
    final name = sanitizeTaxonName(l.name);
    final work = dir('03_trimmed');
    final aln = l.aligned!;
    final frame = l.proteinAligned != null ? 0 : l.frame;
    final length = aln.first.length;
    final codons = (length - frame) ~/ 3;
    if (codons <= 0) throw StateError('no complete codon');
    final table = codonTable(geneticCode);
    final ids = [for (var i = 0; i < aln.length; i++) 'S${i + 1}'];
    final prot = <SeqRecord>[], cds = <SeqRecord>[];
    var masked = 0, stops = 0;
    for (final (i, r) in aln.indexed) {
      final pb = StringBuffer(), cb = StringBuffer();
      for (var k = 0; k < codons; k++) {
        final at = frame + 3 * k;
        final codon = (at + 3 <= r.sequence.length ? r.sequence.substring(at, at + 3) : '---').toUpperCase().replaceAll('U', 'T').replaceAll('.', '-');
        if (codon == '---') {
          pb.write('-');
        } else if (codon.contains('-')) {
          pb.write('X');
          cb.write('NNN');
          masked++;
        } else {
          // trimAl for Windows never ends on a '*' (it prints an error for
          // each one, forever): stops go in as X; their codon stays.
          final aa0 = table[codon] ?? 'X';
          final aa = aa0 == '*' ? 'X' : aa0;
          if (aa0 == '*') stops++;
          pb.write(aa);
          cb.write(codon);
        }
      }
      prot.add(SeqRecord(ids[i], pb.toString()));
      cds.add(SeqRecord(ids[i], cb.toString()));
    }
    final protIn = p.join(work, '${name}_backtrans_protein.fasta');
    final cdsIn = p.join(work, '${name}_backtrans_cds.fasta');
    final protOut = p.join(work, '${name}_backtrans_protein_trimmed.fasta');
    final output = p.join(work, '${name}_trimmed.fasta');
    await File(protIn).writeAsString(writeFasta(prot));
    await File(cdsIn).writeAsString(writeFasta(cds));
    if (stops > 0) log('${l.name}: $stops stop codon(s) given to trimAl as X', source: 'trimAl', level: LogLevel.warn);
    if (masked > 0 || frame > 0 || frame + 3 * codons < length) {
      log('${l.name}: ${masked > 0 ? '$masked codon(s) broken by gaps (frameshifts) given to trimAl as X/NNN' : ''}'
          '${masked > 0 && (frame > 0 || frame + 3 * codons < length) ? '; ' : ''}'
          '${frame > 0 || frame + 3 * codons < length ? '${length - 3 * codons} column(s) of incomplete codons at the ends left out' : ''}',
          source: 'trimAl', level: masked > 0 ? LogLevel.warn : LogLevel.info);
    }
    stage(0.1, 'trimAl ${trimal.label} -backtrans');
    // Kept amino-acid columns (same method, no back-translation).
    final map = await _eased(
        l,
        0.1,
        0.45,
        stage,
        () => runTool(tool, [...trimal.args(protIn, protOut), '-colnumbering'],
            workingDirectory: work, captureStdout: true, cancel: cancel, onLog: _toolLog('trimAl ${l.name}')));
    if (!map.ok) throw StateError(map.cancelled ? 'cancelled' : 'trimAl exit code ${map.exitCode}');
    final kept = parseTrimalColumnMap(map.stdout);
    // The codon alignment.
    final out = await _eased(
        l,
        0.5,
        0.88,
        stage,
        () => runTool(tool, [...trimal.args(protIn, output, backtranslateFrom: cdsIn), '-ignorestopcodon'],
            workingDirectory: work, cancel: cancel, onLog: _toolLog('trimAl ${l.name}')));
    if (!out.ok || !File(output).existsSync()) throw StateError(out.cancelled ? 'cancelled' : 'trimAl -backtrans exit code ${out.exitCode}');
    stage(0.92, 'reading the trimmed alignment');
    final byId = {for (final r in parseFasta(await File(output).readAsString())) r.header.split(RegExp(r'\s')).first: r.sequence};
    final trimmed = [for (final (i, r) in aln.indexed) SeqRecord(r.header, byId[ids[i]] ?? '')];
    if (trimmed.any((r) => r.sequence.isEmpty) || trimmed.first.length % 3 != 0) {
      throw StateError('trimAl -backtrans returned ${byId.length} of ${aln.length} sequence(s), ${trimmed.first.length} bp');
    }
    await File(output).writeAsString(writeFasta(trimmed));
    final columns = kept == null ? null : [for (final k in kept) ...[frame + 3 * k, frame + 3 * k + 1, frame + 3 * k + 2]];
    l
      ..trimmed = trimmed
      ..trimmedFrameLost = false
      ..trimmedColumns = columns != null && columns.length == trimmed.first.length ? columns : null
      ..trimMethod = 'trimAl ${trimal.label} -backtrans';
    log('${l.name}: trimAl -backtrans kept ${trimmed.first.length ~/ 3}/$codons codons', source: 'trimAl');
  }

  /// Whole-codon trimming by ClipKIT `--codon` (Steenwyk et al. 2020): when
  /// one position of a codon is to be trimmed, ClipKIT removes the whole
  /// codon. The alignment goes in from its first complete codon; the kept
  /// columns come from ClipKIT's own log (`-l`).
  Future<void> _trimClipkit(LocusState l, CancelToken cancel, void Function(double f, [String? note]) stage, {required bool codon}) async {
    final name = sanitizeTaxonName(l.name);
    final trimmedDir = dir('03_trimmed');
    final clip = tools[ExternalTool.clipkit] ?? await locator.resolve(ExternalTool.clipkit);
    if (clip == null) throw StateError('ClipKIT is not installed (step 4d: Install ClipKIT).');
    final aln = l.aligned!;
    // Without codons (non-coding markers) the whole alignment goes in.
    final frame = !codon || l.proteinAligned != null ? 0 : l.frame;
    final length = aln.first.length;
    final end = codon ? frame + 3 * ((length - frame) ~/ 3) : length;
    if (end <= frame) throw StateError('no complete codon');
    final input = p.join(trimmedDir, '${name}_codon_input.fasta');
    final output = p.join(trimmedDir, '${name}_codon_trimmed.fasta');
    await File(input).writeAsString(writeFasta([for (final r in aln) SeqRecord(r.header, r.sequence.substring(frame, end))]));
    if (codon && (frame > 0 || end < length)) {
      log('${l.name}: ${frame + length - end} column(s) of incomplete codons at the ends left out before ClipKIT --codon', source: 'ClipKIT');
    }
    stage(0.1, 'ClipKIT $clipkitMode${codon ? ' --codon' : ''}');
    final out = await _eased(
        l,
        0.1,
        0.85,
        stage,
        () => runTool(clip, [input, '-o', output, '-m', clipkitMode, if (codon) '--codon', '-l'],
            workingDirectory: trimmedDir, cancel: cancel, onLog: _toolLog('ClipKIT ${l.name}')));
    if (!out.ok || !File(output).existsSync()) throw StateError(out.cancelled ? 'cancelled' : 'ClipKIT exit code ${out.exitCode}');
    stage(0.9, 'reading the trimmed alignment');
    final trimmed = parseFasta(await File(output).readAsString());
    final logFile = File('$output.log');
    final kept = logFile.existsSync() ? parseClipkitLog(await logFile.readAsString()) : null;
    final columns = kept == null ? null : [for (final c in kept) c + frame];
    if (trimmed.isEmpty || trimmed.length != aln.length || (codon && trimmed.first.length % 3 != 0)) {
      throw StateError('ClipKIT returned ${trimmed.length} sequence(s) of ${trimmed.firstOrNull?.length ?? 0} bp');
    }
    l
      ..trimmed = trimmed
      ..trimmedFrameLost = false
      ..trimmedColumns = columns != null && columns.length == trimmed.first.length ? columns : null
      ..trimMethod = 'ClipKIT $clipkitMode${codon ? ' --codon' : ''}';
    log(codon
        ? '${l.name}: ClipKIT --codon kept ${trimmed.first.length ~/ 3}/${(end - frame) ~/ 3} codons'
        : '${l.name}: ClipKIT kept ${trimmed.first.length}/$length columns', source: 'ClipKIT');
  }

  /// The lines of a tool for the log, at most 40 per run: a tool that
  /// repeats an error thousands of times must not flood the log (each line
  /// redraws it). Later lines are counted, and the count logged every
  /// 5000 (and when the run ends with the next line it prints).
  void Function(String) _toolLog(String source) {
    var n = 0;
    return (m) {
      n++;
      if (n <= 40) {
        log(m, source: source);
      } else if (n == 41 || n % 5000 == 0) {
        log('… ${n - 40} more line(s) from this run not shown', source: source, level: LogLevel.warn);
      }
    };
  }
}
