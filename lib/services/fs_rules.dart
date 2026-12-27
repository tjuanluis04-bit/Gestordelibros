import 'dart:io';

import 'volumes.dart';

/// Símbolos que el almacenamiento compartido de Android suele rechazar.
const restrictedChars = ['\\', ':', '*', '?', '"', '<', '>', '|'];

/// Comprueba en el propio teléfono qué símbolos admite cada almacenamiento.
class FsRules {
  static final Map<bool, Set<String>> _cache = {};

  static Set<String> forbidden({required bool sd}) => _cache[sd] ?? {'/', ...restrictedChars};

  static Future<Set<String>> probe(String dir) async {
    final sd = Volumes.of(dir).isSd;
    final cached = _cache[sd];
    if (cached != null) return cached;
    try {
      final control = File('$dir/.gl_probe_ok');
      await control.create();
      await control.delete();
    } catch (_) {
      return forbidden(sd: sd); // carpeta sin escritura: se usan las reglas estrictas
    }
    final bad = <String>{'/'};
    for (final c in restrictedChars) {
      try {
        final f = File('$dir/.gl_probe_$c');
        await f.create();
        await f.delete();
      } catch (_) {
        bad.add(c);
      }
    }
    _cache[sd] = bad;
    return bad;
  }
}
