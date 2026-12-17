import 'dart:convert';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

Future<bool> saveDocument(String name, Uint8List bytes) async =>
    await FilePicker.platform.saveFile(fileName: name, bytes: bytes) != null;

/// Writes the chart PNG to the public Pictures collection without a document picker.
/// Platform failures propagate so the caller never reports a save that did not finish.
Future<String> saveChartToPictures(String name, Uint8List bytes) async {
  if (bytes.isEmpty) throw ArgumentError.value(bytes, 'bytes', 'PNG is empty');
  final uri = await const MethodChannel(
    'tvx/media',
  ).invokeMethod<String>('saveChartImage', {'name': name, 'bytes': bytes});
  if (uri == null || uri.isEmpty) {
    throw StateError('Pictures save returned no image URI');
  }
  return uri;
}

class Workspace {
  Workspace(this.file);
  final File file;
  static Future<Workspace> open() async => Workspace(
    File('${(await getApplicationSupportDirectory()).path}/workspace.json'),
  );
  File _snapshot(int slot) => File('${file.path}.bars-$slot');
  final _sessionBars = <String, (List, String)>{};
  Set<String> _durableSessionFiles = {};
  int _sessionSequence = 0;
  int _slot = 0;
  List? _bars;
  Future<Map<String, dynamic>> read() async {
    if (!await file.exists()) return {};
    final data = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    final replay = data['replay'];
    if (replay?['slot'] != null) {
      try {
        final slot = replay['slot'];
        if (slot is! int || slot < 0 || slot > 1) {
          throw const FormatException('Invalid replay snapshot slot');
        }
        final bars = jsonDecode(await _snapshot(slot).readAsString());
        if (bars is! List) {
          throw const FormatException('Invalid replay candles');
        }
        _slot = slot;
        _bars = bars;
        replay['bars'] = bars;
      } on FileSystemException {
        data.remove('replay');
      } on FormatException {
        data.remove('replay');
      }
    }
    final sessions = data['book']?['sessions'] as List? ?? const [];
    for (final session in sessions) {
      final replay = session['replayData'];
      final name = replay?['barsFile'];
      if (name is! String) continue;
      try {
        if (!RegExp(r'^session-bars-[0-9-]+[.]json$').hasMatch(name)) {
          throw const FormatException('Invalid session candle snapshot path');
        }
        final bars = jsonDecode(
          await File('${file.parent.path}/$name').readAsString(),
        );
        if (bars is! List) {
          throw const FormatException('Invalid session candles');
        }
        replay['bars'] = bars;
        _sessionBars[session['id']] = (bars, name);
        _durableSessionFiles.add(name);
      } on FileSystemException {
        // A lost candle cache must never hide the ledger or other sessions.
        // The terminal can reload provider history or request the original CSV.
        replay.remove('barsFile');
        replay.remove('bars');
      } on FormatException {
        replay.remove('barsFile');
        replay.remove('bars');
      }
    }
    return data;
  }

  Future<void> _pending = Future.value();
  Future<void> write(Map<String, dynamic> data) {
    final replay = data['replay'];
    final bars = replay?['bars'] as List?;
    final state = {...data}..remove('replay');
    final sessionWrites = <String, List>{};
    final sessionFiles = <String>{};
    final book = state['book'];
    if (book is Map && book['sessions'] is List) {
      state['book'] = {
        ...book,
        'sessions': [
          for (final session in book['sessions'])
            if (session is Map)
              (() {
                final replay = session['replayData'];
                final rows = replay is Map ? replay['bars'] : null;
                if (rows is! List) return session;
                final id = session['id'] as String;
                final cached = _sessionBars[id];
                final name = cached != null && identical(cached.$1, rows)
                    ? cached.$2
                    : 'session-bars-${DateTime.now().microsecondsSinceEpoch}-${_sessionSequence++}.json';
                _sessionBars[id] = (rows, name);
                sessionWrites[name] = rows;
                sessionFiles.add(name);
                return {
                  ...session,
                  'replayData': {
                    ...Map.of(replay)..remove('bars'),
                    'barsFile': name,
                  },
                };
              })(),
        ],
      };
    }
    // Encode now so later ledger mutations cannot affect queued writes.
    final encoded = jsonEncode(state);
    final metadata = bars == null
        ? null
        : (Map<String, dynamic>.of(replay)..remove('bars'));
    final task = _pending.then((_) async {
      // Immutable candle files precede the atomic workspace pointer.
      for (final entry in sessionWrites.entries) {
        final target = File('${file.parent.path}/${entry.key}');
        if (!await target.exists()) {
          final pending = File('${target.path}.new');
          await pending.writeAsString(jsonEncode(entry.value), flush: true);
          await pending.rename(target.path);
        }
      }
      // Commit the new snapshot before publishing the pointer to it.
      final changed = bars != null && !identical(bars, _bars);
      final slot = changed ? 1 - _slot : _slot;
      if (changed) {
        await _snapshot(slot).writeAsString(jsonEncode(bars), flush: true);
      }
      final tmp = File('${file.path}.new');
      final body = metadata == null
          ? encoded
          : '{"replay":${jsonEncode({...metadata, 'slot': slot})}${state.isEmpty ? '' : ','}${encoded.substring(1)}';
      await tmp.writeAsString(body, flush: true);
      await tmp.rename(file.path);
      final obsolete = _durableSessionFiles.difference(sessionFiles);
      _durableSessionFiles = sessionFiles;
      for (final name in obsolete) {
        try {
          await File('${file.parent.path}/$name').delete();
        } on FileSystemException {
          // An obsolete file must not turn a committed save into a failed save.
        }
      }
      final ids = (state['book']?['sessions'] as List? ?? const [])
          .map((session) => session['id'])
          .toSet();
      _sessionBars.removeWhere((id, _) => !ids.contains(id));
      final previous = _snapshot(_slot);
      final cleanup = _bars != null && !identical(_bars, bars);
      _slot = slot;
      _bars = bars;
      if (cleanup) {
        try {
          if (await previous.exists()) await previous.delete();
        } on FileSystemException {
          // Publication succeeded; obsolete-cache cleanup can be retried later.
        }
      }
    });
    _pending = task.catchError((Object _) {});
    return task;
  }
}
