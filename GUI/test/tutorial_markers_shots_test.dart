@Tags(['screenshots', 'network'])
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:splace/src/app.dart';
import 'package:splace/src/core/tool_commands.dart';
import 'package:splace/src/services/ncbi.dart';
import 'package:splace/src/state/project_controller.dart';
import 'package:splace/src/core/marker_search.dart';
import 'package:splace/src/ui/chrome/genome_review_dialog.dart';
import 'package:splace/src/ui/chrome/specimen_dialog.dart';
import 'package:splace/src/ui/chrome/species_id_dialogs.dart';
import 'package:splace/src/ui/common.dart' show appVersion;

import 'tutorial/recorder.dart';

/// Tutorial 2 of docs/tutorial.html: individual markers (COI, CYTB and
/// 16S) of Selene (Carangidae) from GenBank and BOLD, joined by specimen,
/// from the search to the tree. Real network and bundled tools; opt-in:
///
///   SPLACE_SCREENSHOTS=out_dir flutter test test/tutorial_markers_shots_test.dart
///
/// Each frame records where the user clicks next (tutorial/recorder.dart).
void main() {
  final out = Platform.environment['SPLACE_SCREENSHOTS'];

  testWidgets('tutorial: Selene markers', (tester) async {
    if (out == null) return;
    HttpOverrides.global = null;
    await loadAppFonts();
    tester.view.physicalSize = const Size(2880, 1800);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);

    final key = GlobalKey();
    final work = p.join(Directory.current.path, 'build', 'tutorial', 'markers_project');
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
    final r = Recorder(tester, key, out, 'markers');
    await r.settle();
    BuildContext ctx() => tester.element(find.byType(Scaffold).first);

    // 1. Search NCBI and BOLD: individual markers of Selene (moonfishes).
    r.step = 'search';
    final markers = label('Individual markers');
    await r.reveal(markers, alignment: 0.3);
    await r.frame('mode', click: markers);
    await r.tap(markers);
    final taxon = find.byWidgetPredicate((w) => w is TextField && w.decoration?.hintText == 'Carangidae');
    await r.frame('taxon', click: taxon, type: 'Selene');
    await tester.enterText(taxon, 'Selene');
    await r.settle();
    // The default markers are COI, 12S and CYTB: 12S out, 16S in.
    final m12 = find.descendant(of: find.byType(Wrap), matching: find.text('12S'));
    await r.reveal(m12, alignment: 0.45);
    await r.frame('marker_12s', click: m12);
    await r.tap(m12);
    final m16 = find.descendant(of: find.byType(Wrap), matching: find.text('16S'));
    await r.frame('marker_16s', click: m16);
    await r.tap(m16);
    final searchBtn = label('Search');
    await r.reveal(searchBtn, alignment: 0.6);
    await r.frame('search', click: searchBtn);
    const search = MarkerSearch(taxon: 'Selene', genes: ['COI', 'CYTB', '16S'], bold: true);
    const genomeSearch = GenomeSearch(taxon: 'Selene');
    final candidates = await tester.runAsync(() => c.searchMarkers(search));
    c.closeModal();
    await r.settle();
    say('candidates: ${candidates?.length}');
    if (candidates == null || candidates.isEmpty) fail('marker search returned nothing');
    final picked = showGenomeReviewDialog(ctx(), genomeSearch, candidates, markers: search, truncated: c.lastMarkerSearch?.truncated ?? const {});
    await r.settle();
    // The review starts with the specimens whose markers share a voucher;
    // for a tree of the genus, one specimen per species.
    final menu = find.text('Select');
    await r.frame('review', click: menu, last: true);
    await r.tap(menu, last: true);
    final one = label('One specimen per species');
    await r.frame('one_per_species', click: one, last: true);
    await r.tap(one, last: true);
    final import = labelStarting('Import ');
    await r.frame('review_import', click: import, last: true);
    await r.tap(import, last: true);
    final selected = await picked ?? candidates;
    say('selected: ${selected.length}');
    await tester.runAsync(() => c.importMarkers(selected, search));
    c.closeModal();
    await r.settle();
    await r.dismiss('Apply Corrections', frameName: 'gene_names');
    // Records of different markers: which ones are the same specimen.
    if (c.specimenLinkingApplies) {
      unawaited(showSpecimenDialog(ctx()));
      await r.settle();
      await r.dismiss('Use one row per specimen', frameName: 'specimens');
      await r.dismiss('Cancel');
    }
    say('records: ${c.records.length}: ${c.records.map((g) => '${g.accession} ${g.organism}').join('; ')}');
    File(p.join(out, 'markers_records.tsv')).writeAsStringSync(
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
    File(p.join(out, 'markers_identification.tsv')).writeAsStringSync([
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
    // COI, CYTB and 16S (rRNA): every marker searched.
    c.selectAllMarkers();
    await r.settle();
    say('feature types ${c.featureTypes}; markers ${c.activeMarkers.join(', ')}');
    await r.reveal(label('Features and Markers'), alignment: 0.05, last: true);
    await r.frame('markers');

    // 4. Nucleotide alignment (16S is an rRNA) and trimming.
    r.step = 'align';
    // Nucleotide alignment: 16S is not protein-coding.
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
    if (s != null) c.setConcat(c.concat.copyWith(outgroups: s.taxa));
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

    await tester.runAsync(() => c.saveProject(p.join(out, 'selene_markers.splc'), appVersion: appVersion));
    r.save();
  }, timeout: const Timeout(Duration(minutes: 90)));
}
