import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

class Volume {
  final String name;
  final String root;
  final bool isSd;
  const Volume(this.name, this.root, this.isSd);
}

class Volumes {
  static const internalRoot = '/storage/emulated/0';
  static const Volume internal = Volume('Almacenamiento interno', internalRoot, false);
  static List<Volume> _sds = [];

  static Volume? get sd => _sds.isEmpty ? null : _sds.first;
  static List<Volume> get all => [internal, ..._sds];

  /// Detecta tarjetas SD / volúmenes externos montados.
  static Future<void> init() async {
    final roots = <String>{};
    try {
      final dirs = await getExternalStorageDirectories();
      for (final d in dirs ?? <Directory>[]) {
        final path = d.path;
        final i = path.indexOf('/Android/');
        if (i > 0) {
          final r = path.substring(0, i);
          if (!r.contains('/emulated')) roots.add(r);
        }
      }
    } catch (_) {}
    try {
      await for (final e in Directory('/storage').list(followLinks: false)) {
        final n = p.basename(e.path);
        if (n == 'emulated' || n == 'self') continue;
        if (RegExp(r'^[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}$').hasMatch(n)) roots.add(e.path);
      }
    } catch (_) {}
    final valid = roots.where((r) => Directory(r).existsSync()).toList()..sort();
    _sds = [
      for (var i = 0; i < valid.length; i++) Volume(i == 0 ? 'Tarjeta SD' : 'Tarjeta SD ${i + 1}', valid[i], true),
    ];
  }

  static Volume of(String path) {
    for (final v in all) {
      if (p.equals(path, v.root) || p.isWithin(v.root, path)) return v;
    }
    return internal;
  }
}
