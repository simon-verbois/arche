import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';

import 'style.dart';

String displayChangelog(String source) => source
    .trim()
    .replaceFirst(RegExp(r'^# Changelog\s*'), '')
    .replaceFirst(RegExp(r'^## \[Unreleased\]\s*(?=## )', multiLine: true), '')
    .trim();

class ChangelogPage extends StatelessWidget {
  const ChangelogPage({super.key});

  static final _content = rootBundle
      .loadString('CHANGELOG.md')
      .then(displayChangelog);

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Changelog')),
    body: FutureBuilder<String>(
      future: _content,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return EmptyNotice(
            tr(
              context,
              'Impossible de charger le changelog.',
              'Could not load the changelog.',
            ),
          );
        }
        final content = snapshot.data;
        if (content == null) {
          return const Center(child: CircularProgressIndicator());
        }
        return Markdown(
          data: content,
          padding: const EdgeInsets.fromLTRB(19, 12, 19, 32),
        );
      },
    ),
  );
}
