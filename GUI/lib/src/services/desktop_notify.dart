import 'dart:io';

import 'package:path/path.dart' as p;

/// A notice of the operating system (when SPLACE is minimised or behind
/// another window and a long analysis ends), with what every system has:
/// a Windows toast through PowerShell (shown as "SPLACE" with its icon:
/// the name is registered for the user, under HKCU, no administrator
/// needed), `osascript` on macOS and `notify-send` on Linux. Nothing is
/// installed; a failure is silent.
///
/// [title] (the step and how it ended), [body] (the summary of the run),
/// [attribution] (version and time), [failed] (an error sound and mark).
Future<void> showDesktopNotification({required String title, String body = '', String attribution = '', bool failed = false}) async {
  try {
    final icon = _appIcon();
    if (Platform.isWindows) {
      // The texts go in through the environment, never into the script.
      const script = r'''
$id = 'SPLACE.App'
$key = "HKCU:\Software\Classes\AppUserModelId\$id"
if (-not (Test-Path $key)) { New-Item -Path $key -Force | Out-Null }
Set-ItemProperty -Path $key -Name DisplayName -Value 'SPLACE'
if ($env:SPLACE_NOTIFY_ICON) { Set-ItemProperty -Path $key -Name IconUri -Value $env:SPLACE_NOTIFY_ICON }
[Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime] > $null
[Windows.Data.Xml.Dom.XmlDocument, Windows.Data.Xml.Dom.XmlDocument, ContentType = WindowsRuntime] > $null
function E($s) { [System.Security.SecurityElement]::Escape($s) }
$logo = ''
if ($env:SPLACE_NOTIFY_ICON) { $logo = "<image placement='appLogoOverride' hint-crop='circle' src='" + (E ([System.Uri]$env:SPLACE_NOTIFY_ICON).AbsoluteUri) + "'/>" }
$body = ''
if ($env:SPLACE_NOTIFY_BODY) { $body = "<text>" + (E $env:SPLACE_NOTIFY_BODY) + "</text>" }
$attr = ''
if ($env:SPLACE_NOTIFY_ATTR) { $attr = "<text placement='attribution'>" + (E $env:SPLACE_NOTIFY_ATTR) + "</text>" }
$sound = 'ms-winsoundevent:Notification.Default'
if ($env:SPLACE_NOTIFY_FAILED -eq '1') { $sound = 'ms-winsoundevent:Notification.Looping.Alarm2' }
$xml = New-Object Windows.Data.Xml.Dom.XmlDocument
$xml.LoadXml("<toast><visual><binding template='ToastGeneric'><text>" + (E $env:SPLACE_NOTIFY_TITLE) + "</text>$body$attr$logo</binding></visual><audio src='$sound' loop='false'/></toast>")
[Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier($id).Show([Windows.UI.Notifications.ToastNotification]::new($xml))
''';
      await Process.run(
        'powershell.exe',
        ['-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-Command', script],
        environment: {
          'SPLACE_NOTIFY_TITLE': title,
          'SPLACE_NOTIFY_BODY': body,
          'SPLACE_NOTIFY_ATTR': attribution,
          'SPLACE_NOTIFY_ICON': icon ?? '',
          'SPLACE_NOTIFY_FAILED': failed ? '1' : '0',
        },
      );
    } else if (Platform.isMacOS) {
      await Process.run('osascript', [
        '-e', 'on run argv',
        '-e', 'display notification (item 2 of argv) with title "SPLACE" subtitle (item 1 of argv) sound name (item 3 of argv)',
        '-e', 'end run',
        title,
        [body, attribution].where((s) => s.isNotEmpty).join('\n'),
        failed ? 'Basso' : 'Glass',
      ]);
    } else if (Platform.isLinux) {
      await Process.run('notify-send', [
        '-a', 'SPLACE',
        '-u', failed ? 'critical' : 'normal',
        if (icon != null) ...['-i', icon],
        title,
        [body, attribution].where((s) => s.isNotEmpty).join('\n'),
      ]);
    }
  } catch (_) {
    // No notifier on this system: the result is still in the app.
  }
}

/// The app icon inside the installed app (Flutter's assets), if found.
String? _appIcon() {
  final exe = File(Platform.resolvedExecutable).parent.path;
  for (final dir in [
    p.join(exe, 'data', 'flutter_assets'),
    p.join(exe, '..', 'Frameworks', 'App.framework', 'Resources', 'flutter_assets'),
  ]) {
    final f = File(p.join(dir, 'assets', 'images', 'app_icon.png'));
    if (f.existsSync()) return p.normalize(f.absolute.path);
  }
  return null;
}
