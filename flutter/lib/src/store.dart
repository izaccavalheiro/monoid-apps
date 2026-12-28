import 'dart:convert';
import 'dart:io';

import 'protocol.dart';

const waitingFile = 'queue.json';
const usageFile = 'usage.json';

/// The two files of the opt-ins. It writes one after another, and only the newest value of each, so that a slow write
/// can never bring back what a later opt-out deleted. Every failure is ignored: the app must never notice this.
class Store {
  Store(Directory parent) : _folder = Directory('${parent.path}/website.monoid');

  final Directory _folder;
  final _next = <String, String?>{};
  Future<void>? _writing;

  File _file(String name) => File('${_folder.path}/$name');

  /// Null deletes the file.
  void put(String name, Object? value) {
    _next[name] = value == null ? null : jsonEncode(value);
    _writing ??= _write();
  }

  /// For the tests.
  Future<void> get written async => _writing;

  Future<void> _write() async {
    while (_next.isNotEmpty) {
      final name = _next.keys.first;
      final value = _next.remove(name);
      try {
        if (value == null) {
          for (final file in [_file(name), _file('$name.new')]) {
            if (await file.exists()) await file.delete();
          }
          // Works only when the folder is empty.
          if (await _folder.exists()) await _folder.delete();
        } else {
          await _folder.create(recursive: true);
          // Written beside the old one and swapped, so that a crash leaves one whole file.
          final next = _file('$name.new');
          await next.writeAsString(value, flush: true);
          await next.rename(_file(name).path);
        }
      } on Object {
        // Nothing useful can be done about it.
      }
    }
    // In the same step as the last look at `_next`, so that no value put in between is left behind.
    _writing = null;
  }

  /// What was stored, or null when there is nothing, or nothing that makes sense.
  Future<T?> read<T>(String name, T Function(Json) parse) async {
    try {
      return parse(jsonDecode(await _file(name).readAsString()) as Json);
    } on Object {
      return null;
    }
  }
}
