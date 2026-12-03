import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:splace/src/core/genbank.dart';
import 'package:splace/src/core/genbank_writer.dart';
import 'package:splace/src/core/redact.dart';
import 'package:splace/src/core/tool_commands.dart';
import 'package:splace/src/services/ncbi.dart';
import 'package:splace/src/services/process_runner.dart';
import 'package:splace/src/state/project_controller.dart';

/// Fixes of the project review: secrets out of the log, project format
/// version, network deadlines/retries/cancel, searches cut at the limit,
/// circular ranges, cmd expansion, per-record settings, seeds, cache.
void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('splace_hardening_'));
  tearDown(() => tmp.deleteSync(recursive: true));

  test('API keys never reach the log', () {
    const key = '0123456789abcdef0123456789abcdef0123';
    final uri = Uri.parse('https://eutils.ncbi.nlm.nih.gov/entrez/eutils/esearch.fcgi?db=nucleotide&api_key=$key&tool=splace');
    expect(redactUri(uri).toString(), isNot(contains(key)));
    expect(redactUri(uri).queryParameters['db'], 'nucleotide');
    final error = HttpException('NCBI 400: API key invalid', uri: redactUri(uri));
    expect('$error', isNot(contains(key)));
    expect(redactSecrets('failed: HttpException: HTTP 400, uri = $uri'), allOf(isNot(contains(key)), contains('api_key=***')));
    final c = ProjectController(autoDetectTools: false);
    addTearDown(c.dispose);
    c.log('Searching NCBI failed: HttpException: HTTP 400, uri = $uri', error: true);
    expect(c.logs.last.message, isNot(contains(key)));
  });

  test('projects of a newer format are refused; the current one is 2', () async {
    final file = p.join(tmp.path, 'future.splc');
    File(file).writeAsBytesSync(ZipEncoder().encode(Archive()
      ..addFile(ArchiveFile.string('project.json', jsonEncode({'format': 'splace-project', 'version': 3})))
      ..addFile(ArchiveFile.string('state.json', '{}'))));
    final c = ProjectController(autoDetectTools: false);
    addTearDown(c.dispose);
    expect(await c.openProject(file, into: p.join(tmp.path, 'x')), isFalse);
    expect(c.logs.any((e) => e.error && e.message.contains('newer SPLACE')), isTrue);
    c.workDir = p.join(tmp.path, 'w');
    expect(c.projectParameters('test')['version'], 2);
  });

  group('NCBI requests', () {
    late HttpServer server;
    var calls = 0;
    late Future<void> Function(HttpRequest) handler;
    setUp(() async {
      calls = 0;
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((r) async {
        calls++;
        await handler(r);
      });
    });
    tearDown(() => server.close(force: true));
    NcbiClient client({Duration timeout = const Duration(seconds: 5)}) => NcbiClient(
          cacheDir: p.join(tmp.path, 'cache'),
          eutils: 'http://127.0.0.1:${server.port}',
          requestTimeout: timeout,
          retryBase: const Duration(milliseconds: 10),
        );
    String esearch(List<String> ids, int count) => jsonEncode({
          'esearchresult': {'count': '$count', 'idlist': ids},
        });

    test('a dropped connection is tried again', () async {
      handler = (r) async {
        if (calls == 1) {
          // Drops the connection without an answer.
          final s = await r.response.detachSocket(writeHeaders: false);
          s.destroy();
          return;
        }
        r.response.write(esearch(['1', '2'], 2));
        await r.response.close();
      };
      final got = await client().searchTermCounted('x');
      expect(got.ids, ['1', '2']);
      expect(calls, 2);
    });

    test('a search cut at the limit says how many records NCBI has', () async {
      handler = (r) async {
        r.response.write(esearch(['1', '2', '3'], 25000));
        await r.response.close();
      };
      final got = await client().searchTermCounted('x', retmax: 3);
      expect(got.ids, hasLength(3));
      expect(got.count, 25000);
    });

    test('no answer: a deadline, then a clear error', () async {
      handler = (r) async {}; // never answers
      final watch = Stopwatch()..start();
      await expectLater(client(timeout: const Duration(milliseconds: 200)).searchTermCounted('x'),
          throwsA(isA<HttpException>().having((e) => e.message, 'message', contains('no answer'))));
      expect(watch.elapsed, lessThan(const Duration(seconds: 8)));
    });

    test('cancel stops a request that is waiting', () async {
      handler = (r) async {}; // never answers
      final cancel = CancelToken();
      final watch = Stopwatch()..start();
      Timer(const Duration(milliseconds: 300), cancel.cancel);
      await expectLater(client(timeout: const Duration(minutes: 5)).summaries(['1'], cancel: cancel), throwsA(isA<CancelledException>()));
      expect(watch.elapsed, lessThan(const Duration(seconds: 3)));
    });
  });

  test('a range across the origin of a circular genome is counted', () {
    expect(locationLength('16500..20', 16569), 70 + 20);
    expect(locationLength('16500..20'), 0, reason: 'without the genome length it cannot be counted');
    expect(locationLength('complement(16500..20)', 16569), 90);
    expect(extractLocation('ACGTACGTAC', '9..2'), 'ACAC');
    expect(locationLength('9..2', 10), 4);
  });

  test('cmd would change %NAME% of a defined variable', () {
    final env = {'Path': r'C:\Windows', 'TEMP': r'C:\Temp'};
    expect(cmdExpandedArgs([r'C:\data\100%PATH%\a.fa', r'C:\data\100%\a.fa', r'C:\x\%NOTSET%\a.fa', '%temp%'], env), [r'C:\data\100%PATH%\a.fa', '%temp%']);
  });

  test('removing a record drops what was kept for it', () async {
    final c = ProjectController(autoDetectTools: false)..workDir = p.join(tmp.path, 'project');
    addTearDown(c.dispose);
    GbRecord rec(String acc) => GbRecord(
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
    final paths = [
      for (final r in [rec('MN000001.1'), rec('MN000002.1')]) (File(p.join(tmp.path, '${r.accession}.gb'))..writeAsStringSync(writeGenBank(r))).path,
    ];
    await c.addGenBankFiles(paths);
    final gone = c.records.firstWhere((r) => r.accession == 'MN000001.1');
    c.manualSpecimens['MN000001.1'] = '~link:MN000001.1';
    c.manualSpecimens['MN000002.1'] = '~link:MN000001.1';
    c.featureOverrides['MN000001.1#1'] = '';
    c.duplicateChoices['MN000001.1::COI'] = 0;
    c.removeRecord(gone);
    expect(c.manualSpecimens.keys, ['MN000002.1']);
    expect(c.featureOverrides, isEmpty);
    expect(c.duplicateChoices, isEmpty);
  });

  test('IQ-TREE runs with a fixed seed by default', () {
    final args = const IqtreeOptions().args(alignment: 'm.phy', prefix: 'run');
    final i = args.indexOf('--seed');
    expect(i, greaterThanOrEqualTo(0));
    expect(args[i + 1], '12345');
  });

  test('the GenBank cache drops expired records and can be emptied', () async {
    final dir = Directory(p.join(tmp.path, 'genbank'))..createSync();
    final old = File(p.join(dir.path, 'OLD1.gb'))..writeAsStringSync('LOCUS x\n//\n');
    old.setLastModifiedSync(DateTime.now().subtract(const Duration(days: 10)));
    File(p.join(dir.path, 'NEW1.gb')).writeAsStringSync('LOCUS y\n//\n');
    expect((await NcbiClient.cacheUsage(dir.path)).files, 2);
    expect(await NcbiClient.pruneCache(dir.path), 1);
    expect(old.existsSync(), isFalse);
    expect(await NcbiClient.pruneCache(dir.path, all: true), 1);
    expect((await NcbiClient.cacheUsage(dir.path)).files, 0);
  });
}
