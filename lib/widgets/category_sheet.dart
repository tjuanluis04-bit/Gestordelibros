import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../services/categories.dart';
import 'prompt_dialog.dart';

/// Hoja para asignar una carpeta a una o varias categorías (y crear categorías nuevas).
Future<void> showCategorizeSheet(BuildContext context, String folderPath) {
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => _CategorizeSheet(folderPath: folderPath),
  );
}

class _CategorizeSheet extends StatefulWidget {
  final String folderPath;
  const _CategorizeSheet({required this.folderPath});

  @override
  State<_CategorizeSheet> createState() => _CategorizeSheetState();
}

class _CategorizeSheetState extends State<_CategorizeSheet> {
  List<Category> _cats = [];
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    CategoryStore.load().then((c) {
      if (mounted) {
        setState(() {
          _cats = c;
          _ready = true;
        });
      }
    });
  }

  Future<void> _toggle(Category c, bool on) async {
    setState(() {
      if (on) {
        if (!c.folders.contains(widget.folderPath)) c.folders.add(widget.folderPath);
      } else {
        c.folders.remove(widget.folderPath);
      }
    });
    await CategoryStore.save(_cats);
  }

  Future<void> _newCategory() async {
    final n = await showDialog<String>(
      context: context,
      builder: (_) => const PromptDialog(title: 'Nueva categoría', label: 'Nombre (ej. Terror)', action: 'Crear'),
    );
    if (n == null || !mounted) return;
    setState(() => _cats.add(Category(n, [widget.folderPath])));
    await CategoryStore.save(_cats);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * .7),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Categorizar', style: Theme.of(context).textTheme.titleLarge),
                Text(p.basename(widget.folderPath),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
              ],
            ),
          ),
          const Divider(height: 1),
          Flexible(
            child: !_ready
                ? const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator()))
                : ListView(
                    shrinkWrap: true,
                    children: [
                      if (_cats.isEmpty)
                        Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text('Aún no tienes categorías. Crea una para agrupar carpetas y moverlas rápido.',
                              style: TextStyle(color: cs.onSurfaceVariant)),
                        ),
                      for (final c in _cats)
                        CheckboxListTile(
                          value: c.folders.contains(widget.folderPath),
                          title: Text(c.name),
                          secondary: const Icon(Icons.label_outline_rounded),
                          onChanged: (v) => _toggle(c, v ?? false),
                        ),
                    ],
                  ),
          ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
            child: Row(
              children: [
                FilledButton.tonalIcon(
                  onPressed: _newCategory,
                  icon: const Icon(Icons.add_rounded),
                  label: const Text('Nueva categoría'),
                ),
                const Spacer(),
                TextButton(onPressed: () => Navigator.pop(context), child: const Text('Listo')),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
