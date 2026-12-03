import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:splace/l10n/app_localizations.dart';
import 'package:splace/src/core/genbank.dart';
import 'package:splace/src/core/genbank_markers.dart';
import 'package:splace/src/core/genbank_writer.dart';
import 'package:splace/src/core/marker_diagnostics.dart';
import 'package:splace/src/state/project_controller.dart';
import 'package:splace/src/ui/common.dart';
import 'package:splace/src/ui/sections/feature_types_panel.dart';
import 'package:splace/src/ui/sections/load_section.dart';
import 'package:splace/src/ui/theme.dart';
import 'package:splace/src/ui/widgets/accession_field.dart';
import 'package:splace/src/ui/widgets/kit.dart';

/// Step 1b (one accession per line, numbered, invalid lines block Fetch),
/// the result of each option beside its button, and "Remove" in the gene
/// review. Pictures with SPLACE_SCREENSHOTS=out_dir.
Future<void> _loadFonts() async {
  final families = {
    'Montserrat': ['Regular', 'Italic', 'Medium', 'SemiBold', 'Bold'].map((w) => 'assets/fonts/Montserrat-$w.ttf'),
    'JetBrainsMono': ['assets/fonts/JetBrainsMono-Regular.ttf', 'assets/fonts/JetBrainsMono-Medium.ttf'],
    'FASolid': ['assets/fonts/fa-solid-900.ttf'],
  };
  for (final e in families.entries) {
    final loader = FontLoader(e.key);
    for (final f in e.value) {
      loader.addFont(rootBundle.load(f));
    }
    await loader.load();
  }
}

GbFeature _cds(String gene, String product, String loc) => GbFeature('CDS', loc, {'gene': gene, 'product': product});

/// Three genomes: NC_3 has an unknown name (orf1) and an ND4 whose
/// /product says COX1.
List<GbRecord> _records() => [
      for (final (acc, features) in [
        ('NC_000001.1', [_cds('COX1', 'cytochrome c oxidase subunit 1', '1..600'), _cds('ND4', 'NADH dehydrogenase subunit 4', '601..1200')]),
        ('NC_000002.1', [_cds('COX1', 'cytochrome c oxidase subunit 1', '1..600'), _cds('ND4', 'NADH dehydrogenase subunit 4', '601..1200')]),
        ('NC_000003.1', [_cds('orf1', 'hypothetical protein', '1..600'), _cds('ND4', 'cytochrome c oxidase subunit 1', '601..1200')]),
      ])
        GbRecord(
          accession: acc,
          organism: 'Caranx hippos',
          lineage: 'Eukaryota; Chordata; Actinopteri; Carangiformes; Carangidae; Caranx',
          definition: 'Caranx hippos mitochondrion, complete genome.',
          features: features,
          sequence: 'acgt' * 400,
        ),
    ];

Future<List<String>> _writeRecords(Directory dir) async => [
      for (final r in _records()) (File(p.join(dir.path, '${r.accession}.gb'))..writeAsStringSync(writeGenBank(r))).path,
    ];

Widget _app(ProjectController c, Widget child, {GlobalKey? key}) => RepaintBoundary(
      key: key,
      child: ProjectScope(
        controller: c,
        child: MaterialApp(
          theme: buildSplaceTheme(Brightness.light),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: child),
        ),
      ),
    );

Future<void> _shot(WidgetTester tester, GlobalKey key, String name) async {
  final out = Platform.environment['SPLACE_SCREENSHOTS'];
  if (out == null) return;
  await tester.runAsync(() async {
    final image = await (key.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage();
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    File(p.join(out, '$name.png')).writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

/// Dialog transitions (pumpAndSettle never settles with the tooltips'
/// timers).
Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('splace_step1_'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('records are counted by the option that loaded them; the gene review removes and restores features', () async {
    final c = ProjectController(autoDetectTools: false)..workDir = p.join(dir.path, 'project');
    await c.addGenBankFiles(await _writeRecords(dir));
    expect(c.recordsLoadedBy('1c'), 3);
    expect(c.recordsLoadedBy('1b'), 0);
    expect(c.loadStatus['1c']!.en, 'Loaded 3 record(s) from 3 file(s)');
    // The same files again: nothing new, and the status says so.
    await c.addGenBankFiles(await _writeRecords(dir));
    expect(c.recordsLoadedBy('1c'), 3);
    expect(c.loadStatus['1c']!.en, 'Loaded 3 record(s) from 3 file(s) · 3 already loaded');

    final nc3 = c.records[2];
    int feature(String gene) => nc3.features.indexWhere((f) => f.q('gene') == gene);
    expect(c.catalog!.unknown.map((u) => u.name), ['ORF1']);
    // /gene ND4 × /product COX1: the name in use.
    final used = c.geneReview!.conflicts.single.used;

    c.applyGeneOverrides(const {}, removed: {featureKey(nc3, feature('orf1')), featureKey(nc3, feature('ND4'))});
    expect(c.catalog!.unknown, isEmpty);
    expect(c.geneReview!.conflicts, isEmpty);
    expect(c.catalog!.recordGenes[2], isEmpty);
    expect({for (final f in c.removedGeneFeatures.values) f.name}, {'ORF1', used});
    // That gene is missing from NC_3 because it was removed; the record stays.
    expect(c.records, hasLength(3));
    expect(c.missingCause(used, const SampleRef('gb:2', 'Caranx hippos')).reason, MissingReason.removed);

    c.restoreGeneFeatures([featureKey(nc3, feature('orf1'))]);
    expect(c.catalog!.unknown.map((u) => u.name), ['ORF1']);
    expect({for (final f in c.removedGeneFeatures.values) f.name}, {used});

    c.clearRecords();
    expect(c.loadStatus, isEmpty);
  });

  testWidgets('1b: pasted text becomes one numbered accession per line; an invalid line blocks Fetch', (tester) async {
    await _loadFonts();
    tester.view.physicalSize = const Size(1100, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final c = ProjectController(autoDetectTools: false)..workDir = p.join(dir.path, 'project');
    final paths = await tester.runAsync(() => _writeRecords(dir));
    await tester.runAsync(() => c.addGenBankFiles(paths!));
    c.loadStatus['1b'] = const UiText('fetched', 'Fetched 2/2 records', ['2', '2', '0']);
    final key = GlobalKey();
    await tester.pumpWidget(_app(c, const SingleChildScrollView(padding: EdgeInsets.all(16), child: LoadSection(active: true)), key: key));
    await tester.pump();

    final field = find.descendant(of: find.byType(AccessionListField), matching: find.byType(EditableText));
    PrimaryButton fetch() => tester.widget<PrimaryButton>(find.widgetWithText(PrimaryButton, 'Fetch'));
    String text() => tester.widget<EditableText>(field).controller.text;

    await tester.enterText(field, 'NC_024026.1, KJ184305.1;; Caranx\r\n\r\n\r\nKJ184305.1\tNC_024184.1');
    await tester.pump();
    expect(text(), 'NC_024026.1\nKJ184305.1\nCaranx\nKJ184305.1\nNC_024184.1');
    expect(find.textContaining('line 3 “Caranx”'), findsOneWidget);
    expect(fetch().onPressed, isNull);
    // The status of 1b and the records of 1c beside their buttons.
    expect(find.text('Fetched 2/2 records'), findsOneWidget);
    expect(find.text('3 record(s) from here'), findsOneWidget);
    await _shot(tester, key, 'step1b_invalid');

    await tester.enterText(field, 'NC_024026.1\nKJ184305.1\nKJ184305.1\nNC_024184.1');
    await tester.pump();
    expect(fetch().onPressed, isNotNull);
    expect(find.text('4 accession number(s), one per line · 1 repeated (fetched once)'), findsOneWidget);
    await _shot(tester, key, 'step1b_valid');
  });

  testWidgets('1b: a spreadsheet pasted with empty cells keeps every line numbered beside its accession', (tester) async {
    tester.view.physicalSize = const Size(1100, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final c = ProjectController(autoDetectTools: false)..workDir = p.join(dir.path, 'project');
    await tester.pumpWidget(_app(c, const SingleChildScrollView(padding: EdgeInsets.all(16), child: LoadSection(active: true))));
    // Three Excel columns, 115 rows, 11 cells of the third empty: 334
    // accessions.
    final rows = [
      for (var i = 0; i < 115; i++) ['OQ${645748 + i}', 'OQ${645900 + i}', if (i % 10 != 4 || i > 110) 'OQ${750700 + i}' else ''].join('\t'),
    ];
    final field = find.descendant(of: find.byType(AccessionListField), matching: find.byType(EditableText));
    await tester.enterText(field, '${rows.join('\r\n')}\r\n');
    await tester.pump();
    final text = tester.widget<EditableText>(field).controller.text;
    final lines = text.split('\n');
    expect(lines, hasLength(334));
    expect(lines.last, 'OQ750814');
    expect(find.text('334 accession number(s), one per line'), findsOneWidget);
    // Numbers 1…334, nothing after.
    final gutter = find.descendant(of: find.byType(AccessionListField), matching: find.text('334'));
    expect(gutter, findsOneWidget);
    expect(find.descendant(of: find.byType(AccessionListField), matching: find.text('335')), findsNothing);
    // Number 334 on the same row as the last accession.
    final editable = tester.state<EditableTextState>(field).renderEditable;
    final caret = editable.getLocalRectForCaret(TextPosition(offset: text.length - lines.last.length));
    final lastLineTop = editable.localToGlobal(caret.topLeft).dy;
    final numberRow = tester.getRect(find.ancestor(of: gutter, matching: find.byType(Container)).first);
    expect((numberRow.top - lastLineTop).abs(), lessThan(1.5), reason: 'number row at ${numberRow.top}, text line at $lastLineTop');
  });

  testWidgets('gene review: Remove takes the gene out when applied, Restore brings it back', (tester) async {
    await _loadFonts();
    tester.view.physicalSize = const Size(1300, 1500);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final c = ProjectController(autoDetectTools: false)..workDir = p.join(dir.path, 'project');
    final paths = await tester.runAsync(() => _writeRecords(dir));
    await tester.runAsync(() => c.addGenBankFiles(paths!));
    final key = GlobalKey();
    await tester.pumpWidget(_app(
      c,
      Builder(builder: (context) => Center(child: TextButton(onPressed: () => showGeneReviewDialog(context), child: const Text('open')))),
      key: key,
    ));
    await tester.tap(find.text('open'));
    await _settle(tester);

    expect(find.widgetWithText(ChipButton, 'Remove'), findsNWidgets(2));
    // The unknown name (the last card).
    await tester.tap(find.widgetWithText(ChipButton, 'Remove').last);
    await tester.pump();
    expect(find.text('Will be removed'), findsNWidgets(2));
    expect(find.widgetWithText(ChipButton, 'Undo'), findsOneWidget);
    await _shot(tester, key, 'gene_review_remove');

    await tester.tap(find.text('Apply Corrections'));
    await _settle(tester);
    expect(c.catalog!.unknown, isEmpty);
    expect({for (final f in c.removedGeneFeatures.values) f.name}, {'ORF1'});

    await tester.tap(find.text('open'));
    await _settle(tester);
    // The section title is a kicker (upper case).
    expect(find.text('REMOVED FROM THE MARKERS (1)'), findsOneWidget);
    await _shot(tester, key, 'gene_review_removed');
    await tester.tap(find.widgetWithText(ChipButton, 'Restore'));
    await _settle(tester);
    expect(c.removedGeneFeatures, isEmpty);
    expect(c.catalog!.unknown.map((u) => u.name), ['ORF1']);
    // The restored name is a card again, with its suggestion.
    expect(find.widgetWithText(ChipButton, 'Remove'), findsNWidgets(2));
  });
}
