@Tags(['screenshots', 'network'])
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:splace/src/app.dart';
import 'package:splace/src/core/fasta.dart';
import 'package:splace/src/core/tool_commands.dart';
import 'package:splace/src/services/ncbi.dart';
import 'package:splace/src/ui/widgets/accession_field.dart';
import 'package:splace/src/state/project_controller.dart';
import 'package:splace/src/ui/chrome/genome_review_dialog.dart';
import 'package:splace/src/ui/chrome/species_id_dialogs.dart';
import 'package:splace/src/ui/common.dart' show appVersion;

import 'tutorial/recorder.dart';

/// Added by accession: T. mookalee and the outgroups of Balcázar et al.
const outgroupAccessions = ['PX528615.1', 'NC_057648.1', 'NC_082556.1', 'NC_023954.1'];

/// Tutorial 1 of docs/tutorial.html: the complete mitogenomes of
/// Trachinotus (Carangidae) from NCBI, the data of Balcázar et al. (2026,
/// Diversity 18: 88), from the search to the tree. Real network and bundled
/// tools; opt-in:
///
///   SPLACE_SCREENSHOTS=out_dir flutter test test/tutorial_genomes_shots_test.dart
///
/// Each frame records where the user clicks next (tutorial/recorder.dart).
void main() {
  final out = Platform.environment['SPLACE_SCREENSHOTS'];

  testWidgets('tutorial: Trachinotus mitogenomes', (tester) async {
    if (out == null) return;
    HttpOverrides.global = null;
    await loadAppFonts();
    tester.view.physicalSize = const Size(2880, 1800);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);

    final key = GlobalKey();
    final work = p.join(Directory.current.path, 'build', 'tutorial', 'genomes_project');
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
    final r = Recorder(tester, key, out, 'genomes');
    await r.settle();
    BuildContext ctx() => tester.element(find.byType(Scaffold).first);

    // 1. Search NCBI: complete mitogenomes of Trachinotus.
    r.step = 'search';
    final taxon = find.byWidgetPredicate((w) => w is TextField && w.decoration?.hintText == 'Carangidae');
    await r.reveal(taxon, alignment: 0.45);
    await r.frame('taxon', click: taxon, type: 'Trachinotus');
    await tester.enterText(taxon, 'Trachinotus');
    await r.settle();
    final complete = label('Complete only');
    await r.frame('complete', click: complete);
    await r.tap(complete);
    await r.frame('search', click: label('Search'));
    const search = GenomeSearch(taxon: 'Trachinotus', organelle: Organelle.mitochondrion, completeOnly: true);
    final candidates = await tester.runAsync(() => c.searchGenomes(search));
    c.closeModal();
    await r.settle();
    say('candidates: ${candidates?.length}: ${candidates?.map((g) => '${g.id} ${g.title}').join('; ')}');
    if (candidates == null || candidates.isEmpty) fail('NCBI search returned nothing');
    final picked = showGenomeReviewDialog(ctx(), search, candidates);
    await r.settle();
    final import = labelStarting('Import ');
    await r.frame('review', click: import, last: true);
    await r.tap(import, last: true);
    final selected = await picked ?? candidates;
    await tester.runAsync(() => c.importGenomes(selected, 'Trachinotus'));
    c.closeModal();
    await r.settle();
    // SynGenes flags the genes whose /gene and /product disagree: the
    // review opens by itself after the import.
    await r.dismiss('Apply Corrections', frameName: 'gene_names');
    // Option 2 of step 1: by accession, the mitogenome of T. mookalee
    // (not titled "complete genome" in GenBank) and the three outgroups of
    // Balcázar et al. (2026): Caranx crysos, C. latus, Selar crumenophthalmus.
    final accField = find.descendant(of: find.byType(AccessionListField), matching: find.byType(TextField));
    await r.reveal(accField, alignment: 0.3);
    await r.frame('accessions', click: accField, type: outgroupAccessions.join(' '));
    await tester.enterText(accField, outgroupAccessions.join('\n'));
    await r.settle();
    await r.frame('fetch', click: label('Fetch'));
    await tester.runAsync(() => c.fetchAccessions(outgroupAccessions.join(' ')));
    c.closeModal();
    await r.settle();
    await r.dismiss('Apply Corrections');
    say('records: ${c.records.length}: ${c.records.map((g) => '${g.accession} ${g.organism}').join('; ')}');
    File(p.join(out, 'genomes_records.tsv')).writeAsStringSync(
        [for (final g in c.records) '${g.accession}\t${g.organism}\t${g.sequence.length}'].join('\n'));
    await r.reveal(label('Loaded Records'), alignment: 0.05, last: true);
    await r.frame('loaded');

    // 2. Verify the records: COI against GenBank BLAST and the BOLD ID Engine.
    r.step = 'verify';
    final idButton = label('Identify species (GenBank + BOLD)');
    await r.reveal(idButton, alignment: 0.45);
    await r.frame('identify', click: idButton);
    await r.tap(idButton);
    final run = label('Identify');
    await r.frame('identify_setup', click: run, last: true);
    // The setup dialog closes without running: the identification itself
    // runs below, outside the test's fake clock.
    await r.dismiss('Cancel');
    final genes = [for (final g in c.identificationMarkers.keys) if (c.speciesIdOptions.boldAccepts(g)) g];
    say('identification genes: $genes of ${c.identificationMarkers.keys.join(', ')}');
    final ok = await tester.runAsync(() => c.identifySpecies(genes));
    say('identification: $ok; ${c.modal?.result}');
    c.closeModal();
    await r.settle();
    File(p.join(out, 'genomes_identification.tsv')).writeAsStringSync([
      for (final e in c.speciesIds.entries)
        [
          e.key,
          e.value.candidates.firstOrNull?.species ?? '',
          (e.value.candidates.firstOrNull?.bestIdentity ?? 0).toStringAsFixed(2),
          e.value.disagrees,
        ].join('\t'),
    ].join('\n'));
    unawaited(showSpeciesIdResults(ctx()));
    await r.settle();
    await r.frame('identified');
    await r.dismiss('Cancel');

    // 2b. The taxonomy of the records from GBIF (dataFishing): the steps
    // after step 2 wait for it.
    final taxButton = label('Fetch taxonomy (GBIF)');
    await r.reveal(taxButton, alignment: 0.45);
    await r.frame('taxonomy', click: taxButton);
    await tester.runAsync(() => c.fetchTaxonomy());
    say('taxonomy: ${c.modal?.result}');
    c.closeModal();
    await r.settle();
    await r.frame('taxonomy_done');

    // 3. Markers: the 13 protein-coding genes.
    r.step = 'markers';
    c.selectDefaultMarkers();
    await r.settle();
    say('feature types ${c.featureTypes}; markers ${c.activeMarkers.join(', ')}');
    await r.reveal(label('Features and Markers'), alignment: 0.05, last: true);
    await r.frame('markers');

    // 4. Codon alignment and whole-codon trimming.
    r.step = 'align';
    final codon = label('Codon-aware');
    await r.reveal(codon, alignment: 0.45);
    await r.frame('codons', click: codon);
    await r.tap(codon);
    c.setSeqMode(SeqMode.codon);
    if (!c.headerConfirmed) c.confirmHeader();
    await r.settle();
    final alignBtn = labelStarting('Run MAFFT Alignment');
    await r.reveal(alignBtn, alignment: 0.45);
    await r.frame('align', click: alignBtn);
    await tester.runAsync(() => c.alignAll());
    c.closeModal();
    await r.settle();
    // SPLACE asks whether to trim; the trimming card opens after yes.
    await r.reveal(label('Yes, set up trimming'), alignment: 0.5);
    await r.dismiss('Yes, set up trimming', frameName: 'trim_prompt');
    final trimBtn = labelStarting('Trim with');
    await r.reveal(trimBtn, alignment: 0.45);
    await r.frame('trim', click: trimBtn);
    await tester.runAsync(() => c.trimAll());
    c.closeModal();
    await r.settle();
    say('aligned: ${[for (final l in c.loci.values) '${l.name} ${l.aligned?.firstOrNull?.length}→${l.trimmed?.firstOrNull?.length}'].join('; ')}');
    await r.reveal(label('Alignment Results'), alignment: 0.05, last: true);
    await r.frame('aligned');

    // 5. Saturation by codon position, and its recommendation.
    r.step = 'saturation';
    final satBtn = label('Run saturation test');
    await r.reveal(satBtn, alignment: 0.45);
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
    // The recommendation, applied to the partitions of the supermatrix.
    final apply = labelStarting('Mark ');
    if (await r.reveal(apply)) {
      await r.frame('apply', click: apply);
      await r.tap(apply);
      say('codon exclusions: ${c.describeExclusions()}');
    }

    // 6. Supermatrix, partitioned by gene and codon position, and the
    // suggested outgroup.
    r.step = 'matrix';
    await tester.runAsync(() => c.suggestOutgroups());
    final s = c.outgroupSuggestion;
    say('outgroup suggestion: ${s?.taxa} (confident ${s?.confident})');
    final useOut = label('Use as outgroup');
    await r.reveal(useOut, alignment: 0.45);
    await r.frame('outgroup', click: useOut);
    // The outgroups of the published study (Caranx and Selar).
    final og = {
      for (final l in c.loci.values)
        for (final r in l.alignment ?? const <SeqRecord>[])
          if (r.id.contains('Caranx') || r.id.contains('Selar')) r.id,
    }.toList();
    say('outgroups: $og');
    c.setConcat(c.concat.copyWith(outgroups: og.isNotEmpty ? og : (s?.taxa ?? const [])));
    await r.settle();
    final build = label('Build supermatrix');
    await r.reveal(build, alignment: 0.45);
    await r.frame('build', click: build);
    await tester.runAsync(() => c.buildMatrix());
    c.closeModal();
    await r.settle();
    await r.frame('built');

    // 7. The tree (IQ-TREE 3, ModelFinder with merged partitions).
    r.step = 'tree';
    final iq = label('Run IQ-TREE3');
    await r.reveal(iq, alignment: 0.45);
    await r.frame('run', click: iq);
    await tester.runAsync(() => c.runIqtree(const IqtreeOptions(threads: '1')));
    say('tree: ${c.modal?.result}');
    c.closeModal();
    await r.settle();
    await r.frame('done');

    // 8. The figure and the methods text.
    r.step = 'figure';
    final open = label('Open the tree editor');
    await r.reveal(open, alignment: 0.45);
    await r.frame('open', click: open);
    await r.tap(open);
    final whole = label('Whole figure');
    if (whole.evaluate().isNotEmpty) await r.tap(whole);
    await r.frame('editor');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await r.settle();
    await r.reveal(label('Methods text'), alignment: 0.05, last: true);
    await r.frame('methods', click: label('Copy text and references'));

    await tester.runAsync(() => c.saveProject(p.join(out, 'trachinotus_mitogenomes.splc'), appVersion: appVersion));
    r.save();
  }, timeout: const Timeout(Duration(minutes: 90)));
}
