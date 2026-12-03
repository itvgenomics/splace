import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:splace/l10n/app_localizations.dart';
import 'package:splace/src/core/fasta.dart';
import 'package:splace/src/core/genbank.dart';
import 'package:splace/src/core/locus_organizer.dart';
import 'package:splace/src/services/ncbi.dart';
import 'package:splace/src/state/project_controller.dart';
import 'package:splace/src/ui/chrome/genome_review_dialog.dart';
import 'package:splace/src/ui/common.dart';
import 'package:splace/src/ui/sections/organizer_dialog.dart';
import 'package:splace/src/ui/theme.dart';

final _shot = GlobalKey();

/// With SPLACE_SCREENSHOTS=out_dir, a picture of the window.
Future<void> _picture(WidgetTester tester, String name) async {
  final out = Platform.environment['SPLACE_SCREENSHOTS'];
  if (out == null) return;
  await tester.runAsync(() async {
    final image = await (_shot.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage();
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    File(p.join(out, '$name.png')).writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

Widget _app(Widget Function(BuildContext) onOpen, {ProjectController? c}) {
  final app = MaterialApp(
    theme: buildSplaceTheme(Brightness.light),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(body: Builder(builder: (context) => Center(child: onOpen(context)))),
  );
  return RepaintBoundary(key: _shot, child: c == null ? app : ProjectScope(controller: c, child: app));
}

/// Modal headers animate forever: a few frames instead of pumpAndSettle.
Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

void main() {
  testWidgets('GenBank files (1c): the records are reviewed before they are added', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final records = [
      for (final n in ['01', '02', '03'])
        ...parseGenBankFile(File('assets/examples/genbank/$n.gb').readAsStringSync(), fileName: '$n.gb'),
    ];
    final candidates = [for (final r in records) GenomeCandidate.fromRecord(r)];
    expect(candidates.every((c) => c.fileRecord != null && c.length == c.fileRecord!.sequence.length), isTrue);
    List<GenomeCandidate>? result;
    await tester.pumpWidget(_app((context) => TextButton(
          onPressed: () async => result = await showRecordsReviewDialog(context, candidates, title: 'Review records before adding', subtitle: 'files'),
          child: const Text('open'),
        )));
    await tester.tap(find.text('open'));
    await _settle(tester);

    expect(find.text('Review records before adding'), findsOneWidget);
    await _picture(tester, 'review_genbank_files');
    // The length column, and the selection shortcuts as buttons under the
    // search (no menu).
    expect(find.text('Length'), findsOneWidget);
    expect(find.text('${records.first.sequence.length} bp'), findsWidgets);
    await tester.tap(find.text('Disable all'));
    await tester.pump();
    expect(find.text('Import 0'), findsOneWidget);
    await tester.tap(find.text('Enable all'));
    await tester.pump();
    await tester.tap(find.text('Import ${records.length}'));
    await _settle(tester);
    expect(result, hasLength(records.length));
    expect([for (final c in result!) c.fileRecord!.accession], [for (final r in records) r.accession]);
  });

  testWidgets('DNA barcodes: the header is only the name; lengths and their mean are shown', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final work = Directory.systemTemp.createTempSync('splace_barcodes_');
    addTearDown(() => work.deleteSync(recursive: true));
    final c = ProjectController(autoDetectTools: false)
      ..splashVisible = false
      ..workDir = p.join(work.path, 'project')
      ..barcodingMode = true;
    // Headers written as sample_marker: read as loci they would be split.
    c.inputs.add(FastaInput('fish_coi.fasta', [
      SeqRecord('MZ001_COI', 'A' * 600),
      SeqRecord('MZ002_COI some note', 'C' * 650),
      SeqRecord('MZ003_COI', '${'G' * 200}---'),
    ]));
    await tester.pumpWidget(_app((context) => TextButton(onPressed: () => showOrganizerDialog(context), child: const Text('open')), c: c));
    await tester.tap(find.text('open'));
    await _settle(tester);

    expect(find.text('DNA barcodes (one specimen per sequence)'), findsOneWidget);
    // The numbers on one line of text (no cards).
    expect(find.textContaining('Mean length', findRichText: true), findsOneWidget);
    expect(find.textContaining('483 bp', findRichText: true), findsOneWidget); // (600 + 650 + 200) / 3, gaps left out
    expect(find.textContaining('200–650 bp', findRichText: true), findsOneWidget);
    expect(find.text('200 bp'), findsOneWidget);
    // The marker comes from the headers; the third is under half the mean.
    expect(find.widgetWithText(TextField, 'COI'), findsOneWidget);
    expect(find.textContaining('shorter than half the mean'), findsOneWidget);
    expect(find.text('3 of 3 selected · COI'), findsOneWidget);
    await _picture(tester, 'organizer_barcodes');

    // A minimum length turns the short one off; it is left out.
    await tester.enterText(find.widgetWithText(TextField, '0').first, '300');
    await _settle(tester);
    expect(find.text('2 of 3 selected · COI'), findsOneWidget);
    expect(find.textContaining('2 / 3', findRichText: true), findsOneWidget);
    await _picture(tester, 'organizer_barcodes_min');

    await tester.tap(find.text('Use 2 barcode(s)'));
    for (var i = 0; i < 40 && c.organized?.loci.length != 1; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
    }
    expect(c.organized?.loci, ['COI']);
    expect(c.organized?.samples, ['MZ001_COI', 'MZ002_COI']);
    expect(c.inputs.single.records, hasLength(2));
    expect(c.organizer.locus.source, FieldSource.constant);
    expect(c.barcodingMode, isTrue);
    expect(c.barcodeLocus, 'COI');
    expect(c.barcodeSequences.keys, ['MZ001_COI', 'MZ002_COI']);
  });

  testWidgets('Loci: a minimum length leaves the short sequences out', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final work = Directory.systemTemp.createTempSync('splace_loci_');
    addTearDown(() => work.deleteSync(recursive: true));
    final c = ProjectController(autoDetectTools: false)
      ..splashVisible = false
      ..workDir = p.join(work.path, 'project');
    c.pendingInputs.add(FastaInput('loci.fasta', [
      SeqRecord('S1-L01', 'A' * 400),
      SeqRecord('S1-L02', 'C' * 380),
      SeqRecord('S2-L01', 'G' * 90),
      SeqRecord('S2-L02', 'T' * 410),
    ]));
    c.organizer = const OrganizerConfig(sample: FieldRule.header(start: 0, end: 1, delimiters: '-'), locus: FieldRule.header(start: -1, delimiters: '-'));
    await tester.pumpWidget(_app((context) => TextButton(onPressed: () => showOrganizerDialog(context), child: const Text('open')), c: c));
    await tester.tap(find.text('open'));
    await _settle(tester);
    expect(find.text('No minimum: every sequence is kept.'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, '0').first, '100');
    await _settle(tester);
    expect(find.text('1 sequence(s) shorter than 100 bp will be left out.'), findsOneWidget);
    await _picture(tester, 'organizer_loci');
    await tester.tap(find.textContaining('marker FASTA files'));
    for (var i = 0; i < 40 && c.organized == null; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
    }
    expect(c.pendingInputs, isEmpty);
    expect([for (final r in c.inputs.single.records) r.header], ['S1-L01', 'S1-L02', 'S2-L02']);
  });

  test('FASTA files wait for confirmation: cancelled ones are dropped, confirmed ones join', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final work = Directory.systemTemp.createTempSync('splace_pending_');
    addTearDown(() => work.deleteSync(recursive: true));
    final c = ProjectController(autoDetectTools: false)
      ..splashVisible = false
      ..workDir = p.join(work.path, 'project');
    String fasta(String name, List<String> ids) =>
        (File(p.join(work.path, name))..writeAsStringSync([for (final id in ids) '>$id\n${'ACGT' * 50}\n'].join())).path;
    final first = fasta('first.fasta', ['A1_COI', 'A2_COI']);
    final second = fasta('second.fasta', ['B1_COI', 'B2_COI', 'B3_COI']);

    await c.addFiles([first]);
    expect(c.inputs, isEmpty);
    expect(c.pendingInputs.single.fileName, 'first.fasta');
    expect(c.organizerReview, isTrue);
    c.dismissOrganizerReview(); // Cancel
    expect(c.pendingInputs, isEmpty);
    expect(c.inputs, isEmpty);

    await c.addFiles([second]);
    expect(c.pendingInputs.single.fileName, 'second.fasta');
    await c.applyOrganizer(c.organizerStart);
    expect(c.pendingInputs, isEmpty);
    expect([for (final f in c.inputs) f.fileName], ['second.fasta']);

    // Confirmed again: the new file joins the one confirmed before.
    await c.addFiles([first]);
    expect(c.inputs, hasLength(1));
    await c.applyOrganizer(c.organizerStart, exclude: {0}); // B1_COI turned off
    expect([for (final f in c.inputs) f.fileName], ['second.fasta', 'first.fasta']);
    expect([for (final f in c.inputs) for (final r in f.records) r.header], ['B2_COI', 'B3_COI', 'A1_COI', 'A2_COI']);
  });
}
