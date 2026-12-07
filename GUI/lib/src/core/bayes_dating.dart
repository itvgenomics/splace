/// Bayesian inference and molecular dating, by published programs:
/// - MrBayes 3.2 (Ronquist et al. 2012): Bayesian trees by MCMC, with the
///   substitution model of each partition chosen by IQ-TREE's ModelFinder
///   among the models MrBayes has (`--mset mrbayes`), or one model for all;
/// - MCMCtree of PAML 4.10 (Yang 2007; dos Reis & Yang 2011): Bayesian
///   divergence times on a fixed rooted topology with fossil (or other)
///   calibrations as soft bounds, by the approximate likelihood (BASEML
///   computes the gradient and Hessian first) or the exact one;
/// - r8s 1.81 (Sanderson 2003): divergence times by penalized likelihood
///   (Sanderson 2002), with the smoothing chosen by cross-validation, or by
///   a strict clock (Langley–Fitch), on the ML tree with its branch lengths.
///
/// Pure Dart: the input files of each program, their arguments and the
/// reading of their output. Ages are in millions of years (Ma).
library;

import 'dart:math' as math;

import 'newick.dart';

// ---------------------------------------------------------------- MrBayes --

/// Where the substitution models of MrBayes come from.
enum MrBayesModels {
  /// IQ-TREE's ModelFinder restricted to MrBayes models (`--mset mrbayes`),
  /// per partition (with partition merging when there are partitions).
  modelFinder,

  /// The same model for every partition ([MrBayesOptions.fixedModel]).
  fixed,
}

/// A substitution model as MrBayes writes it: `lset nst rates` and, for
/// models with equal base frequencies, `prset statefreqpr=fixed(equal)`.
class MrBayesModel {
  const MrBayesModel({this.nst = 6, this.rates = 'invgamma', this.equalFreqs = false, this.source = 'GTR+I+G'});

  /// 1 (JC, F81), 2 (K80, HKY) or 6 (SYM, GTR).
  final int nst;

  /// `equal`, `gamma`, `propinv` or `invgamma`.
  final String rates;
  final bool equalFreqs;

  /// The model's name (as IQ-TREE wrote it).
  final String source;

  String get label => source;

  @override
  bool operator ==(Object other) => other is MrBayesModel && other.nst == nst && other.rates == rates && other.equalFreqs == equalFreqs;

  @override
  int get hashCode => Object.hash(nst, rates, equalFreqs);
}

/// MrBayes form of an IQ-TREE DNA model (`HKY+F+G4`, `K2P+I`, `GTR+F+I+G4`,
/// `SYM`…); null when MrBayes has no such model (e.g. `TIM2`, `+R4`).
MrBayesModel? mrbayesModelFromIqtree(String model) {
  final parts = model.trim().replaceAll(RegExp(r'\{[^}]*\}'), '').split('+');
  final base = parts.first.toUpperCase();
  final (nst, baseEqual) = switch (base) {
    'JC' || 'JC69' => (1, true),
    'F81' => (1, false),
    'K2P' || 'K80' => (2, true),
    'HKY' || 'HKY85' => (2, false),
    'SYM' => (6, true),
    'GTR' => (6, false),
    _ => (0, false),
  };
  if (nst == 0) return null;
  var inv = false, gamma = false;
  var equal = baseEqual;
  for (final m in parts.skip(1)) {
    final u = m.toUpperCase();
    if (u == 'I') {
      inv = true;
    } else if (RegExp(r'^G\d*$').hasMatch(u)) {
      gamma = true;
    } else if (u == 'F' || u == 'FO') {
      equal = false;
    } else if (u == 'FQ') {
      equal = true;
    } else {
      return null;
    }
  }
  final rates = inv && gamma ? 'invgamma' : (gamma ? 'gamma' : (inv ? 'propinv' : 'equal'));
  return MrBayesModel(nst: nst, rates: rates, equalFreqs: equal, source: model.trim());
}

/// The fixed models offered in the form (IQ-TREE spelling).
const mrbayesFixedModels = ['GTR+I+G', 'GTR+G', 'HKY+I+G', 'HKY+G', 'K80+G', 'JC'];

class MrBayesOptions {
  const MrBayesOptions({
    this.generations = 1000000,
    this.runs = 2,
    this.chains = 4,
    this.sampleFreq = 1000,
    this.burnin = 0.25,
    this.seed = 12345,
    this.models = MrBayesModels.modelFinder,
    this.fixedModel = 'GTR+I+G',
    this.outgroup = const [],
    this.stopRule = false,
    this.stopValue = 0.01,
    this.temperature = 0.1,
  });

  /// Generations of each run (`ngen`).
  final int generations;

  /// Independent runs (`nruns`), compared by the average standard
  /// deviation of split frequencies.
  final int runs;

  /// Chains per run (`nchains`; one cold, the others heated).
  final int chains;

  /// Generations between samples (`samplefreq`, also `printfreq`).
  final int sampleFreq;

  /// Fraction of the samples discarded as burn-in (`burninfrac`).
  final double burnin;
  final int seed;
  final MrBayesModels models;

  /// Model of every partition when [models] is [MrBayesModels.fixed].
  final String fixedModel;
  final List<String> outgroup;

  /// Stop when the split frequencies of the runs agree (`stoprule=yes`).
  final bool stopRule;

  /// ASDSF that stops the run (`stopval`).
  final double stopValue;

  /// Heating of the chains (`temp`).
  final double temperature;

  /// Generations between convergence checks (`diagnfreq`).
  int get diagnFreq => math.max(sampleFreq, (generations / 100).round() ~/ sampleFreq * sampleFreq);

  /// Samples kept per run after the burn-in.
  int get samplesKept => ((generations / sampleFreq) * (1 - burnin)).floor();

  MrBayesOptions copyWith({List<String>? outgroup, MrBayesModels? models, int? runs, int? seed, bool? stopRule}) => MrBayesOptions(
        generations: generations,
        runs: runs ?? this.runs,
        chains: chains,
        sampleFreq: sampleFreq,
        burnin: burnin,
        seed: seed ?? this.seed,
        models: models ?? this.models,
        fixedModel: fixedModel,
        outgroup: outgroup ?? this.outgroup,
        stopRule: stopRule ?? this.stopRule,
        stopValue: stopValue,
        temperature: temperature,
      );
}

/// One partition of the matrix: its name and IQ-TREE/RAxML ranges
/// (`1-600\3, 601-900\3`), which MrBayes reads the same way.
class MbPartition {
  const MbPartition(this.name, this.ranges, this.model, {this.protein = false});
  final String name;
  final String ranges;
  final MrBayesModel model;

  /// Amino acids (a mixed matrix): `prset aamodelpr=mixed` instead of lset.
  final bool protein;
}

/// A name MrBayes accepts (letters, digits, `_`; not starting with a digit).
String mrbayesName(String name) {
  final s = name.replaceAll(RegExp(r'[^A-Za-z0-9_]'), '_');
  return RegExp(r'^[0-9]').hasMatch(s) ? 'p_$s' : s;
}

/// Charset names MrBayes accepts: the partition's own name while short
/// (MrBayes rejects long ones, e.g. the merged subsets of ModelFinder,
/// `ATP6_pos1_CYTB_pos1_…`), `p<i>` otherwise; always unique.
List<String> mrbayesCharsetNames(List<String> names) {
  final out = <String>[];
  for (final (i, n) in names.indexed) {
    final s = mrbayesName(n);
    out.add(s.length <= 30 && !out.contains(s) ? s : 'p${i + 1}');
  }
  return out;
}

/// The NEXUS file MrBayes runs: the data block, then a `mrbayes` block
/// with the partitions and models, the MCMC and the summaries (`sump`,
/// `sumt`). Tips are written as they are (SPLACE's names have no spaces or
/// quotes). With no [partitions], [single] is the model of the matrix.
String mrbayesNexus({
  required List<(String, String)> alignment,
  required MrBayesOptions options,
  List<MbPartition> partitions = const [],
  MrBayesModel single = const MrBayesModel(),
  bool protein = false,
  String prefix = 'splace',
  int mixedDnaLength = 0,
  bool summarize = true,
  int? summaryOfRuns,
}) {
  // [summarize] false: the MCMC only (one of runs in parallel);
  // [summaryOfRuns]: no MCMC, sump and sumt of that many runs already
  // written as <prefix>.run<i>.t/.p (the runs in parallel joined).
  // A mixed matrix: DNA columns 1..[mixedDnaLength], amino acids after.
  final mixed = mixedDnaLength > 0;
  final b = StringBuffer('#NEXUS\n\n');
  final n = alignment.length;
  final len = alignment.isEmpty ? 0 : alignment.first.$2.length;
  final width = alignment.fold(0, (w, a) => math.max(w, a.$1.length)) + 2;
  b
    ..writeln('begin data;')
    ..writeln('  dimensions ntax=$n nchar=$len;')
    ..writeln('  format datatype=${mixed ? 'mixed(DNA:1-$mixedDnaLength,Protein:${mixedDnaLength + 1}-$len)' : protein ? 'protein' : 'dna'} missing=? gap=-;')
    ..writeln('  matrix');
  for (final (name, seq) in alignment) {
    b.writeln('    ${name.padRight(width)}$seq');
  }
  b
    ..writeln('  ;')
    ..writeln('end;')
    ..writeln()
    ..writeln('begin mrbayes;')
    ..writeln('  set autoclose=yes nowarn=yes seed=${options.seed} swapseed=${options.seed};');
  if (options.outgroup.isNotEmpty) b.writeln('  outgroup ${options.outgroup.first};');
  if (summaryOfRuns != null) {
    final burn = 'relburnin=yes burninfrac=${options.burnin}';
    b
      ..writeln('  sump filename=$prefix nruns=$summaryOfRuns $burn;')
      ..writeln('  sumt filename=$prefix nruns=$summaryOfRuns $burn conformat=simple;')
      ..writeln('end;');
    return b.toString();
  }
  String lset(MrBayesModel m, String applyTo) =>
      '  lset applyto=($applyTo) nst=${m.nst} rates=${m.rates};${m.equalFreqs ? '\n  prset applyto=($applyTo) statefreqpr=fixed(equal);' : ''}';
  if (partitions.length > 1) {
    final names = mrbayesCharsetNames([for (final p in partitions) p.name]);
    for (final (i, p) in partitions.indexed) {
      if (names[i] != mrbayesName(p.name)) b.writeln('  [${names[i]}: ${p.name}]');
      b.writeln('  charset ${names[i]} = ${p.ranges.replaceAll(',', ' ')};');
    }
    b
      ..writeln('  partition splace = ${partitions.length}: ${names.join(', ')};')
      ..writeln('  set partition=splace;');
    if (protein) {
      b.writeln('  prset applyto=(all) aamodelpr=mixed;');
    } else {
      // Each partition by its type (a mixed matrix has both).
      for (final (i, p) in partitions.indexed) {
        b.writeln(p.protein ? '  prset applyto=(${i + 1}) aamodelpr=mixed;\n  lset applyto=(${i + 1}) rates=gamma;' : lset(p.model, '${i + 1}'));
      }
    }
    b
      ..writeln('  unlink statefreq=(all) revmat=(all) shape=(all) pinvar=(all) tratio=(all);')
      ..writeln('  prset applyto=(all) ratepr=variable;');
  } else if (protein) {
    b.writeln('  prset aamodelpr=mixed;\n  lset rates=gamma;');
  } else {
    b.writeln(lset(partitions.length == 1 ? partitions.single.model : single, 'all'));
  }
  b
    ..writeln('  mcmcp ngen=${options.generations} nruns=${options.runs} nchains=${options.chains} temp=${options.temperature} '
        'samplefreq=${options.sampleFreq} printfreq=${options.sampleFreq} diagnfreq=${options.diagnFreq} '
        'burninfrac=${options.burnin} relburnin=yes${options.stopRule ? ' stoprule=yes stopval=${options.stopValue}' : ''} '
        'checkpoint=yes checkfreq=${math.max(options.diagnFreq, options.sampleFreq * 10)} filename=$prefix;')
    ..writeln('  mcmc;');
  if (summarize) {
    b
      ..writeln('  sump;')
      ..writeln('  sumt conformat=simple;');
  }
  b.writeln('end;');
  return b.toString();
}

/// The generation of a progress line of the MCMC (`  1000 -- (-5438.0) …`).
int? mrbayesGeneration(String line) {
  final m = RegExp(r'^\s*(\d+) -- [\[(]').firstMatch(line);
  return m == null ? null : int.tryParse(m.group(1)!);
}

/// The average standard deviation of split frequencies of a line, or null.
double? mrbayesAsdsf(String line) {
  final m = RegExp(r'Average standard deviation of split frequencies[:=]\s*([0-9.eE+-]+)').firstMatch(line);
  return m == null ? null : double.tryParse(m.group(1)!);
}

/// Convergence of a finished MrBayes run.
class MrBayesSummary {
  MrBayesSummary({this.asdsf, this.maxPsrf, this.minEss, this.marginalLnL, this.generations});

  /// Final average standard deviation of split frequencies (< 0.01: the
  /// runs sample the same trees).
  final double? asdsf;

  /// Largest potential scale reduction factor of the parameters (≈ 1).
  final double? maxPsrf;

  /// Smallest effective sample size of the parameters (> 200 desirable).
  final double? minEss;

  /// Harmonic mean of the marginal likelihood (all runs), from `sump`.
  final double? marginalLnL;
  final int? generations;

  bool get converged => (asdsf == null || asdsf! < 0.01) && (maxPsrf == null || maxPsrf! < 1.02) && (minEss == null || minEss! >= 200);
}

/// Reads the MrBayes log and the `.pstat` file.
MrBayesSummary parseMrBayes(String log, {String? pstat}) {
  double? last(RegExp re) {
    final all = re.allMatches(log).toList();
    return all.isEmpty ? null : double.tryParse(all.last.group(1)!);
  }

  double? minEss;
  if (pstat != null) {
    final lines = pstat.split('\n').where((l) => l.trim().isNotEmpty && !l.startsWith('[')).toList();
    if (lines.isNotEmpty) {
      final head = lines.first.split('\t');
      final col = head.indexOf('minESS');
      if (col >= 0) {
        for (final l in lines.skip(1)) {
          final v = double.tryParse(l.split('\t').elementAtOrNull(col) ?? '');
          if (v != null) minEss = minEss == null ? v : math.min(minEss, v);
        }
      }
    }
  }
  int? gens;
  for (final l in log.split('\n')) {
    gens = mrbayesGeneration(l) ?? gens;
  }
  return MrBayesSummary(
    asdsf: last(RegExp(r'Average standard deviation of split frequencies\s*=\s*([0-9.eE+-]+)')) ??
        last(RegExp(r'Average standard deviation of split frequencies:\s*([0-9.eE+-]+)')),
    maxPsrf: last(RegExp(r'Maximum PSRF for parameter values\s*=\s*([0-9.eE+-]+)')),
    minEss: minEss,
    marginalLnL: last(RegExp(r'TOTAL\s+(-?[0-9.]+)\s+(-?[0-9.]+)')) == null
        ? null
        : double.tryParse(RegExp(r'TOTAL\s+(-?[0-9.]+)\s+(-?[0-9.]+)').allMatches(log).last.group(2)!),
    generations: gens,
  );
}

/// The majority-rule consensus of `sumt conformat=simple` (`.con.tre`) as
/// Newick with tip names, posterior probabilities as node labels and the
/// median branch lengths; null when the file has no tree.
String? mrbayesConsensusNewick(String conTre) {
  final translate = <String, String>{};
  final block = RegExp(r'translate\s+([^;]+);', caseSensitive: false).firstMatch(conTre);
  if (block != null) {
    for (final m in RegExp(r'(\S+)\s+([^,\s]+)\s*,?').allMatches(block.group(1)!)) {
      translate[m.group(1)!] = m.group(2)!;
    }
  }
  final tree = RegExp(r'tree\s+\S+\s*=\s*(?:\[[^\]]*\]\s*)?(\(.*;)', caseSensitive: false).firstMatch(conTre)?.group(1);
  if (tree == null) return null;
  // Tip numbers after '(' or ',' become names.
  return tree.replaceAllMapped(RegExp(r'([(,])(\d+)(?=[:,)])'), (m) => '${m.group(1)}${translate[m.group(2)] ?? m.group(2)}');
}

// ------------------------------------------------------------- calibrations --

/// A calibration of the most recent common ancestor of [tips]: a minimum
/// and/or a maximum age in Ma; the same value for both fixes the age.
class Calibration {
  const Calibration({required this.name, required this.tips, this.minAge, this.maxAge});
  final String name;

  /// Two or more tips whose MRCA is calibrated (all the ingroup, or all the
  /// tree, for the root).
  final List<String> tips;
  final double? minAge;
  final double? maxAge;

  bool get fixed => minAge != null && maxAge != null && minAge == maxAge;
  bool get valid => tips.length >= 2 && (minAge != null || maxAge != null) && (minAge == null || maxAge == null || minAge! <= maxAge!);

  String get describe => fixed
      ? '= ${fmtAge(minAge!)} Ma'
      : '${[if (minAge != null) '≥ ${fmtAge(minAge!)}', if (maxAge != null) '≤ ${fmtAge(maxAge!)}'].join(', ')} Ma';

  Map<String, dynamic> toJson() => {'name': name, 'tips': tips, 'min': ?minAge, 'max': ?maxAge};

  static Calibration fromJson(Map<String, dynamic> j) => Calibration(
        name: j['name'] as String? ?? 'node',
        tips: [for (final t in (j['tips'] as List?) ?? const []) '$t'],
        minAge: (j['min'] as num?)?.toDouble(),
        maxAge: (j['max'] as num?)?.toDouble(),
      );
}

String fmtAge(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsPrecision(4).replaceFirst(RegExp(r'\.?0+$'), '');

/// The smallest node of [root] that holds all [tips] (null when a tip is
/// missing).
TreeNode? mrcaOf(TreeNode root, Iterable<String> tips) {
  final want = tips.toSet();
  if (want.isEmpty || !want.every((t) => root.tips.any((x) => x.name == t))) return null;
  TreeNode? best;
  for (final n in root.nodes) {
    if (n.isTip && want.length > 1) continue;
    final ts = {for (final t in n.tips) t.name};
    if (ts.containsAll(want) && (best == null || ts.length < best.tipCount)) best = n;
  }
  return best;
}

/// [root] as a rooted binary tree for the dating programs: rooted on
/// [outgroup] (or at the midpoint when there is none), multifurcations
/// resolved with zero-length branches, unary nodes removed, labels cleared.
TreeNode datingTree(TreeNode root, {List<String> outgroup = const []}) {
  var t = copyTree(root);
  final tips = {for (final x in t.tips) x.name};
  final og = [for (final o in outgroup) if (tips.contains(o)) o];
  t = og.isNotEmpty ? rootOnOutgroup(t, og) : midpointRoot(t);
  for (final n in t.nodes.toList()) {
    n.label = null;
    while (n.children.length > 2) {
      final a = n.children.removeLast(), b = n.children.removeLast();
      final join = TreeNode(length: 0);
      join
        ..add(b)
        ..add(a);
      n.add(join);
    }
  }
  if (t.children.length == 1) t = t.children.single..parent = null;
  return t;
}

// --------------------------------------------------------------- MCMCtree --

/// The clock models of MCMCtree (`clock`).
enum ClockModel {
  strict(1),
  independent(2),
  correlated(3);

  const ClockModel(this.code);
  final int code;
}

/// Substitution models of BASEML that MCMCtree can use (`model`).
const mcmctreeModels = {0: 'JC69', 1: 'K80', 2: 'F81', 3: 'F84', 4: 'HKY85', 7: 'GTR (REV)'};

class McmctreeOptions {
  const McmctreeOptions({
    this.clock = ClockModel.independent,
    this.model = 4,
    this.alpha = 0.5,
    this.ncatG = 5,
    this.approximate = true,
    this.burnin = 20000,
    this.sampleFreq = 100,
    this.samples = 20000,
    this.seed = 12345,
    this.timeUnit = 100,
    this.rootMaxAge,
    this.rateMean,
    this.birth = 1,
    this.death = 1,
    this.sampling = 0.1,
  });

  final ClockModel clock;

  /// BASEML model (see [mcmctreeModels]).
  final int model;

  /// Gamma shape of rates among sites (0: none) and its categories.
  final double alpha;
  final int ncatG;

  /// The approximate likelihood (dos Reis & Yang 2011): BASEML first
  /// computes the gradient and Hessian of the branch lengths (`usedata 3`),
  /// then the MCMC reads them (`usedata 2`). Otherwise the exact
  /// likelihood (`usedata 1`), much slower.
  final bool approximate;
  final int burnin;
  final int sampleFreq;
  final int samples;
  final int seed;

  /// Ma per time unit of MCMCtree (100: one unit = 100 Myr), so the root
  /// age is near 1 and the default priors make sense.
  final double timeUnit;

  /// A maximum for the root age (Ma) when no calibration bounds the root.
  final double? rootMaxAge;

  /// Prior mean of the substitution rate (substitutions per site per time
  /// unit); null takes it from the ML tree (mean root-to-tip distance /
  /// root age).
  final double? rateMean;

  /// Birth–death–sampling prior of the node ages (`BDparas`).
  final double birth, death, sampling;

  int get usedata => approximate ? 2 : 1;
}

/// The alignment as MCMCtree reads it: sequential PHYLIP with the names
/// separated from the sequences by two spaces (PAML's rule).
String mcmctreePhylip(List<(String, String)> alignment) {
  final b = StringBuffer(' ${alignment.length} ${alignment.isEmpty ? 0 : alignment.first.$2.length}\n');
  for (final (name, seq) in alignment) {
    b.writeln('$name  $seq');
  }
  return b.toString();
}

/// A calibration as MCMCtree writes it, in its time unit: `B(min,max)` soft
/// bounds (2.5% tails), `L(min)` a minimum, `U(max)` a maximum; a fixed age
/// becomes narrow bounds (±1%), as MCMCtree has no fixed ages.
String mcmctreeBound(Calibration c, double unit) {
  String v(double ma) => (ma / unit).toStringAsPrecision(6).replaceFirst(RegExp(r'\.?0+$'), '');
  if (c.fixed) return "'B(${v(c.minAge! * 0.99)},${v(c.maxAge! * 1.01)})'";
  if (c.minAge != null && c.maxAge != null) return "'B(${v(c.minAge!)},${v(c.maxAge!)})'";
  if (c.minAge != null) return "'L(${v(c.minAge!)})'";
  return "'U(${v(c.maxAge!)})'";
}

/// The tree file of MCMCtree: the rooted topology (no branch lengths) with
/// the calibrations at their nodes. Throws [ArgumentError] when a
/// calibration's tips are not in the tree or no bound reaches the root.
String mcmctreeTree(TreeNode rooted, List<Calibration> calibrations, {double unit = 100, double? rootMaxAge}) {
  final labels = <TreeNode, String>{};
  for (final c in calibrations.where((c) => c.valid)) {
    final n = mrcaOf(rooted, c.tips);
    if (n == null || n.isTip) throw ArgumentError('Calibration "${c.name}": its tips are not in the tree.');
    labels[n] = mcmctreeBound(c, unit);
  }
  if (!labels.containsKey(rooted)) {
    if (rootMaxAge == null) throw ArgumentError('MCMCtree needs a maximum age for the root (a calibration of the root or the root maximum).');
    labels[rooted] = "'<${(rootMaxAge / unit).toStringAsPrecision(6).replaceFirst(RegExp(r'\.?0+$'), '')}'";
  }
  String w(TreeNode n) => n.isTip ? n.name : '(${n.children.map(w).join(',')})${labels[n] ?? ''}';
  return '${rooted.tipCount} 1\n${w(rooted)};\n';
}

/// Mean root-to-tip distance of [rooted] (substitutions per site).
double meanRootToTip(TreeNode rooted) {
  final ds = <double>[];
  void walk(TreeNode n, double d) {
    if (n.isTip) {
      ds.add(d);
    } else {
      for (final c in n.children) {
        walk(c, d + (c.length ?? 0));
      }
    }
  }

  walk(rooted, 0);
  return ds.isEmpty ? 0 : ds.reduce((a, b) => a + b) / ds.length;
}

/// The age of the root used for the rate prior: the root calibration's
/// bounds (their middle), else [rootMaxAge], else the oldest bound.
double? rootAgeGuess(TreeNode rooted, List<Calibration> calibrations, double? rootMaxAge) {
  for (final c in calibrations.where((c) => c.valid)) {
    if (identical(mrcaOf(rooted, c.tips), rooted)) {
      if (c.minAge != null && c.maxAge != null) return (c.minAge! + c.maxAge!) / 2;
      return c.maxAge ?? c.minAge;
    }
  }
  if (rootMaxAge != null) return rootMaxAge;
  final ages = [for (final c in calibrations) ?c.maxAge, for (final c in calibrations) ?c.minAge];
  return ages.isEmpty ? null : ages.reduce(math.max);
}

/// The control file of MCMCtree. [usedata] 3 makes BASEML compute the
/// gradient and Hessian (`out.BV`); 2 runs the MCMC on them (`in.BV`); 1
/// is the exact likelihood. The rate prior (`rgene_gamma`) is a gamma with
/// shape 2 and the mean [rateMean] (substitutions per site per time unit).
String mcmctreeCtl({
  required McmctreeOptions o,
  required int usedata,
  required double rateMean,
  String seqfile = 'alignment.phy',
  String treefile = 'tree.tre',
  int ndata = 1,
}) {
  final rate = rateMean <= 0 ? 0.1 : rateMean;
  final beta = 2 / rate;
  String num(double v) => v.toStringAsPrecision(4).replaceFirst(RegExp(r'\.?0+$'), '');
  return [
    '          seed = ${o.seed}',
    '       seqfile = $seqfile',
    '      treefile = $treefile',
    '      mcmcfile = mcmc.txt',
    '       outfile = out.txt',
    '         ndata = $ndata',
    '       seqtype = 0',
    '       usedata = ${usedata == 2 ? '2 in.BV' : '$usedata'}',
    '         clock = ${o.clock.code}',
    '         model = ${o.model}',
    '         alpha = ${num(o.alpha)}',
    '         ncatG = ${o.ncatG}',
    '     cleandata = 0',
    '       BDparas = ${num(o.birth)} ${num(o.death)} ${num(o.sampling)} C',
    '   kappa_gamma = 6 2',
    '   alpha_gamma = 1 1',
    '   rgene_gamma = 2 ${num(beta)} 1',
    '  sigma2_gamma = 1 10 1',
    '      finetune = 1: .1 .1 .1 .1 .1 .1',
    '         print = 1',
    '        burnin = ${o.burnin}',
    '      sampfreq = ${o.sampleFreq}',
    '       nsample = ${o.samples}',
    '',
  ].join('\n');
}

/// Progress of the MCMC (`43% …`), as 0–1, from a line of MCMCtree.
double? mcmctreeProgress(String line) {
  final all = RegExp(r'(-?\d+)%').allMatches(line).toList();
  if (all.isEmpty) return null;
  final v = int.tryParse(all.last.group(1)!);
  return v == null ? null : (v.clamp(0, 100)) / 100;
}

/// One node age of MCMCtree's summary, in Ma.
class NodeAge {
  NodeAge(this.node, this.mean, this.low, this.high);

  /// `t_n15`.
  final String node;
  final double mean;

  /// 95% highest posterior density interval.
  final double low, high;
}

class McmctreeSummary {
  McmctreeSummary(this.ages, {this.mu, this.sigma2, this.minEff});
  final List<NodeAge> ages;

  /// Mean rate (substitutions per site per time unit) and its variance
  /// among branches (relaxed clocks).
  final double? mu, sigma2;

  /// Smallest efficiency (`Eff`) of the parameters.
  final double? minEff;

  NodeAge? get root => ages.isEmpty ? null : ages.first;
}

/// Reads `Posterior means (95% Equal-tail CI) (95% HPD CI)` of MCMCtree's
/// output, converting times to Ma with [unit].
McmctreeSummary parseMcmctree(String out, {double unit = 100}) {
  final ages = <NodeAge>[];
  double? mu, sigma2;
  final row = RegExp(r'^(t_n\d+|mu\d*|sigma2_?\d*)\s+(-?[\d.]+)\s+\(\s*(-?[\d.]+),\s*(-?[\d.]+)\)\s+\(\s*(-?[\d.]+),\s*(-?[\d.]+)\)', multiLine: true);
  for (final m in row.allMatches(out)) {
    final name = m.group(1)!;
    final mean = double.parse(m.group(2)!);
    if (name.startsWith('t_')) {
      ages.add(NodeAge(name, mean * unit, double.parse(m.group(5)!) * unit, double.parse(m.group(6)!) * unit));
    } else if (name.startsWith('mu')) {
      mu ??= mean;
    } else {
      sigma2 ??= mean;
    }
  }
  double? minEff;
  final eff = RegExp(r'^Eff\s+(.+)$', multiLine: true).allMatches(out).lastOrNull;
  if (eff != null) {
    for (final v in eff.group(1)!.trim().split(RegExp(r'\s+'))) {
      final d = double.tryParse(v);
      if (d != null) minEff = minEff == null ? d : math.min(minEff, d);
    }
  }
  return McmctreeSummary(ages, mu: mu, sigma2: sigma2, minEff: minEff);
}

/// MCMCtree's `FigTree.tre` as Newick in Ma: branch lengths times [unit],
/// each internal node labelled with its 95% HPD interval in Ma (`12.30-18.90`).
String? mcmctreeDatedNewick(String figTree, {double unit = 100}) {
  final m = RegExp(r'UTREE\s+\d+\s*=\s*(.+?;)', dotAll: true).firstMatch(figTree);
  if (m == null) return null;
  var t = m.group(1)!;
  String n(double v) => (v * unit).toStringAsFixed(4).replaceFirst(RegExp(r'\.?0+$'), '');
  String hpd(double v) => (v * unit).toStringAsFixed(2);
  // `) [&95%HPD={a, b}]: len` → `)a-b:len`
  t = t.replaceAllMapped(RegExp(r'\)\s*\[&95%HPD=\{\s*([\d.eE+-]+),\s*([\d.eE+-]+)\}\]'),
      (x) => ')${hpd(double.parse(x.group(1)!))}-${hpd(double.parse(x.group(2)!))}');
  t = t.replaceAllMapped(RegExp(r':\s*([\d.eE+-]+)'), (x) => ':${n(double.parse(x.group(1)!))}');
  return t.replaceAll(RegExp(r'\s+'), '');
}

// -------------------------------------------------------------------- r8s --

/// The dating methods of r8s.
enum R8sMethod {
  /// Penalized likelihood (Sanderson 2002): rates change between branches,
  /// with a roughness penalty weighted by the smoothing.
  pl,

  /// Langley–Fitch: one rate for the whole tree (strict clock).
  lf;

  String get label => this == pl ? 'PL' : 'LF';
}

class R8sOptions {
  const R8sOptions({
    this.method = R8sMethod.pl,
    this.crossValidate = true,
    this.smoothing = 1,
    this.cvStart = -1,
    this.cvIncrement = 0.5,
    this.cvSteps = 8,
    this.timeGuesses = 3,
    this.seed = 12345,
  });

  final R8sMethod method;

  /// Choose the smoothing by cross-validation (PL only).
  final bool crossValidate;

  /// Smoothing when it is not cross-validated.
  final double smoothing;

  /// log10 of the first smoothing tried, its step and the number of steps.
  final double cvStart, cvIncrement;
  final int cvSteps;

  /// Starting points of the optimisation (`num_time_guesses`).
  final int timeGuesses;
  final int seed;

  List<double> get cvValues => [for (var i = 0; i < cvSteps; i++) math.pow(10, cvStart + i * cvIncrement).toDouble()];
}

/// r8s's NEXUS: the rooted tree with its branch lengths (substitutions per
/// site, multiplied by [nsites] and rounded by r8s), the calibrated nodes
/// (`mrca`, `fixage`, `constrain`) and the commands. With [crossValidate],
/// only the cross-validation runs (its optimum is then used by a second
/// call with [smoothing]). Throws [ArgumentError] when r8s could not date
/// the tree: no calibration, or neither a fixed age nor a maximum age.
String r8sNexus({
  required TreeNode rooted,
  required int nsites,
  required List<Calibration> calibrations,
  required R8sOptions o,
  bool crossValidate = false,
  double? smoothing,
}) {
  final cals = [for (final c in calibrations) if (c.valid) c];
  if (cals.isEmpty) throw ArgumentError('r8s needs at least one calibration.');
  if (!cals.any((c) => c.fixed || c.maxAge != null)) {
    throw ArgumentError('r8s needs a fixed age or a maximum age on at least one node.');
  }
  final names = <String>{};
  final lines = <String>[];
  for (final c in cals) {
    final n = mrcaOf(rooted, c.tips);
    if (n == null || n.isTip) throw ArgumentError('Calibration "${c.name}": its tips are not in the tree.');
    var name = c.name.replaceAll(RegExp(r'[^A-Za-z0-9_]'), '_');
    if (name.isEmpty || RegExp(r'^\d').hasMatch(name)) name = 'n_$name';
    while (!names.add(name)) {
      name = '${name}_';
    }
    // The MRCA is named by two tips on either side of it.
    final a = n.children.first.tips.first.name, b = n.children.last.tips.first.name;
    lines.add('mrca $name $a $b;');
    if (c.fixed) {
      lines.add('fixage taxon=$name age=${fmtAge(c.minAge!)};');
    } else {
      lines.add('constrain taxon=$name${c.minAge != null ? ' min_age=${fmtAge(c.minAge!)}' : ''}${c.maxAge != null ? ' max_age=${fmtAge(c.maxAge!)}' : ''};');
    }
  }
  String len(double v) => v.isNaN || v < 0 ? '0' : v.toStringAsPrecision(10).replaceFirst(RegExp(r'\.?0+$'), '');
  String w(TreeNode n) => n.isTip ? '${n.name}:${len(n.length ?? 0)}' : '(${n.children.map(w).join(',')})${n.parent == null ? '' : ':${len(n.length ?? 0)}'}';
  final method = o.method == R8sMethod.pl ? 'pl' : 'lf';
  final cv = crossValidate && o.method == R8sMethod.pl;
  return [
    '#NEXUS',
    'begin trees;',
    'tree splace = [&R] ${w(rooted)};',
    'end;',
    'begin r8s;',
    'blformat lengths=persite nsites=$nsites ulrate=no round=yes;',
    'collapse;',
    ...lines,
    'set num_time_guesses=${o.timeGuesses} seed=${o.seed};',
    if (cv)
      'divtime method=pl algorithm=tn crossv=yes cvstart=${o.cvStart} cvinc=${o.cvIncrement} cvnum=${o.cvSteps};'
    else ...[
      if (o.method == R8sMethod.pl) 'set smoothing=${smoothing ?? o.smoothing};',
      'divtime method=$method algorithm=tn;',
      'showage;',
      'describe plot=chrono_description;',
      'describe plot=rato_description;',
    ],
    'end;',
    '',
  ].join('\n');
}

/// One smoothing value tried by the cross-validation.
class R8sCvRow {
  R8sCvRow(this.smoothing, this.chiSquare, this.ok);
  final double smoothing;
  final double chiSquare;
  final bool ok;
}

/// The cross-validation table and its optimum (smoothing), from r8s's log.
({List<R8sCvRow> rows, double? optimum}) parseR8sCrossValidation(String log) {
  final rows = <R8sCvRow>[];
  for (final m in RegExp(r'^\s*(-?[\d.]+)\s+([\d.e+]+)\s+([\d.]+)\s+([\d.]+)\s+\((Good|Failed)\)', multiLine: true).allMatches(log)) {
    rows.add(R8sCvRow(double.parse(m.group(2)!), double.parse(m.group(4)!), m.group(5) == 'Good'));
  }
  final opt = RegExp(r'Optimum:\s*(-?[\d.]+)\s+([\d.e+]+)').firstMatch(log);
  return (rows: rows, optimum: opt == null ? null : double.tryParse(opt.group(2)!));
}

class R8sResult {
  R8sResult({this.chronogram, this.ratogram, required this.passed, this.method, this.rateMean, this.rateRatio});

  /// Newick with branch lengths in Ma (`describe plot=chrono_description`).
  final String? chronogram;

  /// Newick with branch lengths as rates.
  final String? ratogram;

  /// Every optimisation passed the gradient check.
  final bool passed;

  /// The method the ages come from, as r8s says it (`Penalized
  /// likelihood`, `Langley-Fitch (clock)`): when PL fails, r8s keeps the
  /// clock's ages from its first step.
  final String? method;

  /// Mean rate (substitutions per site per Ma) and max/min ratio.
  final double? rateMean, rateRatio;
}

R8sResult parseR8s(String log) {
  String? tree(String title) {
    final i = log.indexOf('[$title of tree');
    if (i < 0) return null;
    return RegExp(r'tree\s+\S+\s*=\s*(\(.*?;)', dotAll: true).firstMatch(log.substring(i))?.group(1)?.replaceAll(RegExp(r'\s+'), '');
  }

  final results = RegExp(r'^\s*((?:PASSED|FAILED\(\d\))\s*)+$', multiLine: true).allMatches(log).toList();
  final passed = results.isNotEmpty && !results.last.group(0)!.contains('FAILED');
  return R8sResult(
    chronogram: tree('TREE DESCRIPTION'),
    ratogram: tree('RATO DESCRIPTION') ?? tree('RATE DESCRIPTION'),
    passed: passed,
    method: RegExp(r'Reconstruction method:\s*(.+)').allMatches(log).lastOrNull?.group(1)?.trim(),
    rateMean: double.tryParse(RegExp(r'Mean\s*=\s*([\d.eE+-]+)').allMatches(log).lastOrNull?.group(1) ?? ''),
    rateRatio: double.tryParse(RegExp(r'Ratio\s*=\s*([\d.eE+-]+)').allMatches(log).lastOrNull?.group(1) ?? ''),
  );
}

/// The age of the root of a chronogram (Newick with lengths in Ma).
double? rootAge(String newick) {
  try {
    final t = parseNewick(newick);
    var best = 0.0;
    void walk(TreeNode n, double d) {
      if (n.isTip) best = math.max(best, d);
      for (final c in n.children) {
        walk(c, d + (c.length ?? 0));
      }
    }

    walk(t, 0);
    return best;
  } catch (_) {
    return null;
  }
}
