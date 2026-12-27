import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../services/categories.dart';
import '../services/file_ops.dart';
import '../services/fs_rules.dart';
import '../services/shortcuts.dart';
import '../services/volumes.dart';
import 'move_sheet.dart';
import 'prompt_dialog.dart';

void showSnack(BuildContext context, String msg, {bool error = false}) {
  final cs = Theme.of(context).colorScheme;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      content: Text(msg, style: error ? TextStyle(color: cs.onError) : null),
      backgroundColor: error ? cs.error : null,
      duration: Duration(seconds: error ? 6 : 3),
    ));
}

/// Devuelve la nueva ruta o null si no hubo cambios.
/// [beforeRename] se ejecuta tras elegir el nombre y antes de tocar el archivo
/// (el visor lo usa para soltar el archivo).
Future<String?> renameBook(BuildContext context, String path, {Future<void> Function()? beforeRename}) async {
  final base = p.basenameWithoutExtension(path);
  await FsRules.probe(p.dirname(path));
  if (!context.mounted) return null;
  final result = await askNewName(context, initial: base, ext: p.extension(path), sd: Volumes.of(path).isSd);
  if (result == null || result.trim() == base || !context.mounted) return null;
  try {
    await beforeRename?.call();
    final np = await FileOps.rename(path, result);
    if (context.mounted) showSnack(context, 'Renombrado');
    return np;
  } catch (e) {
    if (context.mounted) showSnack(context, errorText(e), error: true);
    return null;
  }
}

/// Devuelve la nueva ruta o null si se canceló / falló.
Future<String?> moveBook(BuildContext context, String path, {Future<void> Function()? beforeMove}) async {
  final dest = await showMoveSheet(context, filePath: path);
  if (dest == null || !context.mounted) return null;
  try {
    await beforeMove?.call();
    final np = await FileOps.move(path, dest);
    if (context.mounted) {
      final v = Volumes.of(dest);
      showSnack(context, 'Movido a ${p.equals(dest, v.root) ? v.name : p.basename(dest)}');
    }
    return np;
  } catch (e) {
    if (context.mounted) showSnack(context, errorText(e), error: true);
    return null;
  }
}

Future<bool> deleteBook(BuildContext context, String path) async {
  final cs = Theme.of(context).colorScheme;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      icon: Icon(Icons.delete_outline_rounded, color: cs.error, size: 32),
      title: const Text('¿Eliminar libro?'),
      content: Text('“${p.basenameWithoutExtension(path)}” se borrará de forma permanente.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: cs.error, foregroundColor: cs.onError),
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Eliminar'),
        ),
      ],
    ),
  );
  if (ok != true || !context.mounted) return false;
  try {
    await FileOps.delete(path);
    if (context.mounted) showSnack(context, 'Libro eliminado');
    return true;
  } catch (e) {
    if (context.mounted) showSnack(context, errorText(e), error: true);
    return false;
  }
}

// ───────────────────────── Varios libros ─────────────────────────

/// Muestra una barra de progreso mientras se procesa cada elemento.
Future<void> runWithProgress(
    BuildContext context, String title, int total, Future<void> Function(int i) step) async {
  final done = ValueNotifier<int>(0);
  final navigator = Navigator.of(context, rootNavigator: true);
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => PopScope(
      canPop: false,
      child: AlertDialog(
        title: Text(title),
        content: ValueListenableBuilder<int>(
          valueListenable: done,
          builder: (_, v, __) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              LinearProgressIndicator(value: total == 0 ? null : v / total),
              const SizedBox(height: 12),
              Text('$v de $total'),
            ],
          ),
        ),
      ),
    ),
  );
  try {
    for (var i = 0; i < total; i++) {
      await step(i);
      done.value = i + 1;
    }
  } finally {
    navigator.pop();
  }
}

Future<void> _showErrors(BuildContext context, List<String> errors) => showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${errors.length} no se pudieron procesar'),
        content: SingleChildScrollView(child: Text(errors.join('\n\n'))),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cerrar'))],
      ),
    );

/// Mueve varios libros a la misma carpeta.
Future<void> moveBooks(BuildContext context, List<String> paths) async {
  if (paths.isEmpty) return;
  final label = paths.length == 1 ? '1 libro' : '${paths.length} libros';
  final dest = await showMoveSheet(context, filePath: paths.first, label: label);
  if (dest == null || !context.mounted) return;
  var moved = 0, skipped = 0;
  final errors = <String>[];
  await runWithProgress(context, 'Moviendo…', paths.length, (i) async {
    final path = paths[i];
    if (p.equals(p.dirname(path), dest)) {
      skipped++;
      return;
    }
    try {
      await FileOps.move(path, dest);
      moved++;
    } catch (e) {
      errors.add('${p.basename(path)}: ${errorText(e)}');
    }
  });
  if (!context.mounted) return;
  showSnack(context, '$moved movidos${skipped > 0 ? ' · $skipped ya estaban ahí' : ''}');
  if (errors.isNotEmpty) await _showErrors(context, errors);
}

/// Borra varios libros tras una sola confirmación.
Future<void> deleteBooks(BuildContext context, List<String> paths) async {
  if (paths.isEmpty) return;
  final cs = Theme.of(context).colorScheme;
  final preview = paths.take(5).map((e) => '• ${p.basenameWithoutExtension(e)}').join('\n');
  final more = paths.length > 5 ? '\n…y ${paths.length - 5} más' : '';
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      icon: Icon(Icons.delete_outline_rounded, color: cs.error, size: 32),
      title: Text(paths.length == 1 ? '¿Eliminar 1 libro?' : '¿Eliminar ${paths.length} libros?'),
      content: SingleChildScrollView(child: Text('$preview$more\n\nSe borrarán de forma permanente.')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: cs.error, foregroundColor: cs.onError),
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Eliminar'),
        ),
      ],
    ),
  );
  if (ok != true || !context.mounted) return;
  var deleted = 0;
  final errors = <String>[];
  await runWithProgress(context, 'Eliminando…', paths.length, (i) async {
    try {
      await FileOps.delete(paths[i]);
      deleted++;
    } catch (e) {
      errors.add('${p.basename(paths[i])}: ${errorText(e)}');
    }
  });
  if (!context.mounted) return;
  showSnack(context, '$deleted eliminados');
  if (errors.isNotEmpty) await _showErrors(context, errors);
}

// ───────────────────────── Carpetas ─────────────────────────

Future<String?> createFolder(BuildContext context, String parent) async {
  await FsRules.probe(parent);
  if (!context.mounted) return null;
  final name = await showDialog<String>(
    context: context,
    builder: (_) => PromptDialog(
      title: 'Nueva carpeta',
      label: 'Nombre',
      action: 'Crear',
      fileName: true,
      fat: Volumes.of(parent).isSd,
    ),
  );
  if (name == null || !context.mounted) return null;
  try {
    final path = await FileOps.createDir(parent, name);
    if (context.mounted) showSnack(context, 'Carpeta creada');
    return path;
  } catch (e) {
    if (context.mounted) showSnack(context, errorText(e), error: true);
    return null;
  }
}

Future<String?> renameFolder(BuildContext context, String path) async {
  final base = p.basename(path);
  await FsRules.probe(p.dirname(path));
  if (!context.mounted) return null;
  final result = await askNewName(context, initial: base, ext: '', sd: Volumes.of(path).isSd);
  if (result == null || result.trim() == base || !context.mounted) return null;
  try {
    final np = await FileOps.renameDir(path, result);
    await CategoryStore.replacePath(path, np);
    await ShortcutStore.replacePath(path, np);
    if (context.mounted) showSnack(context, 'Carpeta renombrada');
    return np;
  } catch (e) {
    if (context.mounted) showSnack(context, errorText(e), error: true);
    return null;
  }
}

Future<bool> deleteFolder(BuildContext context, String path) async {
  final cs = Theme.of(context).colorScheme;
  final empty = await FileOps.isEmptyDir(path);
  if (!context.mounted) return false;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      icon: Icon(Icons.folder_delete_outlined, color: cs.error, size: 32),
      title: const Text('¿Eliminar carpeta?'),
      content: Text(empty == true
          ? '“${p.basename(path)}” está vacía y se eliminará.'
          : empty == null
              ? 'No se puede leer “${p.basename(path)}”. Si continúas, se borrará con todo lo que contenga.'
              : '“${p.basename(path)}” NO está vacía: se borrará con todo su contenido de forma permanente.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: cs.error, foregroundColor: cs.onError),
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Eliminar'),
        ),
      ],
    ),
  );
  if (ok != true || !context.mounted) return false;
  try {
    await FileOps.deleteDir(path);
    await CategoryStore.removePath(path);
    await ShortcutStore.remove(path);
    if (context.mounted) showSnack(context, 'Carpeta eliminada');
    return true;
  } catch (e) {
    if (context.mounted) showSnack(context, errorText(e), error: true);
    return false;
  }
}

// ───────────────────────── Renombrar ─────────────────────────

const _symbols = [
  '🇪🇸', '🇺🇸', '🇫🇷', '🇩🇪', '🇮🇹', '🇧🇷', '❔', '｜', ';', '？', '∗', '‹', '›',
  '📚', '📖', '⭐', '❤️', '🔥', '✅', '📝', '🔖', '✨', '🎓', '💡', '🌙',
  '★', '♥', '•', '—', '·', '(', ')', '[', ']', '#', '&', '+',
];

/// Diálogo para escribir un nombre nuevo (sin extensión).
Future<String?> askNewName(BuildContext context, {required String initial, required String ext, required bool sd}) {
  return showDialog<String>(context: context, builder: (_) => _RenameDialog(initial: initial, ext: ext, fat: sd));
}

class _RenameDialog extends StatefulWidget {
  final String initial;
  final String ext;
  final bool fat;
  const _RenameDialog({required this.initial, required this.ext, required this.fat});

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  late final TextEditingController _c = TextEditingController(text: widget.initial)
    ..selection = TextSelection.collapsed(offset: widget.initial.length);

  String? get _error => _c.text.isEmpty ? null : FileOps.validateName(_c.text, fat: widget.fat);
  bool get _canSave => _c.text.trim().isNotEmpty && _error == null && _c.text.trim() != widget.initial;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _insert(String s) {
    final sel = _c.selection;
    final start = sel.isValid ? sel.start : _c.text.length;
    final end = sel.isValid ? sel.end : _c.text.length;
    _c.value = TextEditingValue(
      text: _c.text.replaceRange(start, end, s),
      selection: TextSelection.collapsed(offset: start + s.length),
    );
    setState(() {});
  }

  void _save() => Navigator.pop(context, _c.text.trim());

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Renombrar'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _c,
              autofocus: true,
              minLines: 1,
              maxLines: 4,
              textInputAction: TextInputAction.done,
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) {
                if (_canSave) _save();
              },
              decoration: InputDecoration(
                labelText: 'Nombre',
                suffixText: widget.ext.isEmpty ? null : widget.ext,
                errorText: _error,
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            Text('No se pueden usar en el nombre:', style: Theme.of(context).textTheme.labelMedium),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final c in FsRules.forbidden(sd: widget.fat))
                  Container(
                    width: 30,
                    height: 30,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.errorContainer,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      c,
                      style: TextStyle(
                          fontWeight: FontWeight.w800, color: Theme.of(context).colorScheme.onErrorContainer),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            Text('Emojis y símbolos', style: Theme.of(context).textTheme.labelMedium),
            const SizedBox(height: 8),
            SizedBox(
              height: 44,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _symbols.length,
                separatorBuilder: (_, __) => const SizedBox(width: 6),
                itemBuilder: (_, i) => ActionChip(
                  label: Text(_symbols[i], style: const TextStyle(fontSize: 18)),
                  onPressed: () => _insert(_symbols[i]),
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancelar')),
        FilledButton(onPressed: _canSave ? _save : null, child: const Text('Guardar')),
      ],
    );
  }
}
