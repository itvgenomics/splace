import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:splace/l10n/app_localizations.dart';
import 'package:splace/src/app.dart';
import 'package:splace/src/core/genbank.dart';
import 'package:splace/src/core/genbank_markers.dart';
import 'package:splace/src/core/genbank_writer.dart';
import 'package:splace/src/core/specimens.dart';
import 'package:splace/src/state/project_controller.dart';
import 'package:splace/src/ui/chrome/specimen_dialog.dart';
import 'package:splace/src/ui/common.dart';
import 'package:splace/src/ui/sections/records_section.dart';
import 'package:splace/src/ui/theme.dart';
import 'package:splace/src/ui/widgets/kit.dart';

/// Individual markers of the same turtles (12S, 16S, CYTB as separate
/// GenBank records): linked by voucher, the record without one linked by
/// hand, one row per specimen. Pictures with SPLACE_SCREENSHOTS=out_dir.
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

const _species = 'Kinosternon leucostomum';

GbRecord _marker(String acc, String type, String gene, String product, {String? voucher, String species = _species}) => GbRecord(
      accession: acc,
      organism: species,
      lineage: 'Eukaryota; Metazoa; Chordata; Testudines; Kinosternidae; Kinosternon',
      definition: '$species${voucher == null ? '' : ' voucher $voucher'} $product gene, partial sequence; mitochondrial.',
      sequence: 'atgc' * 150,
      features: [
        GbFeature('source', '1..600', {'organism': species, 'organelle': 'mitochondrion', 'specimen_voucher': ?voucher}),
        GbFeature(type, '<1..>600', {'gene': gene, 'product': product}),
      ],
    );

/// Two turtles with 12S, 16S and CYTB; the CYTB of the second has no
/// voucher.
List<GbRecord> _records() => [
      _marker('OQ645757.1', 'rRNA', 'rrnS', '12S ribosomal RNA', voucher: 'FMNH:282717'),
      _marker('OQ645970.1', 'rRNA', 'rrnL', '16S ribosomal RNA', voucher: 'FMNH:282717'),
      _marker('OQ750709.1', 'CDS', 'cytb', 'cytochrome b', voucher: 'FMNH 282717'),
      _marker('OQ645748.1', 'rRNA', 'rrnS', '12S ribosomal RNA', voucher: 'MVZ:264129'),
      _marker('OQ645965.1', 'rRNA', 'rrnL', '16S ribosomal RNA', voucher: 'MVZ:264129'),
      _marker('OQ750702.1', 'CDS', 'cytb', 'cytochrome b'),
    ];

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('splace_specimens_'));
  tearDown(() => dir.deleteSync(recursive: true));

  Future<ProjectController> load([List<GbRecord>? records]) async {
    final c = ProjectController(autoDetectTools: false)..workDir = p.join(dir.path, 'project');
    final paths = [
      for (final r in records ?? _records()) (File(p.join(dir.path, '${r.accession}.gb'))..writeAsStringSync(writeGenBank(r))).path,
    ];
    await c.addGenBankFiles(paths);
    return c;
  }

  Future<void> openDialog(WidgetTester tester, ProjectController c, {GlobalKey? key}) async {
    await tester.pumpWidget(RepaintBoundary(
      key: key,
      child: ProjectScope(
        controller: c,
        child: MaterialApp(
          theme: buildSplaceTheme(Brightness.light),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Builder(builder: (context) => Center(child: TextButton(onPressed: () => showSpecimenDialog(context), child: const Text('open')))),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> apply(WidgetTester tester) async {
    await tester.tap(find.text('Use one row per specimen'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  /// The box of the row whose specimen column reads [label].
  SmallSwitch boxOf(WidgetTester tester, String label) {
    final y = tester.getCenter(find.text(label).first).dy;
    return tester.widgetList<SmallSwitch>(find.byType(SmallSwitch)).firstWhere((b) => (tester.getCenter(find.byWidget(b)).dy - y).abs() < 4);
  }

  testWidgets('linked rows come checked, the suggestion first and unchecked; checking it joins the record without voucher', (tester) async {
    await _loadFonts();
    tester.view.physicalSize = const Size(1300, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final c = (await tester.runAsync(load))!;
    expect(c.specimenLinkingApplies, isTrue);
    expect(c.specimenJoin, isFalse);
    // By voucher (FMNH:282717 = FMNH 282717): 3 specimens.
    expect(c.specimens, hasLength(3));
    GbRecord rec(String acc) => c.records.firstWhere((r) => r.accession == acc);
    expect(rec('OQ750709.1').specimen, 'FMNH:282717');
    expect(rec('OQ645965.1').specimen, 'MVZ:264129');
    expect(rec('OQ750702.1').specimen, 'OQ750702.1');

    final key = GlobalKey();
    await openDialog(tester, c, key: key);
    Future<void> shot(String name) async {
      final out = Platform.environment['SPLACE_SCREENSHOTS'];
      if (out == null) return;
      await tester.runAsync(() async {
        final image = await (key.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage();
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        File(p.join(out, '$name.png')).writeAsBytesSync(bytes!.buffer.asUint8List());
      });
    }

    expect(find.text('3 specimens'), findsOneWidget);
    expect(find.text('1 suggestion(s) to check'), findsOneWidget);
    // The MVZ turtle (12S, 16S) and the CYTB without voucher complement
    // each other: shown first, the CYTB under it.
    expect(find.text('To check (2)'), findsOneWidget);
    final top = [for (final l in ['MVZ:264129', 'OQ750702.1', 'FMNH:282717']) tester.getCenter(find.text(l).first).dy];
    expect(top, orderedEquals([...top]..sort()));
    expect(find.text('suggested: with MVZ:264129'), findsOneWidget);
    expect(boxOf(tester, 'FMNH:282717').value, isTrue);
    expect(boxOf(tester, 'MVZ:264129').value, isTrue);
    expect(boxOf(tester, 'OQ750702.1').value, isFalse);
    expect(find.text('6 records → 3 specimens when applied'), findsOneWidget);
    await shot('specimens_suggested');

    await tester.tap(find.text('OQ750702.1').first);
    await tester.pump();
    expect(boxOf(tester, 'OQ750702.1').value, isTrue);
    expect(find.text('6 records → 2 specimens when applied'), findsOneWidget);
    await shot('specimens_checked');
    await apply(tester);

    expect(c.specimenJoin, isTrue);
    expect(c.header.fields, ['family', 'species', 'specimen']);
    expect(c.specimens, hasLength(2));
    expect(rec('OQ750702.1').specimen, 'MVZ:264129');
    final h = c.header;
    expect(h.build(rec('OQ750702.1')), h.build(rec('OQ645748.1')));
    expect(h.build(rec('OQ750709.1')), h.build(rec('OQ645757.1')));
    expect(h.build(rec('OQ750709.1')), isNot(h.build(rec('OQ750702.1'))));
    expect(h.build(rec('OQ645757.1')), endsWith('Kinosternon_leucostomum_FMNH_282717'));
    expect(c.headerConflicts(), isEmpty);

    // One row per specimen in every marker.
    final genes = c.catalog!.visible({'CDS', 'rRNA'}).keys.toSet();
    final fastas = extractGeneFastas(c.records, c.catalog!, {'CDS', 'rRNA'}, genes, h, const {});
    final joined = onePerTaxon(fastas).fastas;
    expect(joined.keys, hasLength(3));
    for (final e in joined.entries) {
      expect(e.value.map((s) => s.header).toSet(), hasLength(2), reason: e.key);
    }

    // Saved with the project.
    final file = p.join(dir.path, 'turtles.splc');
    expect(await tester.runAsync(() => c.saveProject(file, appVersion: 'test')), isTrue);
    final d = ProjectController(autoDetectTools: false);
    expect(await tester.runAsync(() => d.openProject(file, into: p.join(dir.path, 'reopened'))), isTrue);
    expect(d.specimenJoin, isTrue);
    expect(d.specimens, hasLength(2));
    expect(d.records.firstWhere((r) => r.accession == 'OQ750702.1').specimen, 'MVZ:264129');

    // Reopened: the MVZ row says voucher and species; unchecking FMNH keeps
    // its three records apart.
    await openDialog(tester, c);
    expect(find.text('by voucher'), findsNWidgets(2));
    expect(find.text('by species'), findsOneWidget);
    await tester.tap(find.text('FMNH:282717'));
    await tester.pump();
    expect(find.text('6 records → 4 specimens when applied'), findsOneWidget);
    await apply(tester);
    expect(c.specimens, hasLength(4));
    expect({rec('OQ645757.1').specimen, rec('OQ645970.1').specimen, rec('OQ750709.1').specimen}, hasLength(3));
  });

  testWidgets('the header box checks every suggestion at once; Link to… joins a row by hand', (tester) async {
    tester.view.physicalSize = const Size(1300, 1300);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final c = (await tester.runAsync(() => load([
          _marker('MN000001.1', 'CDS', 'COX1', 'cytochrome c oxidase subunit I', species: 'Bufo bufo'),
          _marker('MN000002.1', 'CDS', 'cytb', 'cytochrome b', species: 'Bufo bufo'),
          // Two COI of one species: never suggested together.
          _marker('MN000003.1', 'CDS', 'COX1', 'cytochrome c oxidase subunit I', species: 'Rana x'),
          _marker('MN000004.1', 'CDS', 'COX1', 'cytochrome c oxidase subunit I', species: 'Rana x'),
          _marker('MN000005.1', 'CDS', 'cytb', 'cytochrome b', species: 'Rana x'),
          _marker('MN000006.1', 'CDS', 'cytb', 'cytochrome b', species: 'Hyla z'),
          _marker('MN000007.1', 'CDS', 'COX1', 'cytochrome c oxidase subunit I', species: 'Hyla z'),
        ])))!;
    expect(c.specimens, hasLength(7));
    await openDialog(tester, c);
    expect(find.text('3 suggestion(s) to check'), findsOneWidget);
    expect(find.text('7 records → 7 specimens when applied'), findsOneWidget);
    // Every box at once.
    final header = tester.widgetList<SmallSwitch>(find.byType(SmallSwitch)).first;
    expect(header.value, isFalse);
    await tester.tap(find.byWidget(header));
    await tester.pump();
    expect(find.text('7 records → 4 specimens when applied'), findsOneWidget);
    // The other COI of Rana x, linked by hand to the CYTB.
    final rowY = tester.getCenter(find.text('MN000004.1').first).dy;
    final buttons = find.widgetWithText(ChipButton, 'Link to…');
    final mine = [for (var i = 0; i < buttons.evaluate().length; i++) i].firstWhere((i) => (tester.getCenter(buttons.at(i)).dy - rowY).abs() < 4);
    await tester.tap(buttons.at(mine));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    // The search finds the CYTB of Rana x.
    await tester.enterText(find.byType(TextField).last, 'CYTB');
    await tester.pump();
    expect(find.byKey(const ValueKey('link-to-MN000003.1')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('link-to-MN000005.1')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await apply(tester);
    String? of(String acc) => c.records.firstWhere((r) => r.accession == acc).specimen;
    expect(of('MN000001.1'), of('MN000002.1'));
    expect(of('MN000006.1'), of('MN000007.1'));
    expect(c.specimens.where((s) => s.link == SpecimenLink.species), isNotEmpty);
    expect(c.specimens.where((s) => s.link == SpecimenLink.manual), isNotEmpty);
    expect(of('MN000004.1'), isNot(of('MN000003.1')));
  });

  testWidgets('step 2 stays hidden until the individual markers are linked by specimen', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final c = (await tester.runAsync(load))!
      ..splashVisible = false
      ..tutorialAtStart = false;
    expect(c.specimensPending, isTrue);
    await tester.pumpWidget(SplaceApp(controller: c));
    await tester.pump();
    expect(find.byType(RecordsSection), findsNothing);
    expect(find.textContaining('Step 2 opens once they are linked'), findsOneWidget);

    c.applySpecimenLinks(c.manualSpecimens);
    await tester.pump();
    expect(c.specimensPending, isFalse);
    expect(find.byType(RecordsSection), findsOneWidget);
    expect(find.textContaining('Step 2 opens once they are linked'), findsNothing);

    // New records: linked again before step 2.
    final more = File(p.join(dir.path, 'more.gb'))
      ..writeAsStringSync(writeGenBank(_marker('OQ645751.1', 'rRNA', 'rrnS', '12S ribosomal RNA', voucher: 'FMNH:282718')));
    await tester.runAsync(() => c.addGenBankFiles([more.path]));
    await tester.pump();
    expect(c.specimensPending, isTrue);
    expect(find.byType(RecordsSection), findsNothing);
    c.dispose();
  });
}
