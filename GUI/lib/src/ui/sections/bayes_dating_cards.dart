import 'package:flutter/material.dart';

import '../../core/bayes_dating.dart';
import '../../services/tool_locator.dart';
import '../../state/project_controller.dart';
import '../common.dart';
import '../fa.dart';
import '../theme.dart';
import '../widgets/file_cache.dart';
import '../widgets/kit.dart';

Widget _missing(BuildContext context, ProjectController c, ExternalTool tool) => c.toolsChecked && c.tools[tool] == null
    ? Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: TonePanel(
          tone: PanelTone.warn,
          child: Text('${context.l10n.toolMissing(tool.label)} — ${tool.installHint}', style: const TextStyle(fontSize: 13)),
        ),
      )
    : const SizedBox.shrink();

/// Step 7d — Bayesian inference with MrBayes on the supermatrix.
class MrBayesCard extends StatefulWidget {
  const MrBayesCard({super.key});

  @override
  State<MrBayesCard> createState() => _MrBayesCardState();
}

class _MrBayesCardState extends State<MrBayesCard> {
  MrBayesModels _models = MrBayesModels.modelFinder;
  String _fixed = 'GTR+I+G';
  double _gens = 1000000, _runs = 2, _chains = 4, _freq = 1000, _burnin = 0.25;
  bool _stop = false;
  final _seed = TextEditingController(text: '12345');

  @override
  void initState() {
    super.initState();
    // A project opened from a file: the settings of its last MrBayes run.
    final o = ProjectScope.read(context).treeRuns.where((r) => r.mrbayes != null).firstOrNull?.mrbayes;
    if (o != null) {
      _models = o.models;
      _fixed = mrbayesFixedModels.contains(o.fixedModel) ? o.fixedModel : 'GTR+I+G';
      _gens = o.generations.toDouble();
      _runs = o.runs.toDouble();
      _chains = o.chains.toDouble();
      _freq = o.sampleFreq.toDouble();
      _burnin = o.burnin;
      _stop = o.stopRule;
      _seed.text = '${o.seed}';
    }
  }

  @override
  void dispose() {
    _seed.dispose();
    super.dispose();
  }

  MrBayesOptions get _options => MrBayesOptions(
        models: _models,
        fixedModel: _fixed,
        generations: _gens.round(),
        runs: _runs.round(),
        chains: _chains.round(),
        sampleFreq: _freq.round(),
        burnin: _burnin,
        stopRule: _stop,
        seed: int.tryParse(_seed.text.trim()) ?? 12345,
      );

  @override
  Widget build(BuildContext context) {
    final c = ProjectScope.of(context);
    final l10n = context.l10n;
    final o = _options;
    return OptionCard(
      badge: '7d',
      title: 'MrBayes ${c.tools[ExternalTool.mrbayes]?.version ?? ''}',
      info: l10n.mrbayesInfo,
      footer: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const SizedBox(height: 12),
        PreviewBox(label: l10n.commandPreview, text: c.mrbayesCommandPreview(o), maxHeight: 120),
        const SizedBox(height: 16),
        PrimaryButton(
          label: l10n.runMrbayes,
          icon: FA.play,
          expand: true,
          onPressed: c.busy || c.tools[ExternalTool.mrbayes] == null ? null : () => c.runMrBayes(_options),
        ),
      ]),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _missing(context, c, ExternalTool.mrbayes),
        Kicker(l10n.mrbayesModelsHeading),
        const SizedBox(height: 8),
        AutoGrid(minItemWidth: 320, equalHeight: true, children: [
          RadioCard<MrBayesModels>(
            value: MrBayesModels.modelFinder,
            group: _models,
            onChanged: (v) => setState(() => _models = v),
            title: l10n.mrbayesModelFinder,
            subtitle: l10n.mrbayesModelFinderBody,
          ),
          RadioCard<MrBayesModels>(
            value: MrBayesModels.fixed,
            group: _models,
            onChanged: (v) => setState(() => _models = v),
            title: l10n.mrbayesFixed,
            subtitle: l10n.mrbayesFixedBody,
          ),
        ]),
        const SizedBox(height: 12),
        AutoGrid(minItemWidth: 200, children: [
          if (_models == MrBayesModels.fixed)
            Field(
              label: l10n.substitutionModel,
              child: DropdownButtonFormField<String>(
                icon: dropdownChevron,
                initialValue: _fixed,
                isExpanded: true,
                items: [for (final m in mrbayesFixedModels) DropdownMenuItem(value: m, child: Text(m))],
                onChanged: (v) => setState(() => _fixed = v!),
              ),
            ),
          Field(
            label: l10n.mrbayesGenerations,
            child: NumberField(value: _gens, min: 10000, max: 100000000, step: 100000, width: double.infinity, onChanged: (v) => setState(() => _gens = v)),
          ),
          Field(
            label: l10n.mrbayesRuns,
            info: l10n.mrbayesRunsInfo,
            child: NumberField(value: _runs, min: 1, max: 8, width: double.infinity, onChanged: (v) => setState(() => _runs = v)),
          ),
          Field(
            label: l10n.mrbayesChains,
            child: NumberField(value: _chains, min: 1, max: 16, width: double.infinity, onChanged: (v) => setState(() => _chains = v)),
          ),
          Field(
            label: l10n.mrbayesSampleFreq,
            child: NumberField(value: _freq, min: 10, max: 100000, step: 100, width: double.infinity, onChanged: (v) => setState(() => _freq = v)),
          ),
          Field(
            label: l10n.mrbayesBurnin,
            child: NumberField(value: _burnin, min: 0, max: 0.9, step: 0.05, decimals: 2, width: double.infinity, onChanged: (v) => setState(() => _burnin = v)),
          ),
          Field(label: l10n.seed, child: TextField(controller: _seed, keyboardType: TextInputType.number, onChanged: (_) => setState(() {}))),
        ]),
        const SizedBox(height: 12),
        CheckCard(value: _stop, onChanged: (v) => setState(() => _stop = v), title: l10n.mrbayesStopRule, subtitle: l10n.mrbayesStopRuleBody('0.01')),
      ]),
    );
  }
}

/// Step 7g — molecular dating of a tree with MCMCtree or r8s, with
/// calibrations of nodes (each node is the most recent common ancestor of
/// two tips).
class DatingCard extends StatefulWidget {
  const DatingCard({super.key, this.onViewTree});
  final VoidCallback? onViewTree;

  @override
  State<DatingCard> createState() => _DatingCardState();
}

enum _Program { mcmctree, r8s }

class _DatingCardState extends State<DatingCard> {
  _Program _program = _Program.mcmctree;
  TreeRun? _source;
  // MCMCtree
  ClockModel _clock = ClockModel.independent;
  int _model = 4;
  bool _approx = true;
  double _burnin = 20000, _freq = 100, _samples = 20000, _unit = 100;
  final _rootMax = TextEditingController();
  // r8s
  R8sMethod _method = R8sMethod.pl;
  bool _cv = true;
  double _smoothing = 1;
  final _seed = TextEditingController(text: '12345');

  @override
  void initState() {
    super.initState();
    final c = ProjectScope.read(context);
    final last = c.datingRuns.firstOrNull;
    if (last?.r8s case final o?) {
      _program = _Program.r8s;
      _method = o.method;
      _cv = o.crossValidate;
      _smoothing = o.smoothing;
      _seed.text = '${o.seed}';
    }
    if (last?.mcmctree case final o?) {
      _clock = o.clock;
      _model = o.model;
      _approx = o.approximate;
      _burnin = o.burnin.toDouble();
      _freq = o.sampleFreq.toDouble();
      _samples = o.samples.toDouble();
      _unit = o.timeUnit;
      if (o.rootMaxAge != null) _rootMax.text = fmtAge(o.rootMaxAge!);
      _seed.text = '${o.seed}';
    }
  }

  @override
  void dispose() {
    _rootMax.dispose();
    _seed.dispose();
    super.dispose();
  }

  Future<void> _run(ProjectController c, TreeRun source) {
    final seed = int.tryParse(_seed.text.trim()) ?? 12345;
    if (_program == _Program.r8s) {
      return c.runDating(source: source, r8s: R8sOptions(method: _method, crossValidate: _cv, smoothing: _smoothing, seed: seed));
    }
    return c.runDating(
      source: source,
      mcmctree: McmctreeOptions(
        clock: _clock,
        model: _model,
        approximate: _approx,
        burnin: _burnin.round(),
        sampleFreq: _freq.round(),
        samples: _samples.round(),
        timeUnit: _unit,
        rootMaxAge: double.tryParse(_rootMax.text.trim().replaceAll(',', '.')),
        seed: seed,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = ProjectScope.of(context);
    final l10n = context.l10n;
    final t = context.tokens;
    final runs = c.datableRuns;
    final source = runs.contains(_source) ? _source! : runs.firstOrNull;
    final cals = c.calibrations;
    final rootCalibrated = source != null && cals.any((x) => x.valid && x.tips.length >= 2 && c.isRootCalibration(x));
    final hasMax = cals.any((x) => x.valid && (x.fixed || x.maxAge != null));
    final rootMax = double.tryParse(_rootMax.text.trim().replaceAll(',', '.'));
    final calibrated = cals.any((x) => x.valid) && (_program == _Program.mcmctree ? (rootCalibrated || rootMax != null) : hasMax);
    final ready = source != null && calibrated && c.tools[_program == _Program.mcmctree ? ExternalTool.mcmctree : ExternalTool.r8s] != null;
    final tool = _program == _Program.mcmctree ? ExternalTool.mcmctree : ExternalTool.r8s;

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      OptionCard(
        badge: '7g',
        title: '${l10n.datingTitle} · MCMCtree · r8s',
        info: l10n.datingInfo,
        footer: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const SizedBox(height: 12),
          if (!calibrated && source != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(_program == _Program.mcmctree ? l10n.datingNeedsMcmctree : l10n.datingNeedsR8s, style: TextStyle(fontSize: 12.5, color: t.textMuted)),
            ),
          PrimaryButton(label: l10n.runDating, icon: FA.play, expand: true, onPressed: c.busy || !ready ? null : () => _run(c, source)),
        ]),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _missing(context, c, tool),
          if (_program == _Program.mcmctree && _approx) _missing(context, c, ExternalTool.baseml),
          if (runs.isEmpty)
            Text(l10n.datingNeedsTree, style: TextStyle(color: t.textFaint))
          else
            Field(
              label: l10n.datingTree,
              child: DropdownButtonFormField<TreeRun>(
                icon: dropdownChevron,
                initialValue: source,
                isExpanded: true,
                items: [
                  for (final r in runs)
                    DropdownMenuItem(value: r, child: Text('${r.engine} · ${r.started.toIso8601String().substring(0, 16).replaceFirst('T', ' ')}', overflow: TextOverflow.ellipsis)),
                ],
                onChanged: (v) => setState(() => _source = v),
              ),
            ),
          const SizedBox(height: 14),
          AutoGrid(minItemWidth: 320, equalHeight: true, children: [
            RadioCard<_Program>(
              value: _Program.mcmctree,
              group: _program,
              onChanged: (v) => setState(() => _program = v),
              title: 'MCMCtree (PAML ${c.tools[ExternalTool.mcmctree]?.version ?? '4.10'})',
              subtitle: l10n.datingMcmctreeBody,
            ),
            RadioCard<_Program>(
              value: _Program.r8s,
              group: _program,
              onChanged: (v) => setState(() => _program = v),
              title: 'r8s 1.81',
              subtitle: l10n.datingR8sBody,
            ),
          ]),
          const SizedBox(height: 16),
          Row(children: [Kicker(l10n.datingCalibrations), const SizedBox(width: 6), InfoDot(l10n.datingCalibrationsInfo)]),
          const SizedBox(height: 8),
          _CalibrationTable(tips: c.datingTips, outgroups: c.concat.outgroups),
          const SizedBox(height: 16),
          if (_program == _Program.mcmctree)
            AutoGrid(minItemWidth: 250, children: [
              Field(
                label: l10n.datingClock,
                child: DropdownButtonFormField<ClockModel>(
                  icon: dropdownChevron,
                  initialValue: _clock,
                  isExpanded: true,
                  items: [
                    DropdownMenuItem(value: ClockModel.strict, child: Text(l10n.datingClockStrict)),
                    DropdownMenuItem(value: ClockModel.independent, child: Text(l10n.datingClockIndependent)),
                    DropdownMenuItem(value: ClockModel.correlated, child: Text(l10n.datingClockCorrelated)),
                  ],
                  onChanged: (v) => setState(() => _clock = v!),
                ),
              ),
              Field(
                label: l10n.substitutionModel,
                child: DropdownButtonFormField<int>(
                  icon: dropdownChevron,
                  initialValue: _model,
                  isExpanded: true,
                  items: [for (final e in mcmctreeModels.entries) DropdownMenuItem(value: e.key, child: Text('${e.value} + G'))],
                  onChanged: (v) => setState(() => _model = v!),
                ),
              ),
              Field(
                label: l10n.datingRootMax,
                info: l10n.datingRootMaxInfo,
                child: TextField(controller: _rootMax, keyboardType: TextInputType.number, decoration: const InputDecoration(hintText: 'Ma'), onChanged: (_) => setState(() {})),
              ),
              Field(
                label: l10n.datingTimeUnit,
                info: l10n.datingTimeUnitInfo,
                child: NumberField(value: _unit, min: 1, max: 1000, step: 10, width: double.infinity, onChanged: (v) => setState(() => _unit = v)),
              ),
              Field(label: l10n.mrbayesBurnin, child: NumberField(value: _burnin, min: 0, max: 10000000, step: 1000, width: double.infinity, onChanged: (v) => setState(() => _burnin = v))),
              Field(label: l10n.mrbayesSampleFreq, child: NumberField(value: _freq, min: 1, max: 100000, step: 10, width: double.infinity, onChanged: (v) => setState(() => _freq = v))),
              Field(label: l10n.datingSamples, child: NumberField(value: _samples, min: 100, max: 1000000, step: 1000, width: double.infinity, onChanged: (v) => setState(() => _samples = v))),
              Field(label: l10n.seed, child: TextField(controller: _seed, keyboardType: TextInputType.number, onChanged: (_) => setState(() {}))),
            ])
          else
            AutoGrid(minItemWidth: 200, children: [
              Field(
                label: l10n.datingR8sMethod,
                child: DropdownButtonFormField<R8sMethod>(
                  icon: dropdownChevron,
                  initialValue: _method,
                  isExpanded: true,
                  items: [
                    DropdownMenuItem(value: R8sMethod.pl, child: Text(l10n.datingR8sPl)),
                    DropdownMenuItem(value: R8sMethod.lf, child: Text(l10n.datingR8sLf)),
                  ],
                  onChanged: (v) => setState(() => _method = v!),
                ),
              ),
              if (_method == R8sMethod.pl && !_cv)
                Field(
                  label: l10n.datingSmoothing,
                  child: NumberField(value: _smoothing, min: 0.01, max: 10000, step: 1, decimals: 2, width: double.infinity, onChanged: (v) => setState(() => _smoothing = v)),
                ),
              Field(label: l10n.seed, child: TextField(controller: _seed, keyboardType: TextInputType.number, onChanged: (_) => setState(() {}))),
            ]),
          const SizedBox(height: 12),
          if (_program == _Program.mcmctree)
            CheckCard(value: _approx, onChanged: (v) => setState(() => _approx = v), title: l10n.datingApproximate, subtitle: l10n.datingApproximateBody)
          else if (_method == R8sMethod.pl)
            CheckCard(value: _cv, onChanged: (v) => setState(() => _cv = v), title: l10n.datingCrossValidate, subtitle: l10n.datingCrossValidateBody),
        ]),
      ),
      if (c.datingRuns.isNotEmpty) ...[
        const SizedBox(height: 14),
        for (final d in c.datingRuns) _DatingRunCard(run: d, onViewTree: widget.onViewTree),
      ],
    ]);
  }
}

/// The calibrations: one row per node (two tips, minimum and maximum ages).
class _CalibrationTable extends StatefulWidget {
  const _CalibrationTable({required this.tips, required this.outgroups});
  final List<String> tips;
  final List<String> outgroups;

  @override
  State<_CalibrationTable> createState() => _CalibrationTableState();
}

class _Row {
  _Row(Calibration c)
      : name = TextEditingController(text: c.name),
        a = c.tips.isNotEmpty ? c.tips.first : null,
        b = c.tips.length > 1 ? c.tips[1] : null,
        min = TextEditingController(text: c.minAge == null ? '' : fmtAge(c.minAge!)),
        max = TextEditingController(text: c.maxAge == null ? '' : fmtAge(c.maxAge!));
  final TextEditingController name, min, max;
  String? a, b;

  double? _num(TextEditingController t) => double.tryParse(t.text.trim().replaceAll(',', '.'));

  Calibration get value => Calibration(name: name.text.trim().isEmpty ? 'node' : name.text.trim(), tips: [?a, ?b], minAge: _num(min), maxAge: _num(max));

  void dispose() {
    name.dispose();
    min.dispose();
    max.dispose();
  }
}

class _CalibrationTableState extends State<_CalibrationTable> {
  late final List<_Row> _rows = [for (final c in ProjectScope.read(context).calibrations) _Row(c)];

  @override
  void dispose() {
    for (final r in _rows) {
      r.dispose();
    }
    super.dispose();
  }

  void _save() => ProjectScope.read(context).setCalibrations([for (final r in _rows) r.value]);

  void _add({bool root = false}) {
    final tips = widget.tips;
    final og = widget.outgroups.where(tips.contains).firstOrNull;
    final ingroup = tips.where((x) => !widget.outgroups.contains(x)).toList();
    final a = root ? (og ?? tips.firstOrNull) : ingroup.firstOrNull;
    final b = root ? (ingroup.lastOrNull ?? tips.lastOrNull) : (ingroup.length > 1 ? ingroup[1] : null);
    setState(() => _rows.add(_Row(Calibration(name: root ? 'root' : 'node${_rows.length + 1}', tips: [?a, ?b]))));
    _save();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final t = context.tokens;
    Widget tip(String? value, ValueChanged<String?> onChanged) => DropdownButtonFormField<String>(
          icon: dropdownChevron,
          initialValue: widget.tips.contains(value) ? value : null,
          isExpanded: true,
          items: [for (final x in widget.tips) DropdownMenuItem(value: x, child: Text(x, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)))],
          onChanged: onChanged,
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (_rows.isEmpty) Text(l10n.datingNoCalibrations, style: TextStyle(fontSize: 13, color: t.textFaint)),
      for (final (i, r) in _rows.indexed)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            SizedBox(
              width: 120,
              child: Field(label: l10n.datingNode, child: TextField(controller: r.name, onChanged: (_) => _save())),
            ),
            const SizedBox(width: 8),
            Expanded(flex: 3, child: Field(label: l10n.datingTipA, child: tip(r.a, (v) => setState(() { r.a = v; _save(); })))),
            const SizedBox(width: 8),
            Expanded(flex: 3, child: Field(label: l10n.datingTipB, child: tip(r.b, (v) => setState(() { r.b = v; _save(); })))),
            const SizedBox(width: 8),
            SizedBox(width: 140, child: Field(label: l10n.datingMin, child: TextField(controller: r.min, keyboardType: TextInputType.number, onChanged: (_) => _save()))),
            const SizedBox(width: 8),
            SizedBox(width: 140, child: Field(label: l10n.datingMax, child: TextField(controller: r.max, keyboardType: TextInputType.number, onChanged: (_) => _save()))),
            const SizedBox(width: 8),
            IconBtn(
              icon: FA.trashCan,
              tooltip: l10n.remove,
              size: 44,
              bordered: true,
              onPressed: () {
                setState(() => _rows.removeAt(i).dispose());
                _save();
              },
            ),
          ]),
        ),
      const SizedBox(height: 4),
      Wrap(spacing: 8, runSpacing: 8, children: [
        ChipButton(label: l10n.datingAddRoot, icon: FA.sitemap, onPressed: widget.tips.length < 2 ? null : () => _add(root: true)),
        ChipButton(label: l10n.datingAddCalibration, icon: FA.plus, onPressed: widget.tips.length < 2 ? null : _add),
      ]),
    ]);
  }
}

class _DatingRunCard extends StatelessWidget {
  const _DatingRunCard({required this.run, this.onViewTree});
  final DatingRun run;
  final VoidCallback? onViewTree;

  @override
  Widget build(BuildContext context) {
    final c = ProjectScope.read(context);
    final l10n = context.l10n;
    final t = context.tokens;
    final d = run;
    final root = d.rootAge;
    final files = FileCache.listing(d.directory, stamp: d.status);
    final summary = [
      if (root != null) l10n.datingRootAge(root.toStringAsFixed(2)),
      if (d.rootLow != null && d.rootHigh != null) l10n.datingHpd(d.rootLow!.toStringAsFixed(2), d.rootHigh!.toStringAsFixed(2)),
      if (d.smoothing != null) '${l10n.datingSmoothing} ${d.smoothing}',
      if (d.mcmctree != null) switch (d.mcmctree!.clock) {
        ClockModel.strict => l10n.datingClockStrict,
        ClockModel.independent => l10n.datingClockIndependent,
        ClockModel.correlated => l10n.datingClockCorrelated,
      },
      if (d.r8s != null) d.r8s!.method == R8sMethod.pl ? l10n.datingR8sPl : l10n.datingR8sLf,
    ].join(' · ');
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: t.surface, borderRadius: BorderRadius.circular(12), border: Border.all(color: t.border), boxShadow: shadowSm),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          StatusDot(state: stepState(d.status)),
          const SizedBox(width: 10),
          Text(d.label, style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14, color: t.text)),
          const SizedBox(width: 10),
          Expanded(child: Text('${d.time} · $summary', overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: t.textMuted))),
          if (d.status == StepStatus.done && d.chronogram != null)
            ChipButton(
              label: l10n.viewTree,
              style: ChipButtonStyle.accent,
              onPressed: () {
                c.viewTree(d.chronogram);
                onViewTree?.call();
              },
            ),
          const SizedBox(width: 8),
          IconBtn(icon: FA.folderOpen, tooltip: l10n.openFolder, size: ChipButton.height, bordered: true, onPressed: () => c.openFolder(d.directory)),
        ]),
        if (d.status == StepStatus.error) ...[
          const SizedBox(height: 8),
          TonePanel(tone: PanelTone.danger, icon: FA.triangleExclamation, child: Text(d.error ?? l10n.runFailed, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600))),
          if (d.tail.isNotEmpty) ...[const SizedBox(height: 8), PreviewBox(label: l10n.runLastLines, text: d.tail.join('\n'), maxHeight: 200)],
        ],
        for (final n in d.notes) ...[
          const SizedBox(height: 8),
          TonePanel(tone: PanelTone.warn, child: Text(n, style: const TextStyle(fontSize: 13))),
        ],
        if (d.calibrations.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text('${l10n.datingCalibrations}: ${[for (final x in d.calibrations) '${x.name} ${x.describe}'].join('; ')}', style: TextStyle(fontSize: 12.5, color: t.textMuted)),
        ],
        if (d.cvRows.isNotEmpty) ...[
          const SizedBox(height: 8),
          PreviewBox(
            label: l10n.datingCrossValidate,
            text: ['smoothing\tchi-square', for (final r in d.cvRows) '${r.smoothing}\t${r.chiSquare}${r.ok ? '' : '\t(failed)'}'].join('\n'),
            maxHeight: 160,
          ),
        ],
        const SizedBox(height: 8),
        PreviewBox(label: l10n.outputFiles, text: files.join('\n'), maxHeight: 140),
      ]),
    );
  }
}
