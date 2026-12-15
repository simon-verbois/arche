part of '../reader.dart';

List<(String, int)> _archiveContents(String path) {
  final input = InputFileStream(path);
  try {
    final zip = ZipDecoder().decodeStream(input);
    return zip.files
        .where((file) => file.isFile && !file.isSymbolicLink)
        .map((file) => (file.name, file.size))
        .toList();
  } finally {
    input.closeSync();
  }
}

void _extract((String, String, String) inputs) {
  final input = InputFileStream(inputs.$1);
  try {
    final zip = ZipDecoder().decodeStream(input);
    final entry = zip.files
        .where(
          (file) =>
              file.name == inputs.$2 && file.isFile && !file.isSymbolicLink,
        )
        .first;
    if (entry.size > 2 * 1024 * 1024 * 1024) {
      throw const FormatException('Archive member size');
    }
    final output = OutputFileStream(inputs.$3);
    try {
      entry.writeContent(output);
    } finally {
      output.closeSync();
    }
  } finally {
    input.closeSync();
  }
}

class _ArchiveReader extends StatefulWidget {
  const _ArchiveReader({required this.file, required this.padding});
  final File file;
  final EdgeInsets padding;
  @override
  State<_ArchiveReader> createState() => _ArchiveReaderState();
}

class _ArchiveReaderState extends State<_ArchiveReader> {
  late final _files = compute(_archiveContents, widget.file.path);
  bool _busy = false;
  Future<void> _export(String path) async {
    setState(() => _busy = true);
    final root = await Directory.systemTemp.createTemp('arche-zip-');
    try {
      final name = path.split(RegExp(r'[/\\]')).last;
      if (name.isEmpty || name == '.' || name == '..') return;
      final file = File('${root.path}/$name');
      await compute(_extract, (widget.file.path, path, file.path));
      await Phone.document(
        file,
        CloudFile(
          uri: Uri.file(file.path),
          name: name,
          folder: false,
        ).contentType,
        'export',
      );
    } catch (_) {
      if (mounted) {
        showToast(tr(context, 'Export impossible', 'Could not export file'));
      }
    } finally {
      await root.delete(recursive: true);
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _files,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return EmptyNotice(
          tr(context, 'Archive illisible', 'Could not read archive'),
        );
      }
      if (!snapshot.hasData) {
        return const Center(child: CircularProgressIndicator());
      }
      final entries = snapshot.data!;
      if (entries.isEmpty) {
        return EmptyNotice(tr(context, 'Archive vide', 'Empty archive'));
      }
      return ListView.builder(
        padding: widget.padding,
        itemCount: entries.length,
        itemBuilder: (context, index) {
          final (name, size) = entries[index];
          return ListTile(
            title: Text(name),
            subtitle: Text(units(context, size)),
            trailing: IconButton(
              onPressed: _busy ? null : () => _export(name),
              icon: const Icon(LucideIcons.download),
              tooltip: tr(context, 'Exporter', 'Export'),
            ),
          );
        },
      );
    },
  );
}
