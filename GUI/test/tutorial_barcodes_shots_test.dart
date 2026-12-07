@Tags(['screenshots', 'network'])
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:splace/src/app.dart';
import 'package:splace/src/core/delimitation.dart';
import 'package:splace/src/core/tool_commands.dart';
import 'package:splace/src/state/project_controller.dart';
import 'package:splace/src/ui/common.dart' show appVersion;

import 'tutorial/recorder.dart';

/// Tutorial 3 of docs/tutorial.html: 46 unidentified COI barcodes of
/// Carangidae from Mozambique (Muhala et al. 2024, PLOS ONE 19: e0293345),
/// identified with GenBank BLAST and the BOLD ID engine, aligned by codons,
/// one tree and five delimitations. Real network and bundled tools; opt-in:
///
///   SPLACE_SCREENSHOTS=out_dir flutter test test/tutorial_barcodes_shots_test.dart
///
/// Each frame records where the user clicks next (tutorial/recorder.dart).
void main() {
  final out = Platform.environment['SPLACE_SCREENSHOTS'];
  final fasta = p.join('..', 'docs', 'data', 'carangidae_coi_unidentified.fasta');

  testWidgets('tutorial: Mozambique barcodes', (tester) async {
    if (out == null) return;
    HttpOverrides.global = null;
    await loadAppFonts();
    tester.view.physicalSize = const Size(2880, 1800);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);

    final key = GlobalKey();
    final work = p.join(Directory.current.path, 'build', 'tutorial', 'barcodes_project');
    if (Directory(work).existsSync()) Directory(work).deleteSync(recursive: true);
    final c = ProjectController(autoDetectTools: false)
      ..splashVisible = false
      ..tutorialAtStart = false
      ..workDir = work;
    addTearDown(c.dispose);
    await tester.pumpWidget(RepaintBoundary(key: key, child: SplaceApp(controller: c)));
    await tester.runAsync(() async {
      for (final a in ['assets/images/splace_logo.png', 'assets/images/splace_logo_card.png']) {
        await precacheImage(AssetImage(a), tester.element(find.byType(Scaffold)));
      }
      await c.detectTools();
    });
    final r = Recorder(tester, key, out, 'barcodes');
    await r.settle();

    // 1. The FASTA file, dropped on option 1d.
    r.step = 'load';
    final drop = label('Drag and drop FASTA files or folders here');
    await r.reveal(drop, alignment: 0.45);
    await r.frame('drop', click: drop);
    await tester.runAsync(() async {
      await c.addFiles([File(fasta).absolute.path]);
    });
    await r.settle();
    final create = labelStarting('Create ');
    if (create.evaluate().isNotEmpty) {
      await r.frame('organizer', click: create, last: true);
      await r.tap(create, last: true);
    }
    if (c.organized == null) {
      await tester.runAsync(() => c.applyOrganizer(c.organizer));
      await r.settle();
    }
    say('organized: ${c.organized?.samples.length} samples × ${c.organized?.loci.join(', ')}');

    // 2. Barcodes: identification by GenBank BLAST and BOLD.
    r.step = 'identify';
    final barcodes = label('These sequences are DNA barcodes');
    await r.reveal(barcodes, alignment: 0.35);
    await r.frame('switch', click: barcodes);
    c.setBarcodingMode(true);
    await r.settle();
    final identify = label('Identify specimens');
    await r.reveal(identify, alignment: 0.5);
    await r.frame('identify', click: identify);
    final ok = await tester.runAsync(() => c.identifyBarcodes());
    say('identification: $ok; ${c.modal?.result}');
    c.closeModal();
    await r.settle();
    File(p.join(out, 'barcodes_names.tsv')).writeAsStringSync([
      for (final e in c.barcodeIds.entries)
        [
          e.key,
          c.barcodeNames[e.key] ?? '',
          e.value.candidates.firstOrNull?.species ?? '',
          (e.value.candidates.firstOrNull?.bestIdentity ?? 0).toStringAsFixed(2),
        ].join('\t'),
    ].join('\n'));
    say('named: ${c.barcodeNames.values.where((n) => n.trim().isNotEmpty).length} of ${c.barcodeSequences.length}');
    final export = label('Export BOLD spreadsheet (.xlsx)');
    await r.reveal(export, alignment: 0.6);
    await r.frame('identified', click: export);

    // 3. Nucleotide alignment with the vertebrate mitochondrial code (with
    // the standard code TGA is a stop): SPLACE finds the reading frame of
    // the aligned columns, and the trimming keeps whole codons.
    r.step = 'align';
    final code = find.byType(DropdownButtonFormField<int>);
    await r.reveal(code, alignment: 0.45);
    await r.frame('code', click: code, type: '2 · Vertebrate mitochondrial');
    c.setGeneticCode(2);
    await r.settle();
    final alignBtn = labelStarting('Run MAFFT Alignment');
    await r.reveal(alignBtn, alignment: 0.55);
    await r.frame('align', click: alignBtn);
    await tester.runAsync(() => c.alignAll());
    c.closeModal();
    await r.settle();
    await r.reveal(label('Yes, set up trimming'), alignment: 0.5);
    await r.dismiss('Yes, set up trimming', frameName: 'trim_prompt');
    // A project made of FASTA files trims column by column unless asked to
    // keep the reading frame.
    final keep = labelStarting('Keep the reading frame');
    if (await r.reveal(keep, alignment: 0.4)) {
      await r.frame('reading_frame', click: keep);
      await r.tap(keep);
    }
    c.setCodonAwareTrimming(true);
    await r.settle();
    final trimBtn = labelStarting('Trim with');
    await r.reveal(trimBtn, alignment: 0.55);
    await r.frame('trim', click: trimBtn);
    await tester.runAsync(() => c.trimAll());
    c.closeModal();
    await r.settle();
    say('aligned: ${[for (final l in c.loci.values) '${l.name} ${l.aligned?.length} seqs ${l.aligned?.firstOrNull?.length} → ${l.trimmed?.firstOrNull?.length} bp frame ${l.frame}'].join('; ')}');
    await r.reveal(label('Alignment Results'), alignment: 0.05, last: true);
    await r.frame('aligned');

    // 4. Saturation by codon position.
    r.step = 'saturation';
    final satBtn = label('Run saturation test');
    await r.reveal(satBtn, alignment: 0.5);
    await r.frame('run', click: satBtn);
    await tester.runAsync(() => c.runSaturation());
    c.closeModal();
    await r.settle();
    for (final l in c.loci.values) {
      final s = l.saturation;
      say('saturation ${l.name}: ${s == null ? '-' : [for (final e in s.subsets.entries) '${e.key.name} ${e.value.slope?.toStringAsFixed(3)} ${e.value.verdict.name}'].join('; ')}');
    }
    await r.reveal(label('Saturation by locus and codon position'), alignment: 0.05, last: true);
    await r.frame('result');

    // 5. Matrix and tree.
    r.step = 'tree';
    await tester.runAsync(() => c.suggestOutgroups());
    final s = c.outgroupSuggestion;
    say('outgroup suggestion: ${s?.taxa} (confident ${s?.confident})');
    final useOut = label('Use as outgroup');
    await r.reveal(useOut, alignment: 0.45);
    await r.frame('outgroup', click: useOut);
    if (s != null) c.setConcat(c.concat.copyWith(outgroups: s.taxa));
    await r.settle();
    final build = label('Build supermatrix');
    await r.reveal(build, alignment: 0.55);
    await r.frame('build', click: build);
    await tester.runAsync(() => c.buildMatrix());
    c.closeModal();
    await r.settle();
    final iq = label('Run IQ-TREE3');
    await r.reveal(iq, alignment: 0.55);
    await r.frame('run', click: iq);
    await tester.runAsync(() => c.runIqtree(const IqtreeOptions(ufboot: 1000, alrt: 1000, threads: '1')));
    say('tree: ${c.modal?.result}');
    c.closeModal();
    await r.settle();

    // 6. Five delimitations: PTP, mPTP and GMYC on the tree; ASAP and ABGD
    // on the alignment, with ABGD's X lowered to 1.0.
    r.step = 'delimit';
    final slope = label('ABGD gap width (X)');
    if (await r.reveal(slope, alignment: 0.45)) await r.frame('slope', click: slope, type: '1.0');
    final delim = label('Delimit species');
    await r.reveal(delim, alignment: 0.6, last: true);
    await r.frame('run', click: delim, last: true);
    await tester.runAsync(() async {
      await c.runDelimitation(
        runs: List.of(c.treeRuns),
        models: {PtpModel.single, PtpModel.multi},
        gmyc: true,
        alignments: [for (final l in c.loci.values) l.name],
        distanceMethods: {DelimMethod.asap, DelimMethod.abgd},
        distance: DelimDistance.k2p,
        abgdSlope: 1.0,
      );
    });
    c.closeModal();
    await r.settle();
    for (final e in c.logs.where((e) => RegExp(r'^(PTP|mPTP|GMYC|ASAP|ABGD) · .*species').hasMatch(e.message))) {
      say('delimitation ${e.message}');
    }
    await r.reveal(delim, alignment: 0.1, last: true);
    await r.frame('results');

    // 7. The tree editor with the five delimitations beside the tips, and
    // the methods text.
    r.step = 'figure';
    final open = label('Open the tree editor');
    await r.reveal(open, alignment: 0.45);
    await r.frame('open', click: open);
    await r.tap(open);
    await r.frame('labels', click: label('Labels'));
    await r.tap(label('Labels'));
    for (final name in ['PTP', 'mPTP', 'GMYC', 'ASAP', 'ABGD']) {
      final chip = find.byWidgetPredicate((w) => w is Text && (w.data ?? '').startsWith('$name · '));
      if (chip.evaluate().isEmpty) continue;
      await tester.ensureVisible(chip.last);
      await r.settle();
      if (name == 'PTP') await r.frame('columns', click: chip, last: true);
      await r.tap(chip, last: true);
    }
    final whole = label('Whole figure');
    if (whole.evaluate().isNotEmpty) await r.tap(whole);
    await r.frame('editor');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await r.settle();

    r.step = 'methods';
    await r.reveal(label('Methods text'), alignment: 0.05, last: true);
    await r.frame('methods', click: label('Copy text and references'));

    await tester.runAsync(() => c.saveProject(p.join(out, 'carangidae_barcodes.splc'), appVersion: appVersion));
    r.save();
  }, timeout: const Timeout(Duration(minutes: 90)));
}
