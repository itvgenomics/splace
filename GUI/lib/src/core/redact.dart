/// Secrets that must never reach the activity log (which is saved inside
/// project files that users share): API keys in request URLs.
library;

final _secretParam = RegExp(r'\b(api_key|apikey|access_token|token)=([^&\s"' "'" r'#]+)', caseSensitive: false);

/// [text] with the values of key-like URL parameters hidden.
String redactSecrets(String text) => text.replaceAllMapped(_secretParam, (m) => '${m[1]}=***');

const _secretKeys = {'api_key', 'apikey', 'access_token', 'token'};

/// [uri] without key-like query parameters (for error messages).
Uri redactUri(Uri uri) {
  if (!uri.hasQuery) return uri;
  final params = {
    for (final e in uri.queryParametersAll.entries) e.key: _secretKeys.contains(e.key.toLowerCase()) ? ['***'] : e.value,
  };
  return uri.replace(queryParameters: params);
}
