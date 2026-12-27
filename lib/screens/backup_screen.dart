import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../services/backup.dart';
import '../services/file_ops.dart';
import '../widgets/book_actions.dart';

/// Crear y restaurar copias. Devuelve true si se restauró algo.
class BackupScreen extends StatefulWidget {
  const BackupScreen({super.key});

  @override
  State<BackupScreen> createState() => _BackupScreenState();
}

class _BackupScreenState extends State<BackupScreen> {
  List<BackupFile>? _files;
  bool _busy = false;
  bool _restored = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final f = await Backup.list();
    if (mounted) setState(() => _files = f);
  }

  Future<void> _create() async {
    setState(() => _busy = true);
    try {
      final path = await Backup.createNow();
      if (mounted) showSnack(context, 'Copia guardada: ${p.basename(path)}');
    } catch (e) {
      if (mounted) showSnack(context, errorText(e), error: true);
    }
    if (mounted) setState(() => _busy = false);
    await _load();
  }

  Future<void> _restore(BackupFile f) async {
    final merge = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Restaurar copia'),
        content: const Text('«Combinar» añade lo de la copia a lo que ya tienes. «Reemplazar» borra lo actual.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Reemplazar')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Combinar')),
        ],
      ),
    );
    if (merge == null || !mounted) return;
    try {
      await Backup.restore(f.path, merge: merge);
      _restored = true;
      if (mounted) showSnack(context, 'Copia restaurada');
    } catch (e) {
      if (mounted) showSnack(context, errorText(e), error: true);
    }
  }

  String _date(DateTime d) =>
      '${formatDate(d)} ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

  String _kind(String path) {
    final n = p.basename(path);
    if (n == Backup.autoName) return 'Automática';
    if (n.startsWith('gestor_respaldo_anterior')) return 'Anterior';
    return 'Manual';
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final files = _files;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.pop(context, _restored);
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Copia de seguridad'),
          leading: IconButton(
              icon: const Icon(Icons.arrow_back_rounded), onPressed: () => Navigator.pop(context, _restored)),
        ),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Guarda categorías, atajos, marcadores de EPUB y la velocidad del PDF.'),
                    const SizedBox(height: 8),
                    Text(
                      'Las copias van a Documentos/GestorDeLibros y no se borran al desinstalar. '
                      'Además hay una copia automática que se actualiza sola.',
                      style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                    ),
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      onPressed: _busy ? null : _create,
                      icon: const Icon(Icons.save_rounded),
                      label: const Text('Crear copia ahora'),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text('Copias encontradas', style: tt.titleMedium),
            const SizedBox(height: 4),
            if (files == null)
              const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()))
            else if (files.isEmpty)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text('Todavía no hay copias.', style: TextStyle(color: cs.onSurfaceVariant)),
              )
            else
              for (final f in files)
                Card(
                  child: ListTile(
                    leading: Icon(p.basename(f.path) == Backup.autoName ? Icons.autorenew_rounded : Icons.description_rounded),
                    title: Text('${_kind(f.path)} · ${_date(f.date)}'),
                    subtitle: Text('${f.categories} categorías · ${f.shortcuts} atajos · ${f.bookmarks} libros marcados'),
                    trailing: TextButton(onPressed: () => _restore(f), child: const Text('Restaurar')),
                  ),
                ),
          ],
        ),
      ),
    );
  }
}
