import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../services/auto_name.dart';
import '../services/book_info.dart';
import '../services/file_ops.dart';
import '../services/fs_rules.dart';
import '../services/rename_batch.dart';
import '../services/volumes.dart';
import '../widgets/book_actions.dart';

/// Analiza los libros, muestra la propuesta de nombres y la aplica.
/// Al cerrar devuelve un mapa rutaAntigua → rutaNueva.
class AutoRenameScreen extends StatefulWidget {
  final List<String> paths;
  const AutoRenameScreen({super.key, required this.paths});

  @override
  State<AutoRenameScreen> createState() => _AutoRenameScreenState();
}

class _Item {
  _Item(this.path);
  String path;
  String newBase = '';
  BookInfo? info;
  String? error;
  bool selected = false;

  String get oldBase => p.basenameWithoutExtension(path);
  String get ext => p.extension(path);
  bool get ready => newBase.isNotEmpty;

  /// "Nombre (2)" ya equivale a "Nombre": no se vuelve a numerar.
  bool get changed =>
      ready && newBase != oldBase && !RegExp('^${RegExp.escape(newBase)} \\(\\d+\\)\$').hasMatch(oldBase);
}

class _AutoRenameScreenState extends State<AutoRenameScreen> {
  late final List<_Item> _items = [for (final path in widget.paths) _Item(path)];
  final Map<String, String> _renamed = {};
  int _analyzed = 0;
  int _applied = 0;
  int _total = 0;
  bool _analyzing = true;
  bool _applying = false;
  bool _finished = false;
  bool _stop = false;

  @override
  void initState() {
    super.initState();
    _analyze();
  }

  @override
  void dispose() {
    _stop = true;
    super.dispose();
  }

  Future<void> _analyze() async {
    for (final it in _items) {
      if (_stop || !mounted) break;
      try {
        await FsRules.probe(p.dirname(it.path));
        final info = await analyzeBook(it.path);
        it.info = info;
        it.newBase = buildAutoName(info, FsRules.forbidden(sd: Volumes.of(it.path).isSd));
        it.selected = it.changed;
      } catch (_) {
        it.error = 'No se pudo leer (¿dañado o con contraseña?)';
      }
      if (!mounted) return;
      setState(() => _analyzed++);
    }
    if (mounted) setState(() => _analyzing = false);
  }

  Future<void> _apply() async {
    final targets = _items.where((i) => i.selected && i.changed).toList();
    if (targets.isEmpty) return;
    setState(() {
      _applying = true;
      _applied = 0;
      _total = targets.length;
    });
    final history = <List<String>>[];
    for (final it in targets) {
      try {
        final original = it.path;
        final np = await renameToBase(original, it.newBase);
        if (np != original) {
          history.add([original, np]);
          _renamed[original] = np;
        }
        it.path = np;
        it.newBase = p.basenameWithoutExtension(np);
        it.selected = false;
        it.error = null;
      } catch (e) {
        it.error = errorText(e);
      }
      if (mounted) setState(() => _applied++);
    }
    if (history.isNotEmpty) await RenameHistory.save(history);
    if (mounted) {
      setState(() {
        _applying = false;
        _finished = true;
      });
    }
  }

  Future<void> _undo() async {
    final n = await RenameHistory.undo();
    if (!mounted) return;
    showSnack(context, 'Se restauraron $n nombres');
    _renamed.clear();
    Navigator.pop(context, _renamed);
  }

  Future<void> _edit(_Item it) async {
    final v = await askNewName(context,
        initial: it.ready ? it.newBase : it.oldBase, ext: it.ext, sd: Volumes.of(it.path).isSd);
    if (v == null || !mounted) return;
    setState(() {
      it.newBase = v;
      it.selected = it.changed;
      it.error = null;
    });
  }

  void _toggleAll() {
    final select = !_items.any((i) => i.selected && i.changed);
    setState(() {
      for (final i in _items) {
        i.selected = select && i.changed && i.error == null;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final count = _items.where((i) => i.selected && i.changed).length;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_applying) Navigator.pop(context, _renamed);
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Renombrar automático'),
          leading: IconButton(
            icon: const Icon(Icons.arrow_back_rounded),
            onPressed: _applying ? null : () => Navigator.pop(context, _renamed),
          ),
        ),
        body: Column(
          children: [
            if (_analyzing) _progress('Analizando $_analyzed de ${_items.length}…', _analyzed, _items.length, true),
            if (_applying) _progress('Renombrando $_applied de $_total…', _applied, _total, false),
            if (_finished) _summary(cs),
            Expanded(
              child: ListView.builder(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                itemCount: _items.length,
                itemBuilder: (_, i) => _tile(_items[i], cs),
              ),
            ),
          ],
        ),
        bottomNavigationBar: _bottom(count),
      ),
    );
  }

  Widget _progress(String text, int value, int total, bool canStop) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 8, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: Text(text)),
                if (canStop)
                  TextButton(
                    onPressed: _stop ? null : () => setState(() => _stop = true),
                    child: const Text('Detener'),
                  ),
              ],
            ),
            LinearProgressIndicator(value: total == 0 ? null : value / total),
          ],
        ),
      );

  Widget _summary(ColorScheme cs) {
    final failed = _items.where((i) => i.error != null).length;
    return Card(
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      color: cs.primaryContainer,
      child: ListTile(
        leading: Icon(Icons.check_circle_rounded, color: cs.onPrimaryContainer),
        title: Text('${_renamed.length} archivos renombrados'),
        subtitle: failed > 0 ? Text('$failed con error (mira la lista)') : null,
      ),
    );
  }

  Widget _tile(_Item it, ColorScheme cs) {
    final tt = Theme.of(context).textTheme;
    final editable = !_analyzing && !_applying && !_finished;
    Widget chip(String t, Color bg, Color fg) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
          decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(8)),
          child: Text(t, style: tt.labelSmall?.copyWith(color: fg)),
        );
    final chips = <Widget>[];
    if (it.error != null) {
      chips.add(chip(it.error!, cs.errorContainer, cs.onErrorContainer));
    } else if (!it.ready) {
      chips.add(chip('Pendiente', cs.surfaceContainerHighest, cs.onSurfaceVariant));
    } else {
      if (it.info?.needsOcr ?? false) {
        chips.add(chip('No se pudo leer el texto (OCR)', cs.tertiaryContainer, cs.onTertiaryContainer));
      }
      if (it.info?.fromOcr ?? false) {
        chips.add(chip('Leído de la portada: revísalo', cs.secondaryContainer, cs.onSecondaryContainer));
      }
      if (it.newBase.contains('❔')) {
        chips.add(chip('Falta un dato: revísalo', cs.tertiaryContainer, cs.onTertiaryContainer));
      }
      if (!it.changed) {
        chips.add(chip(_finished ? 'Listo' : 'Sin cambios', cs.surfaceContainerHighest, cs.onSurfaceVariant));
      }
    }
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: editable && it.error == null ? () => _edit(it) : null,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(4, 10, 12, 10),
          child: Row(
            children: [
              Checkbox(
                value: it.selected,
                onChanged: editable && it.changed ? (v) => setState(() => it.selected = v ?? false) : null,
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('${it.oldBase}${it.ext}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                    if (it.changed) ...[
                      const SizedBox(height: 4),
                      Text('${it.newBase}${it.ext}', style: tt.bodyLarge?.copyWith(fontWeight: FontWeight.w600)),
                    ],
                    if (chips.isNotEmpty) ...[const SizedBox(height: 6), Wrap(spacing: 6, runSpacing: 4, children: chips)],
                  ],
                ),
              ),
              if (editable && it.error == null) Icon(Icons.edit_rounded, size: 18, color: cs.outline),
            ],
          ),
        ),
      ),
    );
  }

  Widget _bottom(int count) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
        child: _finished
            ? Row(
                children: [
                  if (_renamed.isNotEmpty)
                    OutlinedButton.icon(
                        onPressed: _undo, icon: const Icon(Icons.undo_rounded), label: const Text('Deshacer')),
                  const Spacer(),
                  FilledButton(onPressed: () => Navigator.pop(context, _renamed), child: const Text('Listo')),
                ],
              )
            : Row(
                children: [
                  TextButton(
                    onPressed: _analyzing || _applying ? null : _toggleAll,
                    child: Text(count > 0 ? 'Desmarcar' : 'Marcar todos'),
                  ),
                  const Spacer(),
                  FilledButton.icon(
                    onPressed: _analyzing || _applying || count == 0 ? null : _apply,
                    icon: const Icon(Icons.auto_fix_high_rounded),
                    label: Text('Renombrar ($count)'),
                  ),
                ],
              ),
      ),
    );
  }
}
