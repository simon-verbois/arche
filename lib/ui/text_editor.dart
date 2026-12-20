import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../cloud/opencloud.dart';
import '../cloud/storage.dart';
import 'image_embed.dart';
import 'nav_bar.dart';
import 'style.dart';
import 'toast.dart';

/// Plain text and Markdown open in the built-in editor.
bool isEditableText(String extension) =>
    extension == 'txt' || extension == 'md' || extension == 'markdown';

/// Where the editor gets a picture to embed; the system gallery by default
/// (replaced by the screenshot scenarios).
Future<XFile?> Function() pickEmbeddedImage = () => ImagePicker().pickImage(
  source: ImageSource.gallery,
  requestFullMetadata: false,
);

bool canEditText(CloudFile file) =>
    isEditableText(file.extension) &&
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

Future<bool> createTextFile(
  BuildContext context,
  AccountStorage storage,
  Uri folder,
  String name,
) async =>
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => _TextEditor(
          storage: storage,
          file: CloudFile(
            uri: childUri(folder, [name]),
            name: name,
            folder: false,
          ),
          destination: folder,
        ),
      ),
    ) ??
    false;

class _TextEditor extends StatefulWidget {
  const _TextEditor({
    required this.storage,
    required this.file,
    this.destination,
  });
  final AccountStorage storage;
  final CloudFile file;
  final Uri? destination;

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

  bool get _markdown => widget.file.extension != 'txt';
  bool _embedding = false;

  /// Embeds a picture of the gallery in the text, at the cursor, as a
  /// `data:` image: reduced first so the file stays light.
  Future<void> _insertImage() async {
    if (_embedding || _saving) return;
    setState(() => _embedding = true);
    try {
      final file = await pickEmbeddedImage();
      if (file == null) return;
      final markdown = await embeddedImage(await file.readAsBytes(), file.name);
      if (!mounted) return;
      final room = _editableBytes - utf8.encode(_text.text).length;
      if (markdown == null || markdown.length > room) {
        showToast(
          t(
            'Image illisible ou trop lourde pour ce fichier',
            'Image unreadable or too large for this file',
          ),
        );
        return;
      }
      final value = _text.value;
      final at = value.selection.isValid
          ? value.selection.start
          : value.text.length;
      final end = value.selection.isValid ? value.selection.end : at;
      final before = value.text.substring(0, at);
      final after = value.text.substring(end);
      // On its own paragraph.
      final lead = before.isEmpty || before.endsWith('\n\n')
          ? ''
          : before.endsWith('\n')
          ? '\n'
          : '\n\n';
      final trail = after.startsWith('\n\n')
          ? ''
          : after.startsWith('\n')
          ? '\n'
          : '\n\n';
      final insert = '$lead$markdown$trail';
      _text.value = TextEditingValue(
        text: '$before$insert$after',
        selection: TextSelection.collapsed(offset: at + insert.length),
      );
    } catch (_) {
      if (mounted) {
        showToast(
          t(
            'Image illisible ou trop lourde pour ce fichier',
            'Image unreadable or too large for this file',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _embedding = false);
    }
  }

  bool get _canSave =>
      _dirty || (_ready && !_saved && widget.destination != null);

  bool get _dirty => _ready && !_saved && _text.text != _original;
  String t(String fr, String en) => tr(context, fr, en);

  Future<void> _load() async {
    if (widget.destination != null) {
      _ready = true;
      return;
    }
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
    if (!_canSave || _saving) return;
    setState(() => _saving = true);
    try {
      final text = _text.text;
      final output = utf8.encode(
        '${_bom ? '\uFEFF' : ''}${_newline == '\n' ? text : text.replaceAll('\n', _newline)}',
      );
      if (widget.destination case final folder?) {
        await widget.storage.queueUpload(
          folder,
          widget.file.name,
          Stream.value(output),
        );
      } else {
        await widget.storage.queueTextEdit(widget.file, output);
      }
      if (!mounted) return;
      setState(() {
        _saved = true;
        _saving = false;
      });
      Navigator.of(context).pop(true);
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      showToast(t('Enregistrement impossible', 'Could not save changes'));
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
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return ListenableBuilder(
      listenable: _text,
      builder: (context, _) => PopScope(
        canPop: !_dirty && !_saving,
        onPopInvokedWithResult: (popped, _) {
          if (!popped && !_saving) _back();
        },
        child: Scaffold(
          backgroundColor: p.bg,
          appBar: AppBar(
            backgroundColor: p.bg,
            toolbarHeight: 56,
            leadingWidth: 48,
            titleSpacing: 0,
            shape: Border(bottom: BorderSide(color: p.line)),
            leading: Padding(
              padding: const EdgeInsets.only(left: 10),
              child: ArcheIconButton(
                icon: LucideIcons.arrowLeft,
                tooltip: t('Retour', 'Back'),
                onPressed: _saving ? null : _back,
              ),
            ),
            actions: [
              if (_ready && _markdown)
                Padding(
                  padding: const EdgeInsets.only(right: 10),
                  child: ArcheIconButton(
                    icon: LucideIcons.imagePlus,
                    tooltip: t('Insérer une image', 'Insert an image'),
                    onPressed: _saving || _embedding ? null : _insertImage,
                  ),
                ),
            ],
            title: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.file.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (widget.file.size != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      units(context, widget.file.size!),
                      style: TextStyle(fontSize: 11.5, color: p.muted),
                    ),
                  ),
              ],
            ),
          ),
          // Floats over the text, bottom right, like the reading tools.
          floatingActionButton: _ready
              ? OverlayButton(
                  onPressed: _canSave && !_saving ? _save : null,
                  tooltip: t('Enregistrer', 'Save'),
                  icon: LucideIcons.save,
                  busy: _saving,
                )
              : null,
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
                          'Une modification est déjà en cours. Consultez les tâches.',
                          'A change is already in progress. Check Tasks.',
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
                              hintText: t(
                                'Contenu du fichier',
                                'File contents',
                              ),
                              border: InputBorder.none,
                              enabledBorder: InputBorder.none,
                              focusedBorder: InputBorder.none,
                              // Room to scroll the last lines clear of the floating button.
                              contentPadding: const EdgeInsets.fromLTRB(
                                18,
                                18,
                                18,
                                96,
                              ),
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
}
