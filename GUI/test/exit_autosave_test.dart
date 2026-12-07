import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:archive/archive_io.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:splace/src/app.dart';
import 'package:splace/src/core/genbank.dart';
import 'package:splace/src/core/genbank_writer.dart';
import 'package:splace/src/state/project_controller.dart';

/// Unsaved work is not lost: it is kept aside every few minutes, offered
/// back at start, and closing the window asks first.
void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('splace_autosave_'));
  tearDown(() => tmp.deleteSync(recursive: true));

  Future<String> gb(String acc) async {
    final r = GbRecord(
      accession: acc,
      organism: 'Bufo bufo',
      lineage: 'Eukaryota; Chordata; Amphibia; Anura; Bufonidae; Bufo',
      definition: 'Bufo bufo COI',
      sequence: 'atgc' * 100,
      features: [
        GbFeature('source', '1..400', {'organism': 'Bufo bufo'}),
        GbFeature('CDS', '1..400', {'gene': 'COX1', 'product': 'cytochrome c oxidase subunit I'}),
      ],
    );
    return (File(p.join(tmp.path, '$acc.gb'))..writeAsStringSync(writeGenBank(r))).path;
  }

  test('autosave, recovery and what a save does to it', () async {
    final docs = p.join(tmp.path, 'Documents', 'SPLACE');
    final work = p.join(docs, 'projects', 'p1');
    final c = ProjectController(autoDetectTools: false)..workDir = work;
    addTearDown(c.dispose);
    // Nothing to keep yet.
    await c.autosave(appVersion: 'test');
    expect(File(p.join(work, '.splace', 'autosave.json')).existsSync(), isFalse);

    await c.addGenBankFiles([await gb('MN000001.1')]);
    c.checkUnsaved();
    expect(c.unsaved.value, isTrue);
    await c.autosave(appVersion: 'test');
    final file = File(p.join(work, '.splace', 'autosave.json'));
    expect(file.existsSync(), isTrue);

    final found = await findAutosaves(docs);
    expect(found.single.dir, work);
    expect(found.single.records, 1);

    // Recovered in place, still unsaved.
    final d = ProjectController(autoDetectTools: false);
    addTearDown(d.dispose);
    expect(await d.recoverAutosave(work), isTrue);
    expect(d.records.single.accession, 'MN000001.1');
    expect(d.workDir, work);
    expect(d.unsaved.value, isTrue);

    // Saving drops the autosave, and the project file does not carry it.
    final target = p.join(tmp.path, 'saved.splc');
    expect(await d.saveProject(target, appVersion: 'test'), isTrue);
    expect(file.existsSync(), isFalse);
    await c.autosave(appVersion: 'test');
    expect(await d.saveProject(target, appVersion: 'test'), isTrue);
    final input = InputFileStream(target);
    final names = ZipDecoder().decodeStream(input).files.map((f) => f.name).toList();
    input.closeSync();
    expect(names.where((n) => n.contains('.splace')), isEmpty);
  });

  testWidgets('closing with unsaved changes asks first', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final c = ProjectController(autoDetectTools: false)
      ..workDir = p.join(tmp.path, 'w')
      ..splashVisible = false
      ..tutorialAtStart = false;
    addTearDown(c.dispose);
    await tester.pumpWidget(SplaceApp(controller: c));
    await tester.pump();

    // Nothing to lose: it just closes.
    expect(await tester.binding.handleRequestAppExit(), AppExitResponse.exit);

    final path = await tester.runAsync(() => gb('MN000002.1'));
    await tester.runAsync(() => c.addGenBankFiles([path!]));
    c.checkUnsaved();
    expect(c.unsaved.value, isTrue);

    // Cancel keeps the window.
    var answer = tester.binding.handleRequestAppExit();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Close SPLACE?'), findsOneWidget);
    expect(find.text('This project has unsaved changes.'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(await answer, AppExitResponse.cancel);

    // Close without saving.
    answer = tester.binding.handleRequestAppExit();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Close without saving'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(await answer, AppExitResponse.exit);
  });

  test('the folder of a project left is deleted, unless it has an autosave or the user chose it', () async {
    final docs = p.join(tmp.path, 'Documents', 'SPLACE');
    Directory folder(String name, {bool autosave = false}) {
      final d = Directory(p.join(docs, 'projects', name))..createSync(recursive: true);
      File(p.join(d.path, '01_loci', 'COI.fasta'))
        ..createSync(recursive: true)
        ..writeAsStringSync('>a\nACGT\n');
      if (autosave) File(p.join(d.path, '.splace', 'autosave.json')).createSync(recursive: true);
      return d;
    }

    final left = folder('left'), kept = folder('kept', autosave: true), untouched = folder('untouched');
    final chosen = Directory(p.join(tmp.path, 'elsewhere'))..createSync();
    expect(markProjectReleased(docs, left.path), isTrue);
    expect(markProjectReleased(docs, kept.path), isFalse);
    expect(markProjectReleased(docs, chosen.path), isFalse);
    expect(await pruneReleasedProjects(docs), 1);
    expect([left.existsSync(), kept.existsSync(), untouched.existsSync(), chosen.existsSync()], [false, true, true, true]);
  });
}
