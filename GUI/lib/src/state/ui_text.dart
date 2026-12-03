/// A message of the controller shown in the interface: the interface writes
/// [key] with [args] in the user's language; [en] is the English text, for
/// the log, project files and any key it does not know.
class UiText {
  const UiText(this.key, this.en, [this.args = const []]);

  /// A text with no translation (an error message, a file name).
  const UiText.plain(this.en)
      : key = '',
        args = const [];

  final String key;
  final String en;
  final List<String> args;

  String arg(int i) => i < args.length ? args[i] : '';
  int intArg(int i) => int.tryParse(arg(i)) ?? 0;

  Map<String, dynamic> toJson() => {if (key.isNotEmpty) 'key': key, 'en': en, if (args.isNotEmpty) 'args': args};

  /// Also reads the plain strings of older projects.
  factory UiText.fromJson(Object? j) {
    if (j is Map) {
      return UiText('${j['key'] ?? ''}', '${j['en'] ?? ''}', [for (final a in (j['args'] as List?) ?? const []) '$a']);
    }
    return UiText.plain('${j ?? ''}');
  }

  @override
  String toString() => en;

  @override
  bool operator ==(Object other) => other is UiText && other.key == key && other.en == en && _same(other.args, args);

  @override
  int get hashCode => Object.hash(key, en, Object.hashAll(args));

  static bool _same(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}
