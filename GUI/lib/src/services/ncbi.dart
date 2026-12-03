import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:path/path.dart' as p;

import '../core/genbank.dart';
import '../core/redact.dart';
import '../core/specimens.dart';
import '../core/taxonomy_sources.dart';
import 'process_runner.dart' show CancelToken;
import 'resource_monitor.dart';

const ncbiExampleAccessions =
    'NC_024026.1, KJ184305.1, NC_024184.1, KJ556976.1, OP056886.1, PV818392.1, PX528615.1, NC_022707.1, KF356397.1, KJ642220.1, NC_057648.1, NC_082556.1, NC_023954.1';

bool looksLikeNcbiApiKey(String? v) => v != null && RegExp(r'^[A-Za-z0-9_-]{20,}$').hasMatch(v.trim());

enum Organelle { mitochondrion, chloroplast }

class GenomeSearch {
  const GenomeSearch({required this.taxon, this.organelle = Organelle.mitochondrion, this.completeOnly = false, this.refseqOnly = false, this.synonyms = const []});
  final String taxon;

  /// Other names of the species (GBIF), searched together with [taxon].
  final List<String> synonyms;
  final Organelle organelle;
  final bool completeOnly;
  final bool refseqOnly;

  /// Entrez query, identical to the HTML app's query preview.
  String get term {
    final scopes = completeOnly ? ['complete genome'] : ['complete genome', 'partial genome'];
    return [
      organismQuery(taxon, synonyms),
      scopes.length == 1 ? '"${scopes.first}"[Title]' : '(${scopes.map((s) => '"$s"[Title]').join(' OR ')})',
      organelle == Organelle.chloroplast
          ? '(chloroplast[Title] OR plastid[Title] OR chloroplast[Filter])'
          : '(mitochondrion[Title] OR mitochondrial[Title] OR mitochondrion[Filter])',
      'biomol_genomic[PROP]',
      if (refseqOnly) 'srcdb_refseq[PROP]',
    ].join(' AND ');
  }
}

enum GenomeClass { complete, partial, mixed, unknown }

/// One NCBI hit shown in the "Review genomes before importing" dialog.
class GenomeCandidate {
  GenomeCandidate({required this.id, required this.accession, required this.title, required this.species, required this.description, this.filedAs})
      : classification = _classify(title),
        unverified = RegExp(r'\bunverified\b', caseSensitive: false).hasMatch(title);

  final String id;
  final String accession;
  final String title;
  /// The current NCBI name (esummary `organism`, the ORGANISM of the
  /// record once imported).
  final String species;

  /// The name in the title when it differs from [species]: the title keeps
  /// the name of the submission (e.g. Bufo marinus) and NCBI never updates
  /// it, while the organism follows the taxonomy (Rhinella marina).
  final String? filedAs;
  final String description;
  final GenomeClass classification;
  final bool unverified;
  bool selected = true;

  /// Sequence length (esummary `slen`).
  int? length;

  /// Marker searches: the markers whose query found this record.
  final Set<String> markers = {};

  /// Where the record was found: NCBI, BOLD or both (a BOLD record mirrored
  /// in GenBank).
  final Set<String> sources = {'NCBI'};

  /// A record found only in BOLD, ready to import (no NCBI download).
  GbRecord? boldRecord;

  /// Option 1c: the record read from a GenBank file, reviewed before it is
  /// added (no download).
  GbRecord? fileRecord;

  /// BOLD details shown in the review: process id, country, BIN and the
  /// GenBank accession of the same sequence.
  String? boldId, country, bin, genbank;

  /// Voucher, sample code and haplotype (esummary `subtype`/`subname`, or
  /// BOLD's sample id): what links records of one specimen.
  SpecimenIds ids = const SpecimenIds();

  static GenomeClass _classify(String title) {
    final t = title.toLowerCase();
    final complete = t.contains('complete');
    final partial = t.contains('partial') || t.contains('incomplete');
    if (complete && partial) return GenomeClass.mixed;
    if (complete) return GenomeClass.complete;
    if (partial) return GenomeClass.partial;
    return GenomeClass.unknown;
  }

  factory GenomeCandidate.fromSummary(String id, Map<String, dynamic> s) {
    final title = (s['title'] as String?) ?? '';
    final accession = (s['accessionversion'] as String?) ?? (s['caption'] as String?) ?? id;
    final inTitle = _speciesFromTitle(title);
    final organism = ((s['organism'] as String?) ?? '').trim();
    final species = organism.isNotEmpty ? organism : inTitle;
    var description = _cleanDescription(title, accession, inTitle);
    // The description starts with the current name, not the old one.
    if (inTitle.isNotEmpty && species != inTitle && description.startsWith(inTitle)) {
      description = '$species${description.substring(inTitle.length)}';
    }
    return GenomeCandidate(
      id: id,
      accession: accession,
      title: title,
      species: species,
      description: description,
      filedAs: inTitle.isNotEmpty && inTitle.toLowerCase() != species.toLowerCase() ? inTitle : null,
    )
      ..length = s['slen'] is int ? s['slen'] as int : int.tryParse('${s['slen'] ?? ''}')
      ..ids = SpecimenIds.fromSummary(s['subtype'] as String?, s['subname'] as String?)
      ..country = _summaryField(s, const ['geo_loc_name', 'country']);
  }

  /// A record of a GenBank file (option 1c), shown in the review as the
  /// NCBI summaries are.
  factory GenomeCandidate.fromRecord(GbRecord r) {
    final accession = r.accession.trim().isEmpty ? (r.fileName ?? '?') : r.accession.trim();
    final title = r.definition.trim().isEmpty ? '${r.organism} $accession' : r.definition.trim();
    final inTitle = _speciesFromTitle(title);
    final species = r.organism.trim().isNotEmpty ? r.organism.trim() : inTitle;
    var description = _cleanDescription(title, accession, inTitle);
    if (inTitle.isNotEmpty && species != inTitle && description.startsWith(inTitle)) {
      description = '$species${description.substring(inTitle.length)}';
    }
    return GenomeCandidate(
      id: accession,
      accession: accession,
      title: title,
      species: species,
      description: description,
      filedAs: inTitle.isNotEmpty && inTitle.toLowerCase() != species.toLowerCase() ? inTitle : null,
    )
      ..length = r.sequence.isEmpty ? null : r.sequence.length
      ..ids = SpecimenIds.fromRecord(r)
      ..sources.clear()
      ..sources.add(r.fileName ?? 'GenBank')
      ..fileRecord = r;
  }

  /// A source qualifier from esummary `subtype`/`subname` ("Honduras:
  /// Gracias a Dios" for country).
  static String? _summaryField(Map<String, dynamic> s, List<String> keys) {
    final names = '${s['subtype'] ?? ''}'.split('|');
    final values = '${s['subname'] ?? ''}'.split('|');
    for (final k in keys) {
      final i = names.indexOf(k);
      if (i >= 0 && i < values.length && values[i].trim().isNotEmpty) return values[i].trim();
    }
    return null;
  }

  bool matches(String query) {
    final q = _fold(query);
    return q.isEmpty ||
        _fold('$accession $id $species ${filedAs ?? ''} $description $title ${sources.join(' ')} ${country ?? ''} ${bin ?? ''} ${ids.describe()}').contains(q);
  }
}

String _fold(String s) => foldForSearch(s).trim();

/// Lower case without accents, one character per character, so match
/// positions in the folded text are positions in the original.
String foldForSearch(String s) => s
    .toLowerCase()
    .replaceAll(RegExp('[áàâãä]'), 'a')
    .replaceAll(RegExp('[éèêë]'), 'e')
    .replaceAll(RegExp('[íìîï]'), 'i')
    .replaceAll(RegExp('[óòôõö]'), 'o')
    .replaceAll(RegExp('[úùûü]'), 'u')
    .replaceAll('ç', 'c');

String _speciesFromTitle(String title) {
  final clean = title
      .replaceFirst(RegExp(r'\b(?:complete|partial|incomplete|unverified)\b.*$', caseSensitive: false), '')
      .replaceFirst(RegExp(r'\b(?:mitochondrion|mitochondrial|chloroplast|plastid)\b.*$', caseSensitive: false), '')
      .trim();
  final m = RegExp(r'^([A-Z][a-zA-Z.-]+\s+(?:cf\.\s+|aff\.\s+|sp\.\s+)?[a-z][a-zA-Z.-]+)').firstMatch(clean);
  return m?.group(1)?.replaceAll(RegExp(r'\s+'), ' ').trim() ?? '';
}

String _cleanDescription(String title, String accession, String species) {
  var d = title;
  for (final v in {accession, accession.replaceFirst(RegExp(r'\.\d+$'), '')}) {
    if (v.isNotEmpty) d = d.replaceAll(RegExp('\\b${RegExp.escape(v)}\\b'), '');
  }
  d = d
      .replaceAll(RegExp(r'\b(voucher|isolate|strain|specimen)\s+[^,;:]+', caseSensitive: false), '')
      .replaceAll(RegExp(r'\s{2,}'), ' ')
      .replaceAllMapped(RegExp(r'\s+([,;:])'), (m) => m.group(1)!)
      .replaceAll(RegExp(r'^[,;:\s]+|[,;:\s]+$'), '')
      .trim();
  if (species.isNotEmpty && !d.toLowerCase().startsWith(species.toLowerCase())) d = '$species $d'.trim();
  return d.isEmpty ? (species.isEmpty ? '-' : species) : d;
}

/// NCBI E-utilities (esearch, esummary, efetch) and the GBIF species API,
/// with an on-disk GenBank cache (7 days) and the NCBI request rate
/// (3 requests/s, 10 with an API key).
class NcbiClient {
  NcbiClient({
    required this.cacheDir,
    this.apiKey,
    String? eutils,
    this.requestTimeout = const Duration(minutes: 2),
    this.retryBase = const Duration(milliseconds: 800),
  }) : _eutils = eutils ?? 'https://eutils.ncbi.nlm.nih.gov/entrez/eutils';

  /// Wait before the first new attempt; each next one waits one more.
  final Duration retryBase;

  final String _eutils;
  static const cacheTtl = Duration(days: 7);

  final String cacheDir;
  String? apiKey;

  /// Longest wait for each part of an answer (connection, headers, body):
  /// a stalled connection is dropped and tried again instead of hanging.
  final Duration requestTimeout;
  final _http = HttpClient()
    ..userAgent = 'SPLACE/4 (https://github.com/itvgenomics/splace)'
    ..connectionTimeout = const Duration(seconds: 30)
    ..idleTimeout = const Duration(seconds: 15);
  DateTime _last = DateTime.fromMillisecondsSinceEpoch(0);

  bool get hasKey => looksLikeNcbiApiKey(apiKey);
  Duration get _gap => requestGap(withKey: hasKey);

  /// NCBI's limit: 3 requests/s without a key, 10 with one.
  static int rateLimit({required bool withKey}) => withKey ? 10 : 3;

  /// Minimum time between two request starts, a little under [rateLimit]
  /// so network jitter does not push NCBI's count over it (at 350 ms NCBI
  /// still answered some requests with 429 in Nov 2026 tests).
  static Duration requestGap({required bool withKey}) => Duration(milliseconds: withKey ? 120 : 400);

  /// GenBank records per efetch request.
  static int fetchBatch({required bool withKey}) => withKey ? 10 : 5;

  /// efetch requests running at the same time. Starts are still spaced by
  /// [requestGap], so the rate never passes [rateLimit]; running several
  /// at once is what lets SPLACE reach it, since one response takes ~1 s.
  static int maxInFlight({required bool withKey}) => withKey ? 12 : 4;

  /// Average time between two efetch requests in a long download,
  /// occasional 429 retries included, and the time of the first response.
  /// Measured on Nov 8 2026 with Testudines mitogenomes (about 75 kB of
  /// GenBank text each, empty cache):
  ///
  /// | records | with a key (10/request) | without (5/request) |
  /// |---------|-------------------------|---------------------|
  /// | 50      | 1.6 s (5 requests)      | 5.5 s (10 + 2 retries) |
  /// | 200     | 4.4 s (20)              | 16.9 s (40)         |
  /// | 700     | 10.1 s (70 + 2 retries) | 64.6 s (140 + 20 retries) |
  static int _perRequestMs({required bool withKey}) => withKey ? 140 : 450;
  static const _firstResponseMs = 1200;

  /// Rough time to download [records] GenBank records that are not in the
  /// cache: requests are paced by the rate limit, so the time grows with
  /// the number of requests.
  static Duration estimateFetch(int records, {required bool withKey}) {
    final requests = (records / fetchBatch(withKey: withKey)).ceil();
    if (requests == 0) return Duration.zero;
    return Duration(milliseconds: requests * _perRequestMs(withKey: withKey) + _firstResponseMs);
  }

  /// Requests sent so far and HTTP codes that were retried (to check the
  /// rate).
  int requestCount = 0;
  final retries = <int>[];
  Future<void> _gate = Future.value();

  /// Waits for this request's turn: starts are queued and spaced by the
  /// gap, also when several requests run concurrently.
  Future<void> _throttle() {
    final turn = _gate.then((_) async {
      final wait = _last.add(_gap).difference(DateTime.now());
      if (!wait.isNegative) await Future<void>.delayed(wait);
      _last = DateTime.now();
      requestCount++;
    });
    _gate = turn;
    return turn;
  }

  Uri _uri(String tool, Map<String, String> params) =>
      Uri.parse('$_eutils/$tool.fcgi').replace(queryParameters: {...params, if (hasKey) 'api_key': apiKey!.trim(), 'tool': 'splace'});

  /// One HTTP request with a deadline for each part of the answer. A
  /// cancelled [cancel] aborts it at once, even while it waits.
  Future<({int status, String body})> _send(Uri uri, {bool post = false, CancelToken? cancel, Map<String, String> headers = const {}}) async {
    if (cancel?.isCancelled ?? false) throw const CancelledException();
    HttpClientRequest? req;
    final stop = cancel?.onCancel(() => req?.abort(const CancelledException()));
    try {
      final r = await (post ? _http.postUrl(uri.replace(query: '')) : _http.getUrl(uri)).timeout(requestTimeout);
      req = r;
      if (cancel?.isCancelled ?? false) {
        r.abort(const CancelledException());
        throw const CancelledException();
      }
      headers.forEach(r.headers.set);
      if (post) {
        r.headers.contentType = ContentType('application', 'x-www-form-urlencoded', charset: 'utf-8');
        r.write(uri.query);
      }
      final res = await r.close().timeout(requestTimeout);
      final body = await res.transform(utf8.decoder).join().timeout(requestTimeout);
      NetMeter.add(received: body.length, sent: uri.toString().length);
      return (status: res.statusCode, body: body);
    } catch (e) {
      if (cancel?.isCancelled ?? false) throw const CancelledException();
      rethrow;
    } finally {
      stop?.call();
    }
  }

  /// A dropped or stalled connection: worth trying again.
  static bool transientError(Object e) =>
      e is SocketException || e is TimeoutException || e is HandshakeException || e is TlsException || e is HttpException;

  /// [request] again after a network error or HTTP 429/5xx, waiting a
  /// little longer each time ([attempts] in all); the final error names
  /// the request without its API key.
  Future<String> _withRetries(Uri uri, Future<({int status, String body})> Function() request,
      {CancelToken? cancel, int attempts = 5, String service = 'HTTP', bool throttled = false}) async {
    for (var attempt = 0;; attempt++) {
      if (cancel?.isCancelled ?? false) throw const CancelledException();
      if (throttled) await _throttle();
      final ({int status, String body}) res;
      try {
        res = await request();
      } on CancelledException {
        rethrow;
      } catch (e) {
        if (transientError(e) && attempt < attempts - 1) {
          retries.add(0);
          await Future<void>.delayed(retryBase * (attempt + 1));
          continue;
        }
        // Without the API key: the message goes to the log, saved in projects.
        throw HttpException('$service: ${e is TimeoutException ? 'no answer in ${requestTimeout.inSeconds} s' : e} (after ${attempt + 1} attempt(s))',
            uri: redactUri(uri));
      }
      if (res.status == 200) return res.body;
      // 429: too many requests; retry with backoff.
      if ((res.status == 429 || res.status >= 500) && attempt < attempts - 1) {
        retries.add(res.status);
        // Too many requests: hold the whole queue for a second, not only
        // this request, so the others do not hit the limit too.
        if (throttled && res.status == 429) _last = DateTime.now().add(const Duration(seconds: 1));
        await Future<void>.delayed(retryBase * (attempt + 1));
        continue;
      }
      final body = res.body;
      throw HttpException('$service ${res.status}: ${body.length > 200 ? body.substring(0, 200) : body}', uri: redactUri(uri));
    }
  }

  /// [post] sends the parameters in the body (long queries, such as the
  /// marker searches with every SynGenes synonym, are too long for a URL).
  Future<String> _get(Uri uri, {CancelToken? cancel, bool post = false}) =>
      _withRetries(uri, () => _send(uri, post: post, cancel: cancel), cancel: cancel, service: 'NCBI', throttled: true);

  /// GBIF and SALVE answers (JSON), with the same deadlines and retries.
  Future<String> _getJsonText(Uri uri, {CancelToken? cancel, required String service}) =>
      _withRetries(uri, () => _send(uri, cancel: cancel, headers: const {HttpHeaders.acceptHeader: 'application/json'}),
          cancel: cancel, service: service, attempts: 4);

  /// E-utilities JSON sometimes carries raw tabs/newlines inside strings
  /// (error messages), which strict JSON parsers reject.
  static Map<String, dynamic> _json(String body) =>
      jsonDecode(body.replaceAll(RegExp(r'[\x00-\x1F]'), ' ')) as Map<String, dynamic>;

  /// Ids of every genome matching [s] (esearch returns up to 10,000 per
  /// request; larger searches are paged): no cap, a broad taxon (Chordata)
  /// gets all its genomes.
  Future<({List<String> ids, int count})> searchGenomes(GenomeSearch s,
          {int retmax = 1 << 30, CancelToken? cancel, void Function(int done, int total)? onPage}) =>
      searchTermCounted(s.term, retmax: retmax, cancel: cancel, onPage: onPage);

  /// Ids of the nucleotide records matching an Entrez [term].
  Future<List<String>> searchTerm(String term, {int retmax = 100000, CancelToken? cancel}) async =>
      (await searchTermCounted(term, retmax: retmax, cancel: cancel)).ids;

  /// The ids (at most [retmax]) and how many records match in all: more
  /// than the ids when the search was cut at [retmax].
  Future<({List<String> ids, int count})> searchTermCounted(String term,
      {int retmax = 100000, CancelToken? cancel, void Function(int done, int total)? onPage}) async {
    final ids = <String>[];
    var count = 0;
    while (ids.length < retmax) {
      if (cancel?.isCancelled ?? false) break;
      final page = await _searchPage(term, retstart: ids.length, retmax: math.min(10000, retmax - ids.length), cancel: cancel);
      ids.addAll(page.ids);
      count = math.max(count, page.count);
      onPage?.call(ids.length, math.min(count, retmax));
      if (page.ids.isEmpty || ids.length >= page.count) break;
    }
    return (ids: ids, count: math.max(count, ids.length));
  }

  Future<({List<String> ids, int count})> _searchPage(String term, {required int retstart, required int retmax, CancelToken? cancel}) async {
    for (var attempt = 0;; attempt++) {
      final body = await _get(_uri('esearch', {'db': 'nucleotide', 'retmode': 'json', 'retstart': '$retstart', 'retmax': '$retmax', 'term': term}),
          cancel: cancel, post: true);
      final result = _json(body)['esearchresult'] as Map<String, dynamic>?;
      final error = result?['ERROR'];
      if (error != null) {
        // "Search Backend failed" is transient on NCBI's side.
        if (attempt < 3) {
          await Future<void>.delayed(Duration(seconds: 1 + attempt));
          continue;
        }
        throw HttpException('NCBI search failed: $error');
      }
      final ids = ((result?['idlist'] as List?) ?? const []).cast<String>();
      return (ids: ids, count: int.tryParse('${result?['count'] ?? ''}') ?? ids.length);
    }
  }

  Future<List<GenomeCandidate>> summaries(List<String> ids, {void Function(int done, int total)? onProgress, CancelToken? cancel}) async {
    final out = <GenomeCandidate>[];
    final chunks = (ids.length / 200).ceil();
    for (var i = 0; i < ids.length; i += 200) {
      onProgress?.call(i ~/ 200, chunks);
      final chunk = ids.sublist(i, (i + 200).clamp(0, ids.length));
      final body = await _get(_uri('esummary', {'db': 'nucleotide', 'retmode': 'json', 'id': chunk.join(',')}), cancel: cancel);
      final result = (_json(body)['result'] as Map<String, dynamic>?) ?? const {};
      for (final id in chunk) {
        final s = result[id];
        if (s is Map<String, dynamic>) out.add(GenomeCandidate.fromSummary(id, s));
      }
    }
    return out;
  }

  /// Summaries of accession numbers (option 1b, reviewed before the
  /// download): NCBI answers with its own ids, so the records are read from
  /// the `uids` of each answer; accessions NCBI does not know are missing.
  Future<List<GenomeCandidate>> accessionSummaries(List<String> accessions, {void Function(int done, int total)? onProgress, CancelToken? cancel}) async {
    final out = <GenomeCandidate>[];
    final seen = <String>{};
    final chunks = (accessions.length / 200).ceil();
    for (var i = 0; i < accessions.length; i += 200) {
      onProgress?.call(i ~/ 200, chunks);
      final chunk = accessions.sublist(i, (i + 200).clamp(0, accessions.length));
      final body = await _get(_uri('esummary', {'db': 'nucleotide', 'retmode': 'json', 'id': chunk.join(',')}), cancel: cancel);
      final result = (_json(body)['result'] as Map<String, dynamic>?) ?? const {};
      for (final uid in ((result['uids'] as List?) ?? const []).map((e) => '$e')) {
        final s = result[uid];
        if (s is Map<String, dynamic> && s['error'] == null && seen.add(uid)) out.add(GenomeCandidate.fromSummary(uid, s));
      }
    }
    onProgress?.call(chunks, chunks);
    return out;
  }

  File _cacheFile(String id) => File(p.join(cacheDir, '${id.replaceAll(RegExp(r'[^A-Za-z0-9_.-]'), '_')}.gb'));

  /// The cached text of each id still within [cacheTtl], read off the UI
  /// isolate (hundreds of small files).
  /// Cached records read and parsed per step.
  static const _cacheChunk = 250;

  Future<Map<String, String>> _cachedMany(List<String> ids) {
    final files = {for (final id in ids) id: _cacheFile(id).path};
    const ttl = cacheTtl;
    return Isolate.run(() {
      final now = DateTime.now();
      return {
        for (final e in files.entries)
          if (File(e.value) case final f when f.existsSync() && now.difference(f.lastModifiedSync()) <= ttl) e.key: f.readAsStringSync(),
      };
    });
  }

  /// Files and bytes in the cache folder [dir].
  static Future<({int files, int bytes})> cacheUsage(String dir) => Isolate.run(() {
        final d = Directory(dir);
        if (!d.existsSync()) return (files: 0, bytes: 0);
        var files = 0, bytes = 0;
        for (final f in d.listSync().whereType<File>()) {
          files++;
          bytes += f.lengthSync();
        }
        return (files: files, bytes: bytes);
      });

  /// Deletes the expired records of the cache folder [dir] (every record
  /// with [all]); returns how many.
  static Future<int> pruneCache(String dir, {bool all = false}) {
    const ttl = cacheTtl;
    return Isolate.run(() {
      final d = Directory(dir);
      if (!d.existsSync()) return 0;
      final now = DateTime.now();
      var n = 0;
      for (final f in d.listSync().whereType<File>()) {
        if (!all && (p.extension(f.path) != '.gb' || now.difference(f.lastModifiedSync()) <= ttl)) continue;
        try {
          f.deleteSync();
          n++;
        } on FileSystemException {
          // In use or gone: the next clean-up gets it.
        }
      }
      return n;
    });
  }

  /// Downloads GenBank records (accessions or UIDs) in batches, reporting
  /// progress per record. Failed ids are returned in `failed`.
  Future<({List<GbRecord> records, List<String> failed})> fetchGenBank(
    List<String> ids, {
    CancelToken? cancel,
    void Function(int done, int total, String current)? onProgress,
    void Function(GbRecord record)? onRecord,
    void Function(String message)? log,
  }) async {
    final records = <GbRecord>[];
    final failed = <String>[];
    var done = 0;
    final pending = <String>[];
    // Cached records are read and parsed a few hundred at a time (never
    // thousands of files and one huge text at once), so the window keeps
    // answering and the memory stays low.
    var fromCache = 0;
    for (var i = 0; i < ids.length; i += _cacheChunk) {
      if (cancel?.isCancelled ?? false) return (records: records, failed: failed);
      final chunk = ids.sublist(i, math.min(i + _cacheChunk, ids.length));
      final cached = await _cachedMany(chunk);
      final texts = <String>[];
      for (final id in chunk) {
        final text = cached[id];
        if (text != null) {
          texts.add(text);
        } else {
          pending.add(id);
        }
      }
      if (texts.isEmpty) continue;
      final parsed = await _parseInIsolate(texts.join('\n'));
      records.addAll(parsed);
      parsed.forEach(onRecord ?? (_) {});
      done += texts.length;
      fromCache += texts.length;
      onProgress?.call(done, ids.length, parsed.isEmpty ? '' : parsed.last.accession);
    }
    if (fromCache > 0) log?.call('$fromCache record(s) loaded from the local cache');
    final batch = fetchBatch(withKey: hasKey);
    Directory(cacheDir).createSync(recursive: true);
    final chunks = [for (var i = 0; i < pending.length; i += batch) pending.sublist(i, (i + batch).clamp(0, pending.length))];

    Future<void> fetchChunk(List<String> chunk) async {
      try {
        final text = await _get(_uri('efetch', {'db': 'nucleotide', 'id': chunk.join(','), 'rettype': 'gb', 'retmode': 'text'}), cancel: cancel);
        final parsed = await _parseInIsolate(text);
        // Cache per record, under both the requested id and the accession.
        final raws = text.split(RegExp(r'^//\s*$', multiLine: true));
        for (var k = 0; k < parsed.length; k++) {
          final raw = k < raws.length ? '${raws[k].trim()}\n//\n' : null;
          if (raw == null) continue;
          await _cacheFile(parsed[k].accession).writeAsString(raw);
          if (k < chunk.length && parsed.length == chunk.length) await _cacheFile(chunk[k]).writeAsString(raw);
        }
        records.addAll(parsed);
        if (parsed.length < chunk.length) {
          final got = parsed.map((r) => r.accession.split('.').first).toSet();
          failed.addAll(chunk.where((c) => !got.contains(c.split('.').first) && !RegExp(r'^\d+$').hasMatch(c)));
        }
        for (final r in parsed) {
          onRecord?.call(r);
          log?.call('Fetched ${r.organism} (${r.accession})');
        }
      } on CancelledException {
        return;
      } catch (e) {
        log?.call('Failed to fetch ${chunk.join(', ')}: $e');
        failed.addAll(chunk);
      }
      done += chunk.length;
      onProgress?.call(done.clamp(0, ids.length), ids.length, chunk.last);
    }

    // A small pool of workers takes the batches in order; the throttle
    // spaces their requests.
    var next = 0;
    Future<void> worker() async {
      while (next < chunks.length && !(cancel?.isCancelled ?? false)) {
        await fetchChunk(chunks[next++]);
      }
    }

    await Future.wait([for (var w = 0; w < math.min(maxInFlight(withKey: hasKey), chunks.length); w++) worker()]);
    return (records: records, failed: failed);
  }

  /// NCBI Taxonomy id of a scientific name (records without
  /// `/db_xref="taxon:…"`).
  Future<String?> ncbiTaxId(String species) async {
    final body = await _get(_uri('esearch', {'db': 'taxonomy', 'retmode': 'json', 'term': '"${speciesKey(species)}"[Scientific Name]'}));
    final result = _json(body)['esearchresult'];
    final ids = result is Map ? (result['idlist'] as List?) ?? const [] : const [];
    return ids.isEmpty ? null : '${ids.first}';
  }

  /// Ranks of NCBI Taxonomy ids (batches of 100).
  Future<Map<String, TaxonInfo>> ncbiTaxonomy(List<String> taxIds) async {
    final out = <String, TaxonInfo>{};
    for (var i = 0; i < taxIds.length; i += 100) {
      final chunk = taxIds.sublist(i, (i + 100).clamp(0, taxIds.length));
      final xml = await _get(_uri('efetch', {'db': 'taxonomy', 'id': chunk.join(','), 'retmode': 'xml'}));
      out.addAll(parseNcbiTaxonomyXml(xml));
    }
    return out;
  }

  /// The accepted name of [species] in GBIF and its synonyms (species rank
  /// or below), accepted first; empty when GBIF does not know the name.
  Future<List<String>> gbifSynonyms(String species) async {
    Future<Map<String, dynamic>> get(Uri uri) async => jsonObject(await _getJsonText(uri, service: 'GBIF'), 'GBIF');

    final match = await get(Uri.parse('https://api.gbif.org/v1/species/match').replace(queryParameters: {'name': species}));
    final key = match['acceptedUsageKey'] ?? match['speciesKey'] ?? match['usageKey'];
    if (key == null || match['matchType'] == 'NONE') return const [];
    final syn = await get(Uri.parse('https://api.gbif.org/v1/species/$key/synonyms').replace(queryParameters: {'limit': '200'}));
    return gbifSynonymNames(match, jsonObjects(syn['results']));
  }

  /// The accepted species of [name] in the GBIF backbone (the name itself
  /// when accepted; Rhinella marina for Bufo marinus), or null when GBIF
  /// does not match it to a species with confidence.
  Future<String?> gbifAccepted(String name) async {
    final uri = Uri.parse('https://api.gbif.org/v1/species/match').replace(queryParameters: {'name': name});
    final m = jsonObject(await _getJsonText(uri, service: 'GBIF'), 'GBIF');
    final type = '${m['matchType'] ?? 'NONE'}';
    if (type == 'NONE' || type == 'HIGHERRANK' || ((m['confidence'] as num?) ?? 0) < 90) return null;
    if (!const {'SPECIES', 'SUBSPECIES', 'VARIETY', 'FORM'}.contains('${m['rank']}')) return null;
    return m['species'] as String?;
  }

  Future<TaxonInfo?> gbif(String species) async {
    final uri = Uri.parse('https://api.gbif.org/v1/species').replace(queryParameters: {'name': species});
    final results = jsonObjects(jsonObject(await _getJsonText(uri, service: 'GBIF'), 'GBIF')['results']);
    if (results.isEmpty) return null;
    final a = results.firstWhere((r) => r['taxonomicStatus'] == 'ACCEPTED', orElse: () => results.first);
    String s(String k) => (a[k] as String?) ?? '';
    return TaxonInfo(
        kingdom: s('kingdom'), phylum: s('phylum'), klass: s('class'), order: s('order'), family: s('family'), authorship: s('authorship'), source: 'GBIF');
  }

  static const _salveApi = 'https://salve.icmbio.gov.br/salve-api/public';

  Future<dynamic> _salveJson(String endpoint, Map<String, String> params, {CancelToken? cancel}) async {
    final uri = Uri.parse('$_salveApi/$endpoint').replace(queryParameters: params);
    return _json(await _getJsonText(uri, cancel: cancel, service: 'SALVE'))['data'];
  }

  /// ICMBio SALVE public API (salve.icmbio.gov.br/salve-api/public): the
  /// species sheet from `search`, then every section of the sheet from
  /// `fichaHtml` (see [salveSections]), together. Null when the species has no sheet: SALVE only
  /// assesses the Brazilian fauna.
  Future<TaxonInfo?> salve(String species, {CancelToken? cancel}) async {
    final key = speciesKey(species);
    if (key.length < 3) return null;
    final hits = await _salveJson('search', {'q': key, 'paginationPageSize': '50'}, cancel: cancel);
    if (hits is! List || hits.isEmpty) return null;
    final row = salvePickSheet(hits.whereType<Map<String, dynamic>>().toList(), key);
    if (row == null) return null;
    final id = (row['id_ficha_publicada'] ?? row['id_ficha']) as String?;
    Future<Map<String, dynamic>?> section(String name) async {
      if (id == null) return null;
      try {
        final d = await _salveJson('fichaHtml', {'idFicha': id, 'section': name}, cancel: cancel);
        return d is Map<String, dynamic> ? d : null;
      } on CancelledException {
        rethrow;
      } catch (_) {
        // The sheet is still useful without one of its sections.
        return null;
      }
    }

    // Every section of the sheet, together.
    final parts = await Future.wait(salveSections.map(section));
    return salveTaxonInfo(species, row, sections: {for (final (i, k) in salveSections.indexed) k: parts[i]});
  }

  void close() => _http.close(force: true);
}



/// Top level so the isolate closure never captures the client.
Future<List<GbRecord>> _parseInIsolate(String text) => Isolate.run(() => parseGenBankFile(text, source: 'ncbi'));

class CancelledException implements Exception {
  const CancelledException();
  @override
  String toString() => 'cancelled';
}

/// [body] as a JSON object; a clear error naming [service] otherwise (an
/// HTML error page, a changed API).
Map<String, dynamic> jsonObject(String body, String service) {
  final Object? decoded;
  try {
    decoded = jsonDecode(body);
  } on FormatException {
    throw FormatException('$service answered something that is not JSON: ${body.length > 120 ? '${body.substring(0, 120)}…' : body}');
  }
  if (decoded is Map<String, dynamic>) return decoded;
  throw FormatException('$service answered an unexpected JSON ${decoded.runtimeType}');
}

/// The objects of a JSON list (anything else is skipped).
List<Map<String, dynamic>> jsonObjects(Object? list) => [
      if (list is List)
        for (final o in list)
          if (o is Map<String, dynamic>) o,
    ];
