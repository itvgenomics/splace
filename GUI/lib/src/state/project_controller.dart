import 'dart:async';
import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:ui' show Locale;

import 'package:archive/archive_io.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show ThemeMode;
import 'package:path/path.dart' as p;

import '../core/alignment_tools.dart';
import '../core/bayes_dating.dart';
import '../core/bold.dart';
import '../core/bold_submission.dart';
import '../core/delimitation.dart';
import '../core/fasta.dart';
import '../core/gene_suggestions.dart';
import '../core/genbank.dart';
import '../core/genbank_markers.dart';
import '../core/genbank_writer.dart';
import '../core/marker_search.dart';
import '../core/genetic_code.dart';
import '../core/locus_organizer.dart';
import '../core/marker_diagnostics.dart';
import '../core/mafft_progress.dart';
import '../core/tree_progress.dart';
import '../core/redact.dart';
import 'ui_text.dart';
import '../core/saturation.dart';
import '../core/specimens.dart';
import '../core/supermatrix.dart';
import '../core/syngenes.dart';
import '../core/taxonomy_sources.dart';
import '../core/newick.dart';
import '../core/open_nomenclature.dart';
import '../core/outgroup.dart';
import '../core/pairwise.dart' show alignPair;
import '../core/phykit.dart';
import '../core/tool_commands.dart';
import '../core/xlsx.dart';
import '../services/bold_portal.dart';
import '../services/ncbi.dart';
import '../services/process_runner.dart';
import '../services/species_id.dart';
import '../services/tool_locator.dart';
import '../core/project_json.dart';

export 'ui_text.dart';

part 'project_file.dart';
part 'controller_load.dart';
part 'controller_fasta.dart';
part 'controller_markers.dart';
part 'controller_identification.dart';
part 'controller_specimens.dart';
part 'controller_alignment.dart';
part 'controller_trimming.dart';
part 'controller_saturation.dart';
part 'controller_matrix.dart';
part 'controller_trees.dart';
part 'controller_delimitation.dart';
part 'controller_bayes_dating.dart';

enum StepStatus { idle, running, done, error, skipped }

enum LogLevel { info, warn, error, success }

/// Step 5b "Sequence Type" of the HTML app.
enum SeqMode { nucleotide, aminoAcid, codon }

/// Trimming of DNA alignments: trimAl keeping whole codons (`-backtrans`),
/// ClipKIT keeping whole codons (`--codon`), trimAl column by column.
enum TrimTool { trimalCodon, clipkitCodon, trimalColumns }

class LogEntry {
  LogEntry(this.source, this.message, {this.level = LogLevel.info, DateTime? time}) : time = time ?? DateTime.now();
  final DateTime time;
  final String source;
  final String message;
  final LogLevel level;
  bool get error => level == LogLevel.error;
}

class LocusState {
  LocusState(this.name, this.raw, {this.sources = const {}});

  final String name;
  final List<SeqRecord> raw;

  /// CDS/rRNA/tRNA (GenBank feature types) and/or FASTA.
  final Set<String> sources;
  List<SeqRecord>? aligned;
  List<SeqRecord>? trimmed;

  /// Codon-aware mode: protein alignment and the validated CDS used for
  /// back-translation (header → CDS / genetic code).
  List<SeqRecord>? proteinAligned;
  Map<String, String> cds = const {};
  Map<String, int> codes = const {};
  bool coding = true;
  bool isProtein = false;

  /// GenBank records of this marker whose feature is partial (`<`/`>` in
  /// the location: fragments such as barcodes). Their saturation test is
  /// optional.
  int partial = 0;

  /// Most sequences are fragments: the saturation test is optional. A few
  /// partial genes in complete genomes do not count.
  bool get mostlyPartial => partial * 2 > raw.length;

  /// Frame of [aligned]; trimmed coding alignments are always frame 0.
  int frame = 0;

  /// Sequences of a coding DNA alignment with gaps that are not multiples
  /// of three (their codon positions are shifted from that gap on).
  List<String> frameShifted = const [];

  /// trimAl removed single columns of this coding DNA alignment, so the
  /// codon positions of [trimmed] are no longer known.
  bool trimmedFrameLost = false;

  /// Column of [aligned] that each column of [trimmed] comes from (trimAl;
  /// null for ClipKIT): the viewer and the saturation test refer to the
  /// MAFFT columns with it.
  List<int>? trimmedColumns;
  StepStatus alignStatus = StepStatus.idle;
  StepStatus trimStatus = StepStatus.idle;
  /// [message] for the interface, in the user's language.
  UiText? messageText;
  String? message;
  String? trimMethod;
  final List<String> pipeline = [];
  AlignmentStats? stats;
  SaturationReport? saturation;
  bool included = true;

  /// Best available alignment (trimmed > aligned) or null.
  List<SeqRecord>? get alignment => trimmed ?? aligned;

  /// Codon positions of [alignment] are known (coding DNA whose frame was
  /// not broken by trimming).
  bool get codonPositionsKnown => coding && !isProtein && !(trimmed != null && trimmedFrameLost);
  int get alignmentFrame => trimmed != null && coding ? 0 : frame;
}

/// A marker's alignment kept for re-runs, with the key of its input and
/// settings.
class _AlignSnapshot {
  _AlignSnapshot(LocusState l, this.key)
      : aligned = l.aligned!,
        proteinAligned = l.proteinAligned,
        cds = l.cds,
        codes = l.codes,
        isProtein = l.isProtein,
        coding = l.coding,
        frame = l.frame,
        frameShifted = l.frameShifted,
        pipeline = List.of(l.pipeline);
  final String key;
  final List<SeqRecord> aligned;
  final List<SeqRecord>? proteinAligned;
  final Map<String, String> cds;
  final Map<String, int> codes;
  final bool isProtein, coding;
  final int frame;
  final List<String> frameShifted;
  final List<String> pipeline;

  void restore(LocusState l) {
    l
      ..aligned = aligned
      ..proteinAligned = proteinAligned
      ..cds = cds
      ..codes = codes
      ..isProtein = isProtein
      ..coding = coding
      ..frame = frame
      ..frameShifted = frameShifted
      ..trimmedFrameLost = false
      ..trimmedColumns = null
      ..stats = alignmentStats(aligned)
      ..trimmed = null
      ..trimMethod = null
      ..trimStatus = StepStatus.idle
      ..saturation = null
      ..message = null
      ..alignStatus = StepStatus.done
      ..pipeline.clear()
      ..pipeline.addAll([...pipeline, 'cache']);
  }
}

/// The data a tree run used (the supermatrix and its options when it ran),
/// shown next to the run so runs with other data or parameters compare.
class RunData {
  const RunData({
    required this.taxa,
    required this.sites,
    required this.partitions,
    required this.loci,
    required this.dataType,
    required this.scheme,
    required this.trimmed,
    this.excluded = const {},
    this.perLocusExcluded = 0,
    this.outgroups = const [],
  });
  final int taxa, sites, partitions;
  final List<String> loci;
  final SeqDataType dataType;
  final PartitionScheme scheme;
  final bool trimmed;

  /// Codon positions left out (all coding markers), or how many markers
  /// have their own.
  final Set<int> excluded;
  final int perLocusExcluded;
  final List<String> outgroups;

  Map<String, dynamic> toJson() => {
        'taxa': taxa,
        'sites': sites,
        'partitions': partitions,
        'loci': loci,
        'dataType': dataType.name,
        'scheme': scheme.name,
        'trimmed': trimmed,
        'excluded': excluded.toList()..sort(),
        'perLocusExcluded': perLocusExcluded,
        'outgroups': outgroups,
      };

  static RunData fromJson(Map<String, dynamic> j) => RunData(
        taxa: (j['taxa'] as num?)?.toInt() ?? 0,
        sites: (j['sites'] as num?)?.toInt() ?? 0,
        partitions: (j['partitions'] as num?)?.toInt() ?? 0,
        loci: [for (final x in (j['loci'] as List? ?? const [])) '$x'],
        dataType: SeqDataType.values.asNameMap()[j['dataType']] ?? SeqDataType.dna,
        scheme: PartitionScheme.values.asNameMap()[j['scheme']] ?? PartitionScheme.none,
        trimmed: j['trimmed'] == true,
        excluded: {for (final x in (j['excluded'] as List? ?? const [])) (x as num).toInt()},
        perLocusExcluded: (j['perLocusExcluded'] as num?)?.toInt() ?? 0,
        outgroups: [for (final x in (j['outgroups'] as List? ?? const [])) '$x'],
      );
}

class TreeRun {
  TreeRun(this.engine, this.directory, {DateTime? started}) : started = started ?? DateTime.now();

  /// The data it used; null for runs saved before this was kept.
  RunData? data;

  /// MrBayes: how it ran (`mpi:<processes>`, `parallel:<runs>`, `single`).
  String? execution;
  final String engine;
  final String directory;
  final DateTime started;
  StepStatus status = StepStatus.running;
  String? treeFile;
  String? command;

  /// [command] with one option per line (for display).
  String? commandDisplay;
  final Map<String, String> outputs = {};
  final List<String> notes = [];

  /// Per-gene trees: gene → ok.
  final Map<String, bool> geneTrees = {};

  /// Settings of the run, for the methods text of "How to cite".
  IqtreeOptions? iqtree;
  RaxmlOptions? raxml;

  /// RAxML-NG: where the models came from ([fixedModel] when fixed).
  RaxmlModels models = RaxmlModels.moose;
  String? fixedModel;

  /// RAxML-NG: models chosen by MOOSE, one per partition.
  final List<String> mooseModels = [];

  /// Best model reported (IQ-TREE ModelFinder).
  String? bestModel;

  /// MrBayes: its settings and the convergence of the runs (`asdsf`,
  /// `maxPsrf`, `minEss`, `marginalLnL`).
  MrBayesOptions? mrbayes;
  final Map<String, double> stats = {};

  /// Why the run failed, and the last lines the program printed.
  String? error;
  final List<String> tail = [];

  void addTail(String line) {
    if (line.trim().isEmpty) return;
    tail.add(line.trimRight());
    if (tail.length > 40) tail.removeAt(0);
  }
}

/// One molecular dating: MCMCtree (PAML) or r8s on the tree of a run,
/// with the calibrations it used. Ages are in Ma.
class DatingRun {
  DatingRun({required this.program, required this.source, required this.directory, DateTime? started}) : started = started ?? DateTime.now();

  /// `MCMCtree` or `r8s`.
  final String program;

  /// The run whose tree was dated (ML tree, or MrBayes' consensus).
  final TreeRun source;
  final String directory;
  final DateTime started;
  StepStatus status = StepStatus.running;
  McmctreeOptions? mcmctree;
  R8sOptions? r8s;
  final List<Calibration> calibrations = [];

  /// Dated tree (Newick, branch lengths in Ma).
  String? chronogram;
  String? command;
  final Map<String, String> outputs = {};
  final List<String> notes = [];
  String? error;
  final List<String> tail = [];

  /// Root age (posterior mean for MCMCtree) and its 95% HPD interval.
  double? rootAge, rootLow, rootHigh;

  /// Prior mean of the rate (MCMCtree, per time unit) or the mean rate
  /// estimated by r8s (per Ma).
  double? rateMean;

  /// MCMCtree: smallest efficiency of the parameters.
  double? minEff;

  /// r8s: the smoothing used (PL), the cross-validation, whether the
  /// optimisation passed and the method the ages came from.
  double? smoothing;
  final List<R8sCvRow> cvRows = [];
  bool? r8sPassed;
  String? r8sMethod;

  String get time => started.toIso8601String().substring(11, 16);
  String get label => '$program · ${source.engine}';

  void addTail(String line) {
    if (line.trim().isEmpty) return;
    tail.add(line.trimRight());
    if (tail.length > 40) tail.removeAt(0);
  }
}

/// One species delimitation: PTP or mPTP (mPTP program) on the ML tree of a
/// tree run, or ASAP or ABGD on an alignment.
class DelimitationRun {
  DelimitationRun({required this.method, required this.source, required this.directory, this.run, this.tree, DateTime? started})
      : started = started ?? DateTime.now();
  final DelimMethod method;

  /// Tree run whose ML tree was read (PTP, mPTP).
  final TreeRun? run;

  /// The program of the tree (IQ-TREE, RAxML-NG) or the alignment (a
  /// marker or the supermatrix).
  final String source;

  /// Tree file given to mPTP (the run's ML tree, as mPTP reads it).
  final String? tree;
  final String directory;
  final DateTime started;
  StepStatus status = StepStatus.running;
  Delimitation? result;
  String? command, minbrCommand, error;

  /// Minimum branch length detected from the p-distances (`--minbr_auto`),
  /// or null when mPTP's default (0.0001) was used.
  double? minbrAuto;
  List<String> outgroup = const [];
  bool cropped = false;

  /// ASAP and ABGD: every partition the program proposed (ASAP: best score
  /// first; ABGD: initial and recursive at each prior), the one shown,
  /// and the settings.
  final List<Spartition> partitions = [];
  int chosen = 0;
  DelimDistance? distance;

  /// ABGD: the prior of each partition of [partitions].
  final List<String> partitionNotes = [];

  /// Output files: delimitation text, SVG, SPART and tip → species table.
  final Map<String, String> outputs = {};

  /// Time of the tree run (tree methods) or of this run.
  String get time => (run?.started ?? started).toIso8601String().substring(11, 16);

  /// "mPTP · IQ-TREE", "ASAP · COI".
  String get label => '${method.label} · $source';

  /// Stable id (tree viewer buttons).
  String get id => '${run?.directory ?? directory}|${method.name}|$source';
}

enum ModalKind { exportGenBank, ncbiSearch, ncbiFetch, taxonomy, speciesId, alignment, trimming, saturation, matrix, iqtree, raxml, bothTrees, delimitation, mrbayes, dating }

/// State of the progress modal shown during NCBI/GBIF requests.
class TaskModal {
  TaskModal(this.kind, this.subject);
  final ModalKind kind;

  /// Taxon searched, number of accessions or taxonomy source.
  final String subject;
  int done = 0;
  int total = 0;
  String? current;

  /// Last GenBank record downloaded: shown as the species in italics with
  /// its voucher (or accession) in parentheses.
  String? species;
  String? voucher;

  /// One line per item (alignment/trimming: per marker), in order.
  final Map<String, ModalItem> items = {};

  /// Trimming: the markers each command trims (coding genes in whole
  /// codons, the others column by column).
  List<({bool coding, String command, List<String> names})> groups = const [];

  /// Saturation test: the markers left out (not protein-coding).
  List<String> excluded = const [];

  /// Tree inference: stage and numbers read from IQ-TREE / RAxML-NG.
  TreeProgress? tree;

  /// Last lines printed by the running program.
  final List<String> tail = [];
  final DateTime started = DateTime.now();

  /// Several programs at once (IQ-TREE and RAxML-NG): the stages and the
  /// last lines of each, by name.
  final Map<String, TreeProgress> trees = {};
  final Map<String, List<String>> tails = {};

  void addTail(String line, [String? program]) {
    final l = line.trimRight();
    // Blank lines and the boxes IQ-TREE draws with - and |.
    if (l.trim().isEmpty || RegExp(r'^[\s|=*-]*$').hasMatch(l) || RegExp(r'^\s*\|.*\|\s*$').hasMatch(l)) return;
    final shared = program != null && trees.containsKey(program);
    final list = shared ? tails.putIfAbsent(program, () => []) : tail;
    list.add(l);
    // Both programs: a few lines each; one program: its log fills the modal.
    if (list.length > (shared ? 6 : 400)) list.removeAt(0);
  }

  /// Final message; the modal shows it briefly before closing.
  String? result;

  /// [result] for the interface, in the user's language.
  UiText? message;

  /// Sets the final message ([result] is its English text).
  void say(UiText t) {
    message = t;
    result = t.en;
  }

  /// A search of individual markers: what each step found (the modal
  /// writes it in the user's language).
  MarkerSearchProgress? markerSearch;
  bool failed = false;
  bool get finished => result != null;
}

enum ItemState { queued, running, done, cached, skipped, failed }

/// Progress of one item of a [TaskModal].
/// What a marker search found so far, step by step (see [TaskModal.items]:
/// one card per marker, then [summaries], [bold] and [specimens]).
class MarkerSearchProgress {
  static const summaries = '#summaries', bold = '#bold', specimens = '#specimens';

  /// Marker → NCBI records found.
  final Map<String, int> found = {};

  /// Marker → records NCBI has when the search was cut at [limit].
  final Map<String, int> truncated = {};
  static const limit = 20000;
  int read = 0, toRead = 0, records = 0, species = 0;
  int boldOnly = 0, boldShared = 0;

  /// Specimens with records of several markers (same voucher, sample code
  /// or haplotype), and their species.
  int shared = 0, sharedSpecies = 0;
}

class ModalItem {
  double progress = 0;
  ItemState state = ItemState.queued;

  /// Stage or result, e.g. "Progressive alignment" or "1 552 bp".
  String? note;

  /// [note] for the interface, in the user's language (null: [note] as
  /// it is, a tool name or a number).
  UiText? text;
}

/// One marker of step 4, merged across GenBank genes and FASTA loci.
class MarkerSummary {
  MarkerSummary(this.name);
  final String name;

  /// CDS/rRNA/tRNA and/or FASTA.
  final Set<String> sources = {};

  /// Sample key (`gb:<record>` or `fa:<sample>`) → sequence lengths.
  final Map<String, List<int>> lengths = {};
  int get samples => lengths.length;
  Iterable<int> get allLengths => lengths.values.expand((l) => l).where((l) => l > 0);
  int get duplicated => lengths.values.where((l) => l.length > 1).length;
  double get meanLength {
    final l = allLengths.toList();
    return l.isEmpty ? 0 : l.reduce((a, b) => a + b) / l.length;
  }
}

/// A sample row of the heatmaps: a GenBank record or a FASTA sample.
class SampleRef {
  const SampleRef(this.key, this.label, {this.detail, this.italic = false});
  final String key;
  final String label;
  final String? detail;
  final bool italic;
}

// Isolate entry points are top-level so closures capture only their
// arguments (never the controller, which is not sendable).

Future<({List<FastaInput> inputs, LayoutSuggestion suggestion})> _loadInIsolate(
        List<String> paths, List<FastaInput> existing) =>
    Isolate.run(() {
      final loaded = [
        for (final path in paths)
          FastaInput(p.basename(path), parseFasta(utf8.decode(File(path).readAsBytesSync(), allowMalformed: true))),
      ];
      final all = [...existing, ...loaded];
      return (inputs: loaded, suggestion: suggestLayout(all));
    });

const fastaExtensions = {'.fasta', '.fas', '.fa', '.fna', '.ffn', '.fsa', '.aln'};
const genbankExtensions = {'.gb', '.gbk', '.genbank', '.gbff'};

Future<List<String>> _listFiles(String dir, Set<String> exts) => Isolate.run(() => Directory(dir)
    .listSync(recursive: true)
    .whereType<File>()
    .map((f) => f.path)
    .where((path) => exts.contains(p.extension(path).toLowerCase()))
    .toList()
  ..sort());

Future<List<GbRecord>> _loadGenBankInIsolate(List<String> paths) => Isolate.run(() => [
      for (final path in paths)
        ...parseGenBankFile(
          utf8.decode(File(path).readAsBytesSync(), allowMalformed: true),
          fileName: p.basename(path),
          fileSize: File(path).lengthSync(),
          fileDate: File(path).lastModifiedSync(),
        ),
    ]);

Future<int> _writeLociInIsolate(OrganizerResult result, List<String> loci, String out) => Isolate.run(() {
      Directory(out).createSync(recursive: true);
      final fastas = result.locusFastas(loci: loci);
      for (final e in fastas.entries) {
        File(p.join(out, '${sanitizeTaxonName(e.key)}.fasta')).writeAsStringSync(e.value);
      }
      File(p.join(out, 'splace_locus_mapping.tsv')).writeAsStringSync(result.mappingTsv());
      return fastas.length;
    });

Future<OrganizerResult> _organizeInIsolate(List<FastaInput> inputs, OrganizerConfig config) =>
    Isolate.run(() => organizeLoci(inputs, config));

Future<({List<SeqRecord> records, List<String> reversed, AlignmentStats stats, bool coding, int frame, List<String> shifted})>
    _postAlignInIsolate(String fasta, String name, int code) => Isolate.run(() {
          final stripped = stripMafftReversedPrefix(parseFasta(fasta));
          final guess = detectCoding(name, stripped.records, code);
          return (
            records: stripped.records,
            reversed: stripped.reversed,
            stats: alignmentStats(stripped.records),
            coding: guess.coding,
            frame: guess.frame,
            shifted: guess.coding ? frameShiftedSequences(stripped.records) : const <String>[],
          );
        });

Future<MatrixOverview> _overviewInIsolate(Supermatrix m) => Isolate.run(() => matrixOverview(m));

Future<Supermatrix> _matrixInIsolate(List<LocusAlignment> loci, ConcatOptions options) =>
    Isolate.run(() => buildSupermatrix(loci, options));

Future<Map<String, List<SeqRecord>>> _geneFastasInIsolate(List<GbRecord> records, GeneCatalog cat, Set<String> types, Set<String> genes,
        HeaderTemplate header, Map<String, int> choices) =>
    Isolate.run(() => extractGeneFastas(records, cat, types, genes, header, choices));

Future<Map<String, List<CodonCandidate>>> _codonCandidatesInIsolate(List<GbRecord> records, GeneCatalog cat, Set<String> genes,
        HeaderTemplate header, Map<String, int> choices, int code, bool pseudo) =>
    Isolate.run(() => extractCodonCandidates(records, cat, genes, header, choices, fallbackCode: code, allowPseudo: pseudo));

/// Project subfolders → folders inside the ZIP.
Future<void> _zipInIsolate(String root, Map<String, String> folders, String target) => Isolate.run(() {
      final encoder = ZipFileEncoder()..create(target);
      for (final e in folders.entries) {
        final d = Directory(p.join(root, e.key));
        if (!d.existsSync()) continue;
        for (final f in d.listSync(recursive: true).whereType<File>()) {
          encoder.addFileSync(f, p.join(e.value, p.relative(f.path, from: d.path)).replaceAll('\\', '/'));
        }
      }
      encoder.closeSync();
    });

/// Holds the whole analysis state and runs every step without blocking the
/// UI: parsing and statistics run in isolates, external tools run as
/// asynchronous processes that stream their logs and can be cancelled.
class ProjectController extends ChangeNotifier {
  ProjectController({ToolLocator? locator, this.autoDetectTools = true, this.settingsFile, bool? watchUnsaved})
      : locator = locator ?? ToolLocator(),
        _watchUnsaved = watchUnsaved ?? settingsFile != null {
    _loadSettings();
    if (_watchUnsaved) addListener(_scheduleUnsavedCheck);
  }

  /// [unsaved] follows every change (the app: a controller with settings);
  /// tests call [checkUnsaved] themselves, so no timer is left behind.
  final bool _watchUnsaved;

  /// JSON file with preferences (theme, language, NCBI key, tool paths).
  /// Null in tests: nothing is persisted.
  final String? settingsFile;

  static String get defaultSettingsFile {
    final home = Platform.environment['USERPROFILE'] ?? Platform.environment['HOME'] ?? Directory.current.path;
    return p.join(home, 'Documents', 'SPLACE', 'settings.json');
  }

  // Display preferences (settings popover, same options as the HTML app).
  ThemeMode themeMode = ThemeMode.light;
  bool compact = false;
  double fontSize = 16;
  bool splashVisible = true;

  void setThemeMode(ThemeMode m) {
    themeMode = m;
    _changed(save: true);
  }

  void setCompact(bool v) {
    compact = v;
    _changed(save: true);
  }

  void setFontSize(double v) {
    fontSize = v.clamp(13, 20);
    _changed(save: true);
  }

  void setSplashVisible(bool v) {
    splashVisible = v;
    notifyListeners();
  }

  /// The tutorial (one page per step) opens after "Start App".
  bool tutorialAtStart = true;

  void setTutorialAtStart(bool v) {
    tutorialAtStart = v;
    _changed(save: true);
  }

  /// Set by the app: replaces this controller with a fresh one (a new
  /// project in a new folder); see [requestNewProject].
  void Function()? newProjectHandler;

  /// Set by the app: opens a project file in a fresh controller (see
  /// [requestOpenProject]).
  Future<void> Function(String file)? openProjectHandler;

  /// Project file (`.splc`) this project was last saved to or opened from;
  /// "Save project" writes to it again.
  String? projectFile;

  /// The project has changes that are not in [projectFile] (or, never
  /// saved, it has data): the window title says so. Checked a moment after
  /// each change, comparing a fingerprint of what would be saved.
  final ValueNotifier<bool> unsaved = ValueNotifier(false);

  /// Fingerprint of the project when it was last saved or opened.
  int? _savedPrint;
  Timer? _unsavedTimer;

  void _scheduleUnsavedCheck() {
    _unsavedTimer?.cancel();
    _unsavedTimer = Timer(const Duration(milliseconds: 700), checkUnsaved);
  }

  /// Updates [unsaved] now (a running step is checked when it ends).
  void checkUnsaved() {
    _unsavedTimer?.cancel();
    if (busy) return;
    final hasData = records.isNotEmpty || inputs.isNotEmpty;
    unsaved.value = projectFile == null ? hasData : _projectFingerprint() != _savedPrint;
  }

  /// What was just saved or opened is the reference.
  void _markSaved() {
    _savedPrint = _projectFingerprint();
    unsaved.value = false;
  }

  /// Opens [file] as a new project (this one's folder is deleted).
  Future<void> requestOpenProject(String file) async {
    if (busy) return;
    // The user confirmed leaving this project: its autosave goes too.
    dropAutosave();
    await openProjectHandler?.call(file);
  }

  /// Marks this project busy while something outside it works (another
  /// project being opened); null clears it.
  void showBusy(String? label) {
    busyTask = label;
    notifyListeners();
  }

  /// Starts a new project: the app builds a new controller (same settings
  /// and tools, empty analysis, new project folder) and disposes this one.
  /// The folder of this project is deleted (see [ProjectFileX.releaseWorkDir]).
  void requestNewProject() {
    if (busy) return;
    // The user confirmed leaving this project: its autosave goes too.
    dropAutosave();
    log('New project');
    newProjectHandler?.call();
  }

  final ToolLocator locator;

  /// Probe external tools when the UI starts.
  final bool autoDetectTools;
  Map<ExternalTool, ResolvedTool?> tools = {};
  bool toolsChecked = false;
  PythonCommand? python;

  int threads = math.max(1, Platform.numberOfProcessors - 1);
  int geneticCode = 1;
  bool _geneticCodeTouched = false;
  String? _workDir;
  Locale? locale;

  // Logs are high-frequency (IQ-TREE prints thousands of lines), so they
  // notify through their own listenable instead of rebuilding every page.
  final List<LogEntry> logs = [];
  final ValueNotifier<int> logTick = ValueNotifier(0);

  /// Progress inside the open modal (bars, notes, counts): only the modal
  /// listens, so a running task does not rebuild the whole window many
  /// times a second (with many markers that froze the app).
  final ValueNotifier<int> modalTick = ValueNotifier(0);

  /// The window is in front (not minimised, not behind another): set by
  /// the app. A long task that ends while it is not gets a system notice.
  bool appActive = true;

  /// Called when a task of more than a few seconds ends while the window
  /// is not in front ([kind]: its modal; [failed]/[cancelled]: how it ended).
  void Function(String label, TaskModal? modal, bool failed, Duration took)? onTaskDone;

  /// A lettered part of a step ("4b") the window should scroll to (a
  /// button elsewhere asks; the shell does it and clears it).
  final ValueNotifier<String?> showSubRequest = ValueNotifier(null);

  /// Scrolls the window to the part [id] ("4b").
  void showSub(String id) => showSubRequest.value = id;
  Timer? _modalTickTimer;

  /// Refreshes the modal, at most about eight times a second.
  void _modalSoon() {
    if (_modalTickTimer?.isActive ?? false) return;
    _modalTickTimer = Timer(const Duration(milliseconds: 120), () => modalTick.value++);
  }
  static const _maxLogs = 20000;

  String? busyTask;
  double? progress;
  String? progressDetail;
  CancelToken? _cancel;
  bool get busy => busyTask != null;

  // ---------------------------------------------------------------------
  // Settings
  // ---------------------------------------------------------------------

  String? ncbiApiKey;
  bool apiHintDismissed = false;

  void _loadSettings() {
    final f = settingsFile;
    if (f == null || !File(f).existsSync()) return;
    try {
      final j = jsonDecode(File(f).readAsStringSync()) as Map<String, dynamic>;
      themeMode = ThemeMode.values.firstWhere((m) => m.name == j['theme'], orElse: () => ThemeMode.light);
      compact = j['compact'] == true;
      fontSize = ((j['fontSize'] as num?) ?? 16).toDouble().clamp(13, 20);
      final lang = j['locale'] as String?;
      locale = lang == null ? null : Locale(lang);
      ncbiApiKey = j['ncbiApiKey'] as String?;
      apiHintDismissed = j['apiHintDismissed'] == true;
      tutorialAtStart = j['tutorialAtStart'] != false;
      if (j['speciesId'] is Map) speciesIdOptions = SpeciesIdOptions.fromJson((j['speciesId'] as Map).cast<String, dynamic>());
      taxonomySource = TaxonomySource.values.firstWhere((v) => v.name == j['taxonomySource'], orElse: () => TaxonomySource.gbif);
      final hidden = j['hiddenColumns'];
      if (hidden is List) {
        hiddenColumns
          ..clear()
          ..addAll(hidden.cast<String>());
      }
      final overrides = j['toolOverrides'];
      if (overrides is Map) {
        for (final e in overrides.entries) {
          final tool = ExternalTool.values.where((t) => t.name == e.key).firstOrNull;
          if (tool != null) locator.overrides[tool] = '${e.value}';
        }
      }
    } catch (_) {
      // A corrupt settings file must never block the app.
    }
  }

  void _saveSettings() {
    final f = settingsFile;
    if (f == null) return;
    try {
      File(f)
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(const JsonEncoder.withIndent('  ').convert({
          'theme': themeMode.name,
          'compact': compact,
          'fontSize': fontSize,
          'locale': locale?.languageCode,
          'ncbiApiKey': ncbiApiKey,
          'apiHintDismissed': apiHintDismissed,
          'tutorialAtStart': tutorialAtStart,
          'speciesId': speciesIdOptions.toJson(),
          'hiddenColumns': hiddenColumns.toList(),
          'taxonomySource': taxonomySource.name,
          'toolOverrides': {for (final e in locator.overrides.entries) e.key.name: e.value},
        }));
    } catch (e) {
      log('Could not save settings: $e', level: LogLevel.warn);
    }
  }

  /// For the step extensions (part files): `notifyListeners` is protected.
  void _notify() => notifyListeners();

  void _changed({bool save = false}) {
    if (save) _saveSettings();
    notifyListeners();
  }

  void setNcbiApiKey(String? key) {
    ncbiApiKey = key?.trim().isEmpty ?? true ? null : key!.trim();
    _ncbi?.apiKey = ncbiApiKey;
    log(ncbiApiKey == null ? 'NCBI API key removed' : 'NCBI API key saved (10 requests/s)', level: LogLevel.success);
    _changed(save: true);
  }

  void dismissApiHint() {
    apiHintDismissed = true;
    _changed(save: true);
  }

  // ---------------------------------------------------------------------
  // Infrastructure
  // ---------------------------------------------------------------------

  void log(String message, {String source = 'SPLACE', bool error = false, LogLevel? level}) {
    // API keys never reach the log: it is saved inside project files.
    logs.add(LogEntry(source, redactSecrets(message), level: level ?? (error ? LogLevel.error : LogLevel.info)));
    if (logs.length > _maxLogs) logs.removeRange(0, logs.length - _maxLogs);
    logTick.value++;
  }

  void clearLogs() {
    logs.clear();
    logTick.value++;
  }

  String get documentsDir {
    final home = Platform.environment['USERPROFILE'] ?? Platform.environment['HOME'] ?? Directory.current.path;
    return p.join(home, 'Documents', 'SPLACE');
  }

  String get workDir {
    if (_workDir != null) return _workDir!;
    final stamp = DateTime.now().toIso8601String().replaceAll(RegExp(r'[:.]'), '-').substring(0, 19);
    _workDir = p.join(documentsDir, 'projects', stamp);
    return _workDir!;
  }

  set workDir(String value) {
    _workDir = value;
    notifyListeners();
  }

  String dir(String sub) {
    final d = p.join(workDir, sub);
    Directory(d).createSync(recursive: true);
    return d;
  }

  /// BOLD Systems public records (individual markers).
  BoldPortal boldPortal = BoldPortal();

  NcbiClient? _ncbi;
  NcbiClient get ncbi {
    if (_ncbi == null) {
      _ncbi = NcbiClient(cacheDir: genbankCacheDir, apiKey: ncbiApiKey);
      // Expired records are deleted once per session, off the UI isolate.
      unawaited(NcbiClient.pruneCache(genbankCacheDir).then((n) {
        if (n > 0) log('Deleted $n expired GenBank record(s) from the cache', source: 'NCBI');
      }, onError: (Object e) => log('Could not clean the GenBank cache: $e', source: 'NCBI', level: LogLevel.warn)));
    }
    return _ncbi!;
  }

  /// GenBank records downloaded before (reused for [NcbiClient.cacheTtl]).
  String get genbankCacheDir => p.join(documentsDir, 'cache', 'genbank');

  /// Files and bytes in the GenBank cache.
  Future<({int files, int bytes})> genbankCacheUsage() => NcbiClient.cacheUsage(genbankCacheDir);

  /// Empties the GenBank cache (records are downloaded again when needed).
  Future<void> clearGenbankCache() async {
    final n = await NcbiClient.pruneCache(genbankCacheDir, all: true);
    log('GenBank cache cleared: $n file(s) deleted', source: 'NCBI', level: LogLevel.success);
  }

  void setThreads(int value) {
    threads = value.clamp(1, Platform.numberOfProcessors);
    notifyListeners();
  }

  void setGeneticCode(int code) {
    geneticCode = code;
    _geneticCodeTouched = true;
    for (final l in loci.values) {
      l.saturation = null;
    }
    notifyListeners();
  }

  void setLocale(Locale? value) {
    locale = value;
    _changed(save: true);
  }

  Future<void> detectTools() async {
    locator.clearCache();
    tools = await locator.resolveAll();
    // ClipKIT and PhyKIT ship inside the app (standalone, with their own
    // Python); a Python of the system is only looked for when one is
    // missing (development runs), to install it with pip.
    final needsPython = ExternalTool.values.any((t) => t.pythonModule != null && tools[t] == null);
    python = needsPython ? await findPython() : null;
    toolsChecked = true;
    for (final e in tools.entries) {
      final t = e.value;
      if (t == null && e.key.optional) continue;
      log(t == null
          ? '${e.key.label}: not found. ${e.key.installHint}'
          : '${e.key.label} ${t.version ?? ''} → ${t.description}', level: t == null ? LogLevel.warn : LogLevel.info);
    }
    notifyListeners();
  }

  void setToolOverride(ExternalTool tool, String? path) {
    if (path == null || path.isEmpty) {
      locator.overrides.remove(tool);
    } else {
      locator.overrides[tool] = path;
    }
    _saveSettings();
    unawaited(detectTools());
  }

  /// Installs ClipKIT with pip (`--user --upgrade`), as the Electron app.
  Future<void> installClipkit() => _installPython(ExternalTool.clipkit);

  /// Installs PhyKIT (saturation test, step 6) with pip.
  Future<void> installPhykit() => _installPython(ExternalTool.phykit);

  Future<void> _installPython(ExternalTool target) => _task('Installing ${target.label}', (cancel) async {
        final py = python ?? await findPython();
        if (py == null) throw StateError('Python 3 was not found in PATH.');
        final tool = ResolvedTool(target, py.executable, ToolRuntime.native, prefixArgs: py.args);
        final out = await runTool(tool, ['-m', 'pip', 'install', '--user', '--upgrade', target.pythonModule!],
            workingDirectory: Directory.systemTemp.path, cancel: cancel, onLog: (m) => log(m, source: 'pip'));
        if (!out.ok) throw StateError('pip exited with code ${out.exitCode}');
        locator.clearCache();
        tools[target] = await locator.resolve(target);
      });

  /// Progress modal of NCBI/GBIF requests (`#progressModal` of the HTML app).
  TaskModal? modal;
  Timer? _modalTimer;

  void closeModal() {
    _modalTimer?.cancel();
    modal = null;
    notifyListeners();
  }

  Future<T?> _task<T>(String label, Future<T> Function(CancelToken cancel) body, {TaskModal? modal}) async {
    if (busy) {
      log('Another task is running: $busyTask', level: LogLevel.warn);
      return null;
    }
    busyTask = label;
    progress = null;
    progressDetail = null;
    _cancel = CancelToken();
    _modalTimer?.cancel();
    this.modal = modal;
    notifyListeners();
    final watch = Stopwatch()..start();
    try {
      final result = await body(_cancel!);
      if (!_cancel!.isCancelled) {
        log('$label finished in ${(watch.elapsedMilliseconds / 1000).toStringAsFixed(1)} s', level: LogLevel.success);
      }
      modal?.result ??= _cancel!.isCancelled ? 'cancelled' : 'done';
      return result;
    } catch (e, st) {
      log('$label failed: $e', error: true);
      debugPrintStack(stackTrace: st);
      modal
        ?..result = '$e'
        ..failed = true;
      return null;
    } finally {
      // Minimised or behind another window: a notice of the system.
      final cancelled = _cancel?.isCancelled ?? false;
      if (!appActive && !cancelled && watch.elapsed.inSeconds >= 3) {
        onTaskDone?.call(label, modal, modal?.failed ?? false, watch.elapsed);
      }
      // Like the HTML modal: show the outcome briefly, then close.
      // Per-marker lists stay open when a marker failed or was skipped, so
      // the user can read why.
      final stay = modal != null && modal.items.values.any((i) => i.state == ItemState.failed || i.state == ItemState.skipped);
      if (modal != null && identical(this.modal, modal) && !stay) {
        _modalTimer = Timer(Duration(milliseconds: modal.failed ? 4000 : modal.items.isEmpty ? 1400 : 2500), () {
          if (identical(this.modal, modal)) closeModal();
        });
      }
      busyTask = null;
      progress = null;
      progressDetail = null;
      _cancel = null;
      notifyListeners();
    }
  }

  void cancelTask() {
    if (_cancel == null) return;
    log('Cancelling: $busyTask', level: LogLevel.warn);
    _cancel!.cancel();
  }

  void _progress(int done, int total, [String? detail]) {
    progress = total == 0 ? null : done / total;
    if (detail != null) progressDetail = detail;
    modal
      ?..done = done
      ..total = total
      ..current = detail ?? modal!.current;
    // With the modal open only the modal follows (the window is redrawn
    // when the task ends); otherwise the last step is shown at once and
    // the others are gathered.
    if (modal != null) {
      _modalSoon();
    } else if (done >= total) {
      notifyListeners();
    } else {
      _notifySoon();
    }
  }

  Future<ResolvedTool> _require(ExternalTool tool) async {
    if (!toolsChecked) await detectTools();
    final t = tools[tool];
    if (t == null) throw StateError('${tool.label} not found. ${tool.installHint}');
    return t;
  }

  /// Runs [task] over [items] with at most [concurrency] in flight. With
  /// [label], the progress modal lists the items running.
  /// With [reportProgress] false the task reports the overall progress.
  Future<void> _pool<T>(List<T> items, int concurrency, CancelToken cancel, Future<void> Function(T) task,
      {String Function(T)? label, bool reportProgress = true}) async {
    var next = 0, done = 0;
    final running = <String>[];
    if (reportProgress) _progress(0, items.length);
    Future<void> worker() async {
      while (next < items.length && !cancel.isCancelled) {
        final item = items[next++];
        final name = label?.call(item);
        if (name != null) {
          running.add(name);
          modal?.current = running.join(', ');
          notifyListeners();
        }
        await task(item);
        if (name != null) {
          running.remove(name);
          modal?.current = running.join(', ');
        }
        done++;
        if (reportProgress) _progress(done, items.length);
      }
    }

    await Future.wait(List.generate(math.max(1, math.min(concurrency, items.length)), (_) => worker()));
  }

  // ---------------------------------------------------------------------
  // 1. Load data: NCBI, GenBank files, FASTA files
  // ---------------------------------------------------------------------

  final List<GbRecord> records = [];
  GeneCatalog? catalog;

  GeneReview? _geneReview;
  GeneCatalog? _geneReviewOf;

  /// Step 2 is resolved once taxonomy was fetched (GBIF) or skipped.
  bool taxonomyResolved = false;
  final Set<String> hiddenColumns = {'source', 'accession', 'kingdom', 'phylum'};

  /// The last result of each step-1 option (`1a`…`1d`), shown beside its
  /// button: data can come from several options.
  final Map<String, UiText> loadStatus = {};

  /// "Fetched 12/13 records · 2 already loaded".
  static UiText _fetchedStatus(int fetched, int requested, int added) => UiText(
        'fetched',
        'Fetched $fetched/$requested records${fetched > added ? ' · ${fetched - added} already loaded' : ''}',
        ['$fetched', '$requested', '${fetched - added}'],
      );

  /// Options of step 1 that loaded data (1 taxon search, 2 accessions,
  /// 3 GenBank files, 4 FASTA files), for the step navigator.
  final Set<int> loadOptionsUsed = {};

  /// What the last marker search found (the review warns of markers cut
  /// at the search limit).
  MarkerSearchProgress? lastMarkerSearch;

  /// Marker searches whose records were imported (methods text).
  final List<({MarkerSearch search, int records})> markerSearches = [];

  /// Where "Fetch Taxonomy" reads the ranks from.
  TaxonomySource taxonomySource = TaxonomySource.gbif;

  // ---------------------------------------------------------------------
  // 2-3. FASTA import and organization
  // ---------------------------------------------------------------------

  final List<FastaInput> inputs = [];
  LayoutSuggestion? suggestion;
  OrganizerConfig organizer =
      const OrganizerConfig(sample: FieldRule.fileName(delimiters: ''), locus: FieldRule.header());
  OrganizerResult? organized;
  bool organizing = false;
  int _organizeGeneration = 0;
  Timer? _organizeDebounce;
  final Set<String> _seenFastaLoci = {};

  /// New FASTA files were read: the user should confirm (in the "Sample
  /// and marker" dialog) which part of the headers is the sample and which
  /// the marker. Cleared by [applyOrganizer] or [dismissOrganizerReview].
  bool organizerReview = false;

  /// The trimming tool and method of 4d count as chosen from the start:
  /// the default (trimAl, whole codons) is shown as the choice in the
  /// example, without a click on it.
  bool trimChosen = true;

  /// FASTA files read but not confirmed yet: they join [inputs] only when
  /// the user confirms them in the "Sample and marker" dialog
  /// ([applyOrganizer]); cancelling ([dismissOrganizerReview]) drops them,
  /// so files read and cancelled never mix with the next ones.
  final List<FastaInput> pendingInputs = [];

  /// The layout guessed for [pendingInputs] (with [inputs]).
  LayoutSuggestion? pendingSuggestion;

  /// Why the last organization was not used (too many markers: the sample
  /// / marker split is most likely wrong).
  String? organizeProblem;

  /// The user confirmed the split at least once.
  bool organizerConfirmed = false;

  /// Folder of the FASTA files written per marker after the split was
  /// confirmed.
  String? lociExportDir;

  /// A split that gives about one marker per sequence is wrong (e.g. the
  /// whole header taken as the marker): showing thousands of one-sequence
  /// markers would freeze every step, so such a result is not used until
  /// the user fixes the split.
  static bool plausibleOrganization(OrganizerResult r) =>
      r.loci.length <= 20000 && !(r.records >= 200 && r.loci.length > r.records * 0.5);

  // ---------------------------------------------------------------------
  // 3-4. Feature types and markers
  // ---------------------------------------------------------------------

  final Set<String> featureTypes = {};
  final Set<String> selectedMarkers = {};

  /// The minimum of samples per marker chosen on the 3b scale (1: no
  /// filter).
  int markerMinSamples = 1;

  /// Markers the minimum turned off, turned on again when it is lowered.
  final Set<String> _belowMinimum = {};
  final Map<String, int> duplicateChoices = {};

  /// How the copies of each duplicated gene relate (cached per catalog).
  final Map<String, CopyRelation> _relationCache = {};

  /// The copies of each duplicated gene aligned with MAFFT (gene → result),
  /// only to help choose a copy.
  final Map<String, DupAlignment> dupAlignments = {};
  /// MAFFT runs for the duplicate copies at once (more wait their turn),
  /// so a long list never starts dozens of processes.
  int _dupRunning = 0;
  Completer<void>? _dupFree;
  final Map<String, String> geneOverrides = {};
  bool unknownGenesReviewed = true;

  /// Gene names mapped by hand in the "unknown genes" dialog.
  // -------------------------------------------------------------------------
  // Species identification (GenBank BLAST + BOLD), before the taxonomy
  // -------------------------------------------------------------------------

  /// Last identification, by accession.
  Map<String, RecordIdentification> speciesIds = {};

  /// Genes used in the last identification.
  List<String> speciesIdGenes = [];

  /// Sources that failed in the last identification, with the error.
  Map<IdSource, String> speciesIdFailures = {};

  /// Parameters of BLAST and the BOLD ID engine (saved with the settings).
  SpeciesIdOptions speciesIdOptions = const SpeciesIdOptions();

  /// The marker name a barcode locus is sent under: COI (any of its names),
  /// the plastid barcodes (rbcL, matK) by their SynGenes name, else as is
  /// (ITS…).
  static String barcodeGene(String locus) {
    if (isCoiLocus(locus)) return 'COI';
    final cp = standardizeGeneName(locus, null, OrganelleType.cp);
    return cp == 'rbcL' || cp == 'matK' ? cp! : (RegExp(r'^its', caseSensitive: false).hasMatch(locus.trim()) ? 'ITS' : locus);
  }

  // -------------------------------------------------------------------------
  // DNA barcoding (FASTA): identification and BOLD submission
  // -------------------------------------------------------------------------

  /// The FASTA input is DNA barcodes (one specimen per sequence): step 2
  /// offers the identification and the BOLD submission spreadsheet.
  bool barcodingMode = false;

  /// Marker identified (a locus of the organized FASTA).
  String? barcodeLocus;

  /// COI under any of its names (SynGenes): BOLD identifies only COI.
  static bool isCoiLocus(String name) {
    if (RegExp(r'^(coi|cox1|co1|cox-?i|mt-?co1|coxi)$', caseSensitive: false).hasMatch(name.trim())) return true;
    return standardizeGeneName(name, null, OrganelleType.mt) == 'COI';
  }

  /// Last identification of the barcodes, by sample.
  Map<String, RecordIdentification> barcodeIds = {};

  /// Accepted names (GBIF) already looked up: name → accepted (null: GBIF
  /// does not know it).
  final Map<String, String?> _acceptedNames = {};

  /// Name chosen for each sample (empty: not identified).
  final Map<String, String> barcodeNames = {};

  /// Taxonomy (GBIF) of the chosen names, by name.
  final Map<String, TaxonInfo> barcodeTaxa = {};

  // -------------------------------------------------------------------------
  // Identification of tips from the tree viewer
  // -------------------------------------------------------------------------

  /// Identifications started from the tree, by marker and tip.
  final Map<String, Map<String, RecordIdentification>> tipIds = {};

  /// A tip name as words: `NC_0123.1_Family_Genus_species` → the part
  /// after the accession, with spaces.
  static String _plainTip(String tip) =>
      tip.replaceFirst(RegExp(r'^[A-Z]{1,6}_?\d+(\.\d+)?_'), '').replaceAll('_', ' ').trim();

  /// Names fixed for single features (see [featureKey]); an empty name
  /// removes the feature from the markers (gene review "Remove").
  final Map<String, String> featureOverrides = {};

  Map<String, MarkerSummary>? _markersCache;

  // ---------------------------------------------------------------------
  // 5. Alignment
  // ---------------------------------------------------------------------

  final Map<String, LocusState> loci = {};
  HeaderTemplate header = const HeaderTemplate();

  /// Individual-marker data (separate records per marker): records that
  /// share a FASTA header are one sample, the longest sequence of each
  /// marker kept. Turned on by a marker search or by linking specimens;
  /// the header then names the specimen ([taxonHeader]).
  bool onePerTaxonMode = false;

  // ---------------------------------------------------------------------
  // Specimens of individual-marker records
  // ---------------------------------------------------------------------

  /// Records placed in a specimen by hand: accession → specimen token
  /// (records sharing a token are one specimen).
  final Map<String, String> manualSpecimens = {};

  /// Every record in its specimen (voucher, sample code, haplotype or by
  /// hand); the records' [GbRecord.specimen] follow it.
  List<Specimen> specimens = const [];

  /// Individual-marker records with no voucher, sample code or haplotype
  /// and not linked by hand.
  int unidentifiedMarkerRecords = 0;

  /// Specimens with more than one record.
  int linkedSpecimens = 0;

  /// A record of one or a few markers, not a genome (under 10 kb, as the
  /// marker search).
  /// A record of one or a few markers (to be linked by specimen): short,
  /// and not a genome. Partial genomes of a genome search (" genome" in
  /// the title, often under 10 kb) are genomes, never linked.
  static bool isMarkerRecord(GbRecord r) =>
      r.sequence.length < 10000 && !RegExp(r'\b(complete|partial)\s+(mitochondrial\s+|chloroplast\s+|plastid\s+)?genome\b', caseSensitive: false).hasMatch(r.definition);

  (GeneCatalog?, List<Specimen>)? _linkingAppliesFor;
  bool _linkingApplies = false;

  /// The specimen dialog was applied for the records loaded; false again
  /// when records are added.
  bool specimensReviewed = true;

  bool headerConfirmed = false;
  SeqMode seqMode = SeqMode.nucleotide;
  bool allowPseudo = false;
  bool allowInternalStops = false;
  bool allowBacktranslationWarnings = false;
  MafftOptions mafft = const MafftOptions(threads: 4);
  TrimalOptions trimal = const TrimalOptions();
  String clipkitMode = 'gappy';

  /// How DNA alignments are trimmed: trimAl keeping whole codons
  /// (`-backtrans`), ClipKIT keeping whole codons (`--codon`), or trimAl
  /// column by column.
  TrimTool trimTool = TrimTool.trimalCodon;

  /// "Alignment complete — trim poorly-aligned regions?" card.
  bool trimPrompt = false;
  bool trimSkipped = false;

  /// The user chose to trim: the trimming parameters (5d) are shown.
  bool trimOpen = false;
  ConcatOptions concat = const ConcatOptions();
  Supermatrix? matrix;

  /// Bases and gaps of each taxon in each locus of [matrix] (step 7 table).
  MatrixOverview? overview;
  final Map<String, String> matrixFiles = {};
  final List<TreeRun> treeRuns = [];

  /// Last alignment of each marker with the key of its input and settings:
  /// running again (e.g. after adding a marker) reuses what did not change.
  final Map<String, _AlignSnapshot> _alignCache = {};

  /// Last trimming of each marker (alignment key + trimming settings).
  final Map<String, ({String key, List<SeqRecord> trimmed, String? method, bool frameLost, List<int>? columns})> _trimCache = {};

  /// Notes in words, written by the interface in the user's language.
  static const _noteKeys = {
    'checking frame and orientation': 'checkingFrame',
    'CDS validation': 'cdsValidation',
    'back-translation': 'backTranslation',
    'reading the trimmed alignment': 'readingTrimmed',
  };

  Timer? _notifyTimer;

  String? _lociBuiltFrom;

  /// The parameters the alignment, the trimming and the matrix were made
  /// with: changed since, the step must run again and the steps after it
  /// are locked.
  String? _alignParamsUsed, _trimParamsUsed, _matrixParamsUsed;

  /// Runs MAFFT on [input] ([sequences] records); [onProgress] gets the
  /// fraction read from MAFFT's counters. Only notable lines are logged
  /// (the strategy, warnings and errors), or the last lines on failure.
  /// Threads of each MAFFT run of the current alignment (see [alignAll]).
  int? _mafftThreads;

  // ---------------------------------------------------------------------
  // 5d. Trimming (trimAl / ClipKIT)
  // ---------------------------------------------------------------------

  // ---------------------------------------------------------------------
  // 6. Saturation
  // ---------------------------------------------------------------------

  /// Parameters of the saturation test (step 6a): the verdict thresholds,
  /// the Iss replicates and the points kept for the plots.
  SaturationThresholds saturationThresholds = phykitThresholds;
  int issReplicates = 400, satPlotPoints = 3000;

  /// IQ-TREE model of the gene trees and of the branch lengths of each
  /// codon subset, and PhyKIT's `--exclude_gaps`.
  String satModel = 'GTR+G';
  bool satExcludeGaps = false;

  String? _satParamsUsed;

  /// The alignments (by identity) the supermatrix and the saturation
  /// results were made from: other alignments (a marker added and aligned,
  /// a marker aligned again) make them stale.
  Map<String, List<SeqRecord>?>? _matrixInputs, _satInputs;

  Map<String, TipInfo>? _tipInfo;
  int? _tipInfoKey;

  // ---------------------------------------------------------------------
  // 7. Supermatrix
  // ---------------------------------------------------------------------

  /// Concatenate the trimmed alignments (recommended) or the MAFFT output.
  bool useTrimmed = true;

  /// Outgroup suggested from the alignment distances (step 7c), computed
  /// once per set of alignments.
  OutgroupSuggestion? outgroupSuggestion;
  bool outgroupSuggesting = false;
  int? _outgroupKey;

  // ---------------------------------------------------------------------
  // 8. Trees
  // ---------------------------------------------------------------------

  static bool _usesModelFinder(String model) => RegExp(r'(^|\+)(MFP|MF|TEST\w*)(\+|$)').hasMatch(model) || model.isEmpty;

  static String _errorText(Object e) => e is StateError ? e.message : '$e';

  // ---------------------------------------------------------------------
  // 8e. Species delimitation (mPTP on trees; ASAP and ABGD on alignments)
  // ---------------------------------------------------------------------

  /// Delimitations, newest first (one per tree or alignment and method).
  final List<DelimitationRun> delimitations = [];

  /// Calibrations of the molecular dating (step 7g) and the datings,
  /// newest first.
  final List<Calibration> calibrations = [];
  final List<DatingRun> datingRuns = [];

  /// Name of the supermatrix among the alignments ASAP and ABGD can read.
  static const supermatrixAlignment = 'supermatrix';

  static String _runTime(TreeRun r) => r.started.toIso8601String().substring(11, 16);

  /// Tree shown in step 9 (path), or null for the newest.
  String? treeToView;

  /// Figure of each tree in the viewer (by tree file): its options and
  /// edits, as the viewer reports them. Kept while the viewer is closed
  /// and saved in the project file.
  final Map<String, Map<String, dynamic>> treeFigures = {};

  /// "Save Results as ZIP": raw/, aligned/, trimmed/, saturation/,
  /// concatenated/ and trees/ from the project folder.
  /// The results were saved as a ZIP (step navigator).
  bool zipSaved = false;

  Future<void> saveZip(String target) => _task('Saving ZIP', (_) async {
        final root = workDir;
        const map = {
          '01_loci': 'raw',
          '02_aligned': 'aligned',
          '03_trimmed': 'trimmed',
          '04_saturation': 'saturation',
          '05_matrix': 'concatenated',
          '06_trees': 'trees',
          '07_delimitation': 'delimitation',
        };
        await _zipInIsolate(root, map, target);
        zipSaved = true;
        log('Saved $target', level: LogLevel.success);
      });

  Future<void> openFolder(String path) async {
    final cmd = Platform.isWindows ? 'explorer' : (Platform.isMacOS ? 'open' : 'xdg-open');
    await Process.run(cmd, [path]);
  }

  @override
  void dispose() {
    _modalTimer?.cancel();
    _notifyTimer?.cancel();
    _modalTickTimer?.cancel();
    _organizeDebounce?.cancel();
    _unsavedTimer?.cancel();
    _ncbi?.close();
    logTick.dispose();
    modalTick.dispose();
    showSubRequest.dispose();
    unsaved.dispose();
    super.dispose();
  }
}

/// The copies of a duplicated gene (and a few genomes with a single copy,
/// as reference) aligned with MAFFT. Ids: `r_<record>` for a reference,
/// `c_<record>_<copy>` for a copy.
class DupAlignment {
  DupAlignment(this.signature);
  final String signature;
  bool running = true;
  String? error;
  Map<String, String> rows = const {};

  /// What the screen computed from [rows], per genome (computed once).
  final Map<int, Object> cache = {};
}
