/// The rules for names, the same as the server's. `spec/names.json` holds the cases both must pass.
library;

// Matches count as somebody's ID and become "*". The order matters: a UUID is also a long token.
final _ids = [
  RegExp('[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}', caseSensitive: false),
  RegExp('(?=[A-Za-z0-9_-]*[0-9])[A-Za-z0-9_-]{20,}'),
  RegExp('(?=[a-f]*[0-9])[0-9a-f]{8,}', caseSensitive: false),
  RegExp('[0-9](?:[ ._/-]*[0-9]){4,}'),
];
final _screen = RegExp(r'^(?=[ _.-]*[A-Za-z0-9/*])[A-Za-z0-9 _./*-]{1,128}$');
final _event = RegExp(r'^[a-z0-9_][a-z0-9_-]{0,63}$');
final _refusedInEvent = RegExp(
  '^js_(error|rejection|warning)_|[0-9]{5}|(?=[a-f]*[0-9])[0-9a-f]{8}|(?=[a-z]*[0-9])[a-z0-9]{20}',
);
final _key = RegExp(r'^mnd_app_[A-Za-z0-9_-]{32}$');

/// The screen name to send, or null when the server would refuse it.
String? screenName(String name) {
  final trimmed = name.trim();
  // Checked first, so that no pattern below runs on a text of unlimited length.
  if (!_screen.hasMatch(trimmed)) return null;
  return _ids.fold<String>(trimmed, (text, id) => text.replaceAll(id, '*'));
}

/// The event name to send, or null when the server would refuse it.
String? eventName(String name) {
  final lower = name.toLowerCase();
  return _event.hasMatch(lower) && !_refusedInEvent.hasMatch(lower) ? lower : null;
}

bool isKey(String key) => _key.hasMatch(key);

/// A screen name from a router's pattern, never from the filled-in address: `/user/:id` becomes `/user/*`.
String routeName(String pattern) => pattern.split('/').map((part) => part.startsWith(':') ? '*' : part).join('/');
