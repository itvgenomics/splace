import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../l10n/app_localizations.dart';
import 'services/desktop_notify.dart';
import 'services/window_title.dart';
import 'state/project_controller.dart';
import 'ui/chrome/project_actions.dart';
import 'ui/common.dart';
import 'ui/fa.dart';
import 'ui/shell.dart';
import 'ui/theme.dart';
import 'ui/ui_text_l10n.dart';
import 'ui/widgets/dialogs.dart';

class SplaceApp extends StatefulWidget {
  const SplaceApp({super.key, this.controller, this.openFile});

  /// Injected in tests; otherwise the app owns its controller.
  final ProjectController? controller;

  /// Project file (`.splc`) to open at start.
  final String? openFile;

  @override
  State<SplaceApp> createState() => _SplaceAppState();
}

class _SplaceAppState extends State<SplaceApp> {
  late ProjectController controller = (widget.controller ?? ProjectController(settingsFile: ProjectController.defaultSettingsFile))
    ..newProjectHandler = _newProject
    ..openProjectHandler = _openProject
    ..onTaskDone = _taskDone;

  final _navigator = GlobalKey<NavigatorState>();

  /// Closing the window asks first when work would be lost.
  late final _lifecycle = AppLifecycleListener(
    onExitRequested: _confirmExit,
    // Minimised or behind another window: a long task that ends then is
    // announced by the system.
    onStateChange: (s) => controller.appActive = s == AppLifecycleState.resumed,
  );

  /// The system notice of a task that ended while the window was away:
  /// which step, done or failed.
  void _taskDone(String label, TaskModal? modal, bool failed, Duration took) {
    final kind = modal?.kind;
    final ctx = _navigator.currentContext;
    if (ctx == null || _testing) return;
    final l10n = AppLocalizations.of(ctx);
    final step = switch (kind) {
      ModalKind.alignment => '4 · ${l10n.step5}',
      ModalKind.trimming => '4d · ${l10n.panelTrimal}',
      ModalKind.saturation => '5 · ${l10n.step6}',
      ModalKind.matrix => '6 · ${l10n.step7}',
      ModalKind.iqtree => '7 · IQ-TREE',
      ModalKind.raxml => '7 · RAxML-NG',
      ModalKind.bothTrees => '7 · IQ-TREE + RAxML-NG',
      ModalKind.mrbayes => '7 · MrBayes',
      ModalKind.delimitation => '7f · ${l10n.delimTitle}',
      ModalKind.dating => '7g · ${l10n.datingTitle}',
      ModalKind.ncbiSearch => '1 · ${l10n.progressSearchTitle}',
      ModalKind.ncbiFetch => '1 · ${l10n.progressFetchTitle}',
      ModalKind.taxonomy => '2b · ${l10n.taxonomyCardTitle}',
      ModalKind.speciesId => '2a · ${l10n.siCardTitle}',
      ModalKind.exportGenBank => l10n.exportGbRunning,
      null => label,
    };
    // The summary the modal shows (what was done), the time and version.
    final summary = modal?.message == null ? (modal?.result ?? '') : uiText(l10n, modal!.message!);
    final secs = took.inMilliseconds / 1000;
    final time = secs < 60 ? '${secs.toStringAsFixed(1)} s' : '${took.inMinutes} min ${took.inSeconds % 60} s';
    unawaited(showDesktopNotification(
      title: failed ? l10n.notifyFailed(step) : l10n.notifyDone(step),
      body: failed ? (summary.isEmpty ? l10n.notifySeeLog : '$summary\n${l10n.notifySeeLog}') : summary,
      attribution: 'SPLACE v$appVersion · $time',
      failed: failed,
    ));
  }

  /// Keeps the unsaved state every few minutes (see
  /// [ProjectFileX.autosave]); not under `flutter test`.
  Timer? _autosave;
  static final _testing = Platform.environment.containsKey('FLUTTER_TEST');

  @override
  void initState() {
    super.initState();
    _lifecycle;
    // A project file given on the command line (double-click on a .splc).
    final file = widget.openFile;
    if (file != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _openProject(file));
    } else if (!_testing) {
      WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_offerRecovery()));
    }
    if (!_testing) {
      // Project folders let go of before (closed window, files in use).
      unawaited(pruneReleasedProjects(controller.documentsDir).then((n) {
        if (n > 0) controller.log('Deleted $n folder(s) of closed projects');
      }, onError: (Object _) {}));
    }
    if (!_testing) {
      _autosave = Timer.periodic(const Duration(minutes: 2), (_) {
        unawaited(controller.autosave(appVersion: appVersion).catchError((Object e) {
          controller.log('Autosave failed: $e', level: LogLevel.warn);
        }));
      });
    }
  }

  /// Asked when the window is closed: save, close without saving, or stay.
  /// A running step is stopped before closing (its programs would go on).
  Future<AppExitResponse> _confirmExit() async {
    final c = controller;
    final context = _navigator.currentContext;
    if ((!c.unsaved.value && !c.busy) || context == null) {
      if (!c.unsaved.value) {
        c.dropAutosave();
        c.releaseWorkDir(now: false);
      }
      return AppExitResponse.exit;
    }
    final l10n = context.l10n;
    final choice = await showDialog<String>(
      context: context,
      builder: (context) => SplaceDialog(
        icon: FA.triangleExclamation,
        title: l10n.exitTitle,
        actions: [
          DialogCancelButton(onPressed: () => Navigator.pop(context)),
          OutlinedButton(
            onPressed: () => Navigator.pop(context, 'discard'),
            child: Text(c.unsaved.value ? l10n.exitDiscard : l10n.exitClose),
          ),
          if (c.unsaved.value && !c.busy) FilledButton(onPressed: () => Navigator.pop(context, 'save'), child: Text(l10n.exitSave)),
        ],
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (c.unsaved.value) Text(l10n.exitUnsaved),
          if (c.busy) ...[
            if (c.unsaved.value) const SizedBox(height: 8),
            Text(l10n.exitBusy(c.busyTask ?? '')),
          ],
        ]),
      ),
    );
    switch (choice) {
      case 'save':
        final ctx = _navigator.currentContext;
        if (ctx == null || !ctx.mounted) return AppExitResponse.cancel;
        return await saveProjectAction(ctx) ? AppExitResponse.exit : AppExitResponse.cancel;
      case 'discard':
        if (c.busy) c.cancelTask();
        c.dropAutosave();
        c.releaseWorkDir(now: false);
        return AppExitResponse.exit;
      default:
        return AppExitResponse.cancel;
    }
  }

  /// At start: a project left unsaved (closed window, crash) can be
  /// recovered from its autosave.
  Future<void> _offerRecovery() async {
    final List<Autosave> found;
    try {
      found = await findAutosaves(controller.documentsDir);
    } catch (_) {
      return;
    }
    final context = _navigator.currentContext;
    if (found.isEmpty || context == null || !context.mounted) return;
    final a = found.first;
    final l10n = context.l10n;
    final when = '${a.time.toLocal()}'.substring(0, 16);
    final recover = await confirmDialog(
      context,
      title: l10n.recoverTitle,
      body: l10n.recoverBody(when, '${a.records + a.files}'),
      body2: a.dir,
      confirm: l10n.recoverOpen,
      cancel: l10n.recoverDiscard,
      danger: false,
      icon: FA.rotateLeft,
    );
    if (recover) {
      final next = _fresh();
      if (!controller.toolsChecked) unawaited(next.detectTools());
      if (await next.recoverAutosave(a.dir)) {
        _replace(next);
      } else {
        next.dispose();
      }
    } else {
      try {
        await File(p.join(a.dir, '.splace', 'autosave.json')).delete();
      } on FileSystemException {
        // Gone already.
      }
      // Not recovered: its folder goes too.
      if (markProjectReleased(controller.documentsDir, a.dir)) {
        unawaited(Directory(a.dir).delete(recursive: true).then((_) {}, onError: (Object _) {}));
      }
    }
  }

  /// "New project": a fresh controller (empty analysis, new project folder)
  /// with the tools already found, so nothing has to be detected again; the
  /// shell is rebuilt for it (its key is the controller).
  void _newProject() => _replace(_fresh());

  /// A fresh controller with the same settings and the tools already found,
  /// so nothing has to be detected again.
  ProjectController _fresh() {
    final old = controller;
    return ProjectController(settingsFile: old.settingsFile, locator: old.locator, autoDetectTools: false)
      ..tools = Map.of(old.tools)
      ..toolsChecked = old.toolsChecked
      ..python = old.python
      ..splashVisible = false
      ..newProjectHandler = _newProject
      ..openProjectHandler = _openProject
      ..onTaskDone = _taskDone;
  }

  /// The shell is rebuilt for [next] (its key is the controller).
  void _replace(ProjectController next) {
    final old = controller;
    setState(() => controller = next);
    // The project left: its folder goes (unless it has an autosave).
    old.releaseWorkDir();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (widget.controller == null || !identical(old, widget.controller)) old.dispose();
    });
  }

  /// "Open project": the file is read into a fresh controller, which
  /// replaces this one once it is ready; if it cannot be read, the current
  /// project stays and the error goes to its log.
  Future<void> _openProject(String file) async {
    final old = controller;
    final next = _fresh();
    // Tools of a project opened at start are detected as usual.
    if (!old.toolsChecked) unawaited(next.detectTools());
    old.showBusy('Opening project');
    final ok = await next.openProject(file);
    old.showBusy(null);
    if (ok) {
      _replace(next);
    } else {
      for (final e in next.logs.where((e) => e.level == LogLevel.error)) {
        old.log(e.message, error: true);
      }
      next.dispose();
    }
  }

  @override
  void dispose() {
    _autosave?.cancel();
    _lifecycle.dispose();
    if (!identical(controller, widget.controller)) controller.dispose();
    super.dispose();
  }


  @override
  Widget build(BuildContext context) {
    return ProjectScope(
      controller: controller,
      child: ListenableBuilder(
        listenable: controller,
        builder: (context, _) => MaterialApp(
          navigatorKey: _navigator,
          title: 'SPLACE',
          debugShowCheckedModeBanner: false,
          theme: buildSplaceTheme(Brightness.light, compact: controller.compact),
          darkTheme: buildSplaceTheme(Brightness.dark, compact: controller.compact),
          themeMode: controller.themeMode,
          // Text size slider of the settings popover (16 px = 100%).
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(controller.fontSize / 16)),
            child: _WindowTitle(controller: controller, child: child!),
          ),
          locale: controller.locale,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: SplaceShell(key: ObjectKey(controller)),
        ),
      ),
    );
  }
}

/// The title bar of the window: the project file (full path) and whether
/// it is saved, e.g. `D:\\data\\fish.splc · saved — SPLACE` or
/// `● D:\\data\\fish.splc · unsaved changes — SPLACE`.
class _WindowTitle extends StatelessWidget {
  const _WindowTitle({required this.controller, required this.child});
  final ProjectController controller;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return ListenableBuilder(
      listenable: Listenable.merge([controller, controller.unsaved]),
      builder: (context, child) {
        final file = controller.projectFile;
        final edited = controller.unsaved.value;
        final title = file == null
            ? (edited ? '● ${l10n.windowTitleNew} — SPLACE' : 'SPLACE')
            : edited
                ? '● $file · ${l10n.windowTitleUnsaved} — SPLACE'
                : '$file · ${l10n.windowTitleSaved} — SPLACE';
        unawaited(setWindowTitle(title, file: file, edited: edited));
        return child!;
      },
      child: child,
    );
  }
}
