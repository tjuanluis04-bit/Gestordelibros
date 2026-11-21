import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../services/pdf_meta.dart';

Future<void> copyText(BuildContext context, String text, String message) async {
  await Clipboard.setData(ClipboardData(text: text));
  if (!context.mounted) return;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

/// Portada + título + autor, con texto seleccionable y botón de copiar.
class BookHeader extends StatelessWidget {
  final Uint8List? cover;
  final String title;
  final String author;
  const BookHeader({super.key, this.cover, required this.title, required this.author});

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    return Column(
      children: [
        if (cover != null)
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 460),
              child: Material(
                elevation: 6,
                borderRadius: BorderRadius.circular(12),
                clipBehavior: Clip.antiAlias,
                child: Image.memory(
                  cover!,
                  fit: BoxFit.contain,
                  cacheWidth: 900,
                  errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                ),
              ),
            ),
          ),
        if (title.isNotEmpty) ...[
          const SizedBox(height: 16),
          _CopyRow(
            text: title,
            style: tt.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
            copiedMessage: 'Título copiado',
          ),
        ],
        if (author.isNotEmpty)
          _CopyRow(
            text: author,
            style: tt.titleMedium?.copyWith(color: cs.onSurfaceVariant),
            copiedMessage: 'Autor copiado',
          ),
        const SizedBox(height: 8),
      ],
    );
  }
}

class _CopyRow extends StatelessWidget {
  final String text;
  final TextStyle? style;
  final String copiedMessage;
  const _CopyRow({required this.text, required this.style, required this.copiedMessage});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        const SizedBox(width: 8),
        Expanded(child: SelectableText(text, textAlign: TextAlign.center, style: style)),
        IconButton(
          icon: const Icon(Icons.copy_rounded, size: 20),
          tooltip: 'Copiar',
          onPressed: () => copyText(context, text, copiedMessage),
        ),
      ],
    );
  }
}

// ───────────────────────── Datos del PDF ─────────────────────────

void showBookInfoSheet(BuildContext context, String path) {
  showModalBottomSheet(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _InfoSheet(path: path),
  );
}

class _InfoSheet extends StatelessWidget {
  final String path;
  const _InfoSheet({required this.path});

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<PdfMeta>(
      future: readPdfMeta(path),
      builder: (ctx, snap) {
        final done = snap.connectionState == ConnectionState.done;
        final meta = snap.data ?? const PdfMeta('', '');
        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Datos del libro', style: Theme.of(ctx).textTheme.titleLarge),
              const SizedBox(height: 12),
              if (!done)
                const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()))
              else ...[
                _Field(label: 'Título', value: meta.title),
                _Field(label: 'Autor', value: meta.author),
                _Field(label: 'Nombre del archivo', value: p.basenameWithoutExtension(path)),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _Field extends StatelessWidget {
  final String label;
  final String value;
  const _Field({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final has = value.isNotEmpty;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: Theme.of(context).textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant)),
                const SizedBox(height: 2),
                has
                    ? SelectableText(value, style: Theme.of(context).textTheme.bodyLarge)
                    : Text('No disponible en este archivo',
                        style: TextStyle(color: cs.onSurfaceVariant, fontStyle: FontStyle.italic)),
              ],
            ),
          ),
          if (has)
            IconButton.filledTonal(
              icon: const Icon(Icons.copy_rounded, size: 20),
              tooltip: 'Copiar',
              onPressed: () => copyText(context, value, '$label copiado'),
            ),
        ],
      ),
    );
  }
}
