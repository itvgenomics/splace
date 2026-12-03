import 'dart:io';

import 'package:path/path.dart' as p;

/// Files shown by widgets that redraw often (every progress tick of any
/// task): read once and kept until the file changes, so a redraw costs a
/// `stat`, not a read of the whole tree or a walk of a folder.
class FileCache {
  FileCache._();

  static final _texts = <String, ({DateTime modified, int size, String text})>{};
  static final _listings = <String, ({DateTime modified, Object? stamp, List<String> files})>{};
  static const _max = 64;

  static void _trim(Map<String, Object?> m) {
    if (m.length > _max) m.remove(m.keys.first);
  }

  /// The text of [path] ('' when it is missing or unreadable).
  static String text(String path) {
    final f = File(path);
    final FileStat st;
    try {
      st = f.statSync();
    } on FileSystemException {
      return '';
    }
    if (st.type == FileSystemEntityType.notFound) return '';
    final c = _texts[path];
    if (c != null && c.modified == st.modified && c.size == st.size) return c.text;
    try {
      final text = f.readAsStringSync();
      _texts[path] = (modified: st.modified, size: st.size, text: text);
      _trim(_texts);
      return text;
    } on FileSystemException {
      return '';
    }
  }

  /// The files under [dir], relative and sorted; listed again when the
  /// folder changes or [stamp] (e.g. the run's status) does.
  static List<String> listing(String dir, {Object? stamp}) {
    final d = Directory(dir);
    final FileStat st;
    try {
      st = d.statSync();
    } on FileSystemException {
      return const [];
    }
    if (st.type == FileSystemEntityType.notFound) return const [];
    final c = _listings[dir];
    if (c != null && c.modified == st.modified && c.stamp == stamp) return c.files;
    try {
      final files = d.listSync(recursive: true).whereType<File>().map((f) => p.relative(f.path, from: dir)).toList()..sort();
      _listings[dir] = (modified: st.modified, stamp: stamp, files: files);
      _trim(_listings);
      return files;
    } on FileSystemException {
      return const [];
    }
  }
}
