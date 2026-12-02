import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../cloud/opencloud.dart';
import '../cloud/storage.dart';
import 'style.dart';

bool canEditText(CloudFile file) =>
    file.extension == 'txt' &&
    file.downloadable &&
    file.allows('W') &&
    file.etag?.isNotEmpty == true;

Future<bool> editTextFile(
  BuildContext context,
  AccountStorage storage,
  CloudFile file,
) async =>
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => _TextEditor(storage: storage, file: file),
      ),
    ) ??
    false;

class _TextEditor extends StatefulWidget {
  const _TextEditor({required this.storage, required this.file});
  final AccountStorage storage;
  final CloudFile file;

  @override
  State<_TextEditor> createState() => _TextEditorState();
}

class _TextEditorState extends State<_TextEditor> {
  static const _editableBytes = 4 * 1024 * 1024;
  final _text = TextEditingController();
  late final Future<void> _loaded = _load();
  String _original = '';
  String _newline = '\n';
  bool _ready = false,
      _bom = false,
      _saving = false,
      _saved = false,
      _confirming = false;

  bool get _dirty => _ready && !_saved && _text.text != _original;
  String t(String fr, String en) => tr(context, fr, en);

  Future<void> _load() async {
    final source = await widget.storage.editorSource(widget.file);
    if (await source.length() > _editableBytes) {
      throw const FileSystemException('Size');
    }
    final bytes = await source.readAsBytes();
    _bom =
        bytes.length >= 3 &&
        bytes[0] == 0xef &&
        bytes[1] == 0xbb &&
        bytes[2] == 0xbf;
    _original = utf8.decode(bytes);
    _newline =
        _original.contains('\r\n') &&
            !_original.replaceAll('\r\n', '').contains('\n')
        ? '\r\n'
        : '\n';
    if (_newline == '\r\n') _original = _original.replaceAll('\r\n', '\n');
    if (!mounted) return;
    _text.text = _original;
    _ready = true;
  }

  Future<void> _save() async {
    if (!_dirty || _saving) return;
    setState(() => _saving = true);
    try {
      final text = _text.text;
      final output = utf8.encode(
        '${_bom ? '\uFEFF' : ''}${_newline == '\n' ? text : text.replaceAll('\n', _newline)}',
      );
      await widget.storage.queueTextEdit(widget.file, output);
      if (!mounted) return;
      setState(() {
        _saved = true;
        _saving = false;
      });
      Navigator.of(context).pop(true);
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            t('Enregistrement impossible', 'Could not save changes'),
          ),
        ),
      );
    }
  }

  Future<void> _back() async {
    if (_saving || _confirming) return;
    if (_dirty) {
      _confirming = true;
      final discard = await confirm(
        context,
        t('Quitter l’éditeur', 'Close editor'),
        t('Abandonner les modifications ?', 'Discard changes?'),
      );
      _confirming = false;
      if (!discard) return;
    }
    if (mounted) Navigator.of(context).pop();
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _text,
    builder: (context, _) => PopScope(
      canPop: !_dirty && !_saving,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && !_saving) _back();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(widget.file.name, overflow: TextOverflow.ellipsis),
          leading: IconButton(
            onPressed: _saving ? null : _back,
            tooltip: MaterialLocalizations.of(context).backButtonTooltip,
            icon: const BackButtonIcon(),
          ),
          actions: [
            IconButton(
              onPressed: _dirty && !_saving ? _save : null,
              tooltip: t('Enregistrer', 'Save'),
              icon: const Icon(LucideIcons.save),
            ),
          ],
        ),
        body: FutureBuilder(
          future: _loaded,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              final error = snapshot.error;
              return EmptyNotice(
                error is FormatException
                    ? t(
                        'L’éditeur utilise le texte UTF-8.',
                        'The editor uses UTF-8 text.',
                      )
                    : error is StateError && error.message == 'Pending edit'
                    ? t(
                        'Une modification est déjà en cours. Consultez les transferts.',
                        ' A change is already in progress. Check Transfers.'
                            .trim(),
                      )
                    : error is FileSystemException && error.message == 'Size'
                    ? t(
                        'Ce fichier dépasse la limite d’édition de 4 Mo.',
                        'This file exceeds the 4 MB editing limit.',
                      )
                    : t(
                        'Impossible de charger le fichier.',
                        'Could not load the file.',
                      ),
              );
            }
            if (snapshot.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            return SafeArea(
              child: Column(
                children: [
                  if (_saving) const LinearProgressIndicator(minHeight: 2),
                  Expanded(
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 900),
                        child: TextField(
                          controller: _text,
                          readOnly: _saving,
                          expands: true,
                          minLines: null,
                          maxLines: null,
                          spellCheckConfiguration:
                              const SpellCheckConfiguration.disabled(),
                          autocorrect: false,
                          textAlignVertical: TextAlignVertical.top,
                          style: const TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 14,
                            height: 1.5,
                          ),
                          decoration: InputDecoration(
                            semanticCounterText: '',
                            hintText: t('Contenu du fichier', 'File contents'),
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                            contentPadding: const EdgeInsets.all(18),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    ),
  );
}
