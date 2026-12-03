import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:splace/l10n/app_localizations.dart';
import 'package:splace/src/core/marker_search.dart';
import 'package:splace/src/services/ncbi.dart';
import 'package:splace/src/ui/chrome/genome_review_dialog.dart';
import 'package:splace/src/ui/theme.dart';
import 'package:splace/src/ui/widgets/kit.dart';

/// The review of a marker search: one row per specimen, the markers in
/// columns, the specimens grouped by voucher checked. Picture with
/// SPLACE_SCREENSHOTS=out_dir.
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

/// A search result as NCBI's esummary gives it.
GenomeCandidate _summary(String acc, String marker, String title, int length, {String? voucher, String country = 'Honduras: Gracias a Dios'}) =>
    GenomeCandidate.fromSummary(acc, {
      'title': 'Kinosternon leucostomum${voucher == null ? '' : ' voucher $voucher'} $title',
      'accessionversion': acc,
      'organism': 'Kinosternon leucostomum',
      'slen': length,
      'subtype': [if (voucher != null) 'specimen_voucher', 'country'].join('|'),
      'subname': [?voucher, country].join('|'),
    })..markers.add(marker);

void main() {
  testWidgets('markers in columns, one row per specimen; grouped specimens checked', (tester) async {
    await _loadFonts();
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final candidates = [
      _summary('OQ645757.1', '12S', '12S ribosomal RNA gene, partial sequence; mitochondrial', 412, voucher: 'FMNH:282717'),
      _summary('OQ645970.1', '16S', '16S ribosomal RNA gene, partial sequence; mitochondrial', 545, voucher: 'FMNH:282717'),
      _summary('OQ750709.1', 'CYTB', 'cytochrome b gene, complete cds; mitochondrial', 1140, voucher: 'FMNH 282717'),
      _summary('OQ645748.1', '12S', '12S ribosomal RNA gene, partial sequence; mitochondrial', 410, voucher: 'MVZ:264129', country: 'Guatemala: Zacapa'),
      _summary('OQ645965.1', '16S', '16S ribosomal RNA gene, partial sequence; mitochondrial', 540, voucher: 'MVZ:264129', country: 'Guatemala: Zacapa'),
      // Alone, without voucher.
      _summary('OQ750702.1', 'CYTB', 'cytochrome b gene, complete cds; mitochondrial', 1140),
    ];
    expect(candidates.first.country, 'Honduras: Gracias a Dios');
    List<GenomeCandidate>? result;
    final key = GlobalKey();
    await tester.pumpWidget(RepaintBoundary(
      key: key,
      child: MaterialApp(
        theme: buildSplaceTheme(Brightness.light),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () async => result = await showGenomeReviewDialog(
                  context,
                  const GenomeSearch(taxon: 'Kinosternon'),
                  candidates,
                  markers: const MarkerSearch(taxon: 'Kinosternon', genes: ['12S', '16S', 'CYTB']),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    // Markers as columns, the specimens as rows.
    for (final h in ['Species', 'Specimen', 'Linked by', '12S', '16S', 'CYTB', 'Locality']) {
      expect(find.text(h), findsOneWidget, reason: h);
    }
    expect(find.text('FMNH:282717'), findsOneWidget);
    expect(find.text('OQ750709.1 · 1140 bp'), findsOneWidget);
    // Grouped by voucher: checked; the lone CYTB: not.
    SmallSwitch boxOf(String label) {
      final y = tester.getCenter(find.text(label)).dy;
      return tester.widgetList<SmallSwitch>(find.byType(SmallSwitch)).firstWhere((b) => (tester.getCenter(find.byWidget(b)).dy - y).abs() < 4);
    }

    expect(boxOf('FMNH:282717').value, isTrue);
    expect(boxOf('MVZ:264129').value, isTrue);
    expect(boxOf('OQ750702.1').value, isFalse);
    expect([for (final c in candidates) if (c.selected) c.accession], hasLength(5));
    final out = Platform.environment['SPLACE_SCREENSHOTS'];
    if (out != null) {
      await tester.runAsync(() async {
        final image = await (key.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage();
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        File(p.join(out, 'marker_review.png')).writeAsBytesSync(bytes!.buffer.asUint8List());
      });
    }

    // Only the shared specimens.
    await tester.tap(find.text('Shared only (2)'));
    await tester.pump();
    expect(find.text('OQ750702.1'), findsNothing);
    expect(find.text('FMNH:282717'), findsOneWidget);
    if (out != null) {
      await tester.runAsync(() async {
        final image = await (key.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage();
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        File(p.join(out, 'marker_review_shared.png')).writeAsBytesSync(bytes!.buffer.asUint8List());
      });
    }
    await tester.tap(find.text('Shared only (2)'));
    await tester.pump();

    // By species: specimens, shared, with every marker, per marker, checked.
    await tester.tap(find.text('By species (1)'));
    await tester.pump();
    for (final h in ['Specimens', 'Shared', 'All markers', 'Checked']) {
      expect(find.text(h), findsOneWidget, reason: h);
    }
    final rowY = tester.getCenter(find.text('Kinosternon leucostomum')).dy;
    List<String> rowTexts() => [
          for (final e in find.byType(Text).evaluate())
            if ((tester.getCenter(find.byWidget(e.widget)).dy - rowY).abs() < 4) (e.widget as Text).data ?? '',
        ];
    // 3 specimens, 2 shared, 1 with all markers; 12S 2, 16S 2, CYTB 2; 2/3 checked.
    expect(rowTexts(), ['Kinosternon leucostomum', '3', '2', '1', '2', '2', '2', '2/3']);
    // Two of the three specimens checked: the species box is partial.
    final speciesBox = tester.widgetList<SmallSwitch>(find.byType(SmallSwitch)).firstWhere((b) => (tester.getCenter(find.byWidget(b)).dy - rowY).abs() < 4);
    expect(speciesBox.value, isNull);
    await tester.pump(const Duration(milliseconds: 400));
    if (out != null) {
      await tester.runAsync(() async {
        final image = await (key.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage();
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        File(p.join(out, 'marker_review_species.png')).writeAsBytesSync(bytes!.buffer.asUint8List());
      });
    }
    // A click opens the species' specimens.
    await tester.tap(find.text('Kinosternon leucostomum'));
    await tester.pump();
    expect(find.text('FMNH:282717'), findsOneWidget);
    expect(find.text('OQ750702.1'), findsOneWidget);

    // The header box checks every row.
    final header = tester.widgetList<SmallSwitch>(find.byType(SmallSwitch)).first;
    expect(header.value, isNull);
    await tester.tap(find.byWidget(header));
    await tester.pump();
    expect(candidates.every((c) => c.selected), isTrue);
    // A row's box unchecks its whole specimen.
    await tester.tap(find.text('MVZ:264129'));
    await tester.pump();
    expect([for (final c in candidates) if (!c.selected) c.accession], ['OQ645748.1', 'OQ645965.1']);
    await tester.tap(find.text('Import 4'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(result?.map((c) => c.accession), ['OQ645757.1', 'OQ645970.1', 'OQ750709.1', 'OQ750702.1']);
  });
}
