import 'dart:io';

import 'package:anchor_reader/data/services/epub/epub_parser_service.dart';
import 'package:anchor_reader/domain/reader/epub/epub_document.dart';

Future<void> main(List<String> args) async {
  final doc = await const EpubParserService().parseFile(File(args.first));
  final counts = <EpubBlockType, int>{};
  var anchors = 0;
  var links = 0;
  for (final chapter in doc.chapters) {
    for (final block in chapter.blocks) {
      counts[block.type] = (counts[block.type] ?? 0) + 1;
      if (block.anchor != null) anchors++;
      links += block.inlines.where((i) => i.href != null).length.toInt();
    }
  }
  stdout.writeln('title=${doc.title} author=${doc.author}');
  stdout.writeln('chapters=${doc.chapters.length} toc=${doc.toc.length} anchors=$anchors links=$links');
  stdout.writeln('blocks=$counts');
  final c1 = doc.chapters.firstWhere((c) => c.title.contains('Chapter 1'));
  for (final b in c1.blocks.take(8)) {
    stdout.writeln('  [${b.type}] align=${b.align} indent=${b.indentEm} center=${b.centered} text=${b.text.substring(0, b.text.length > 30 ? 30 : b.text.length)}');
  }
  for (var i = 0; i < doc.chapters.length; i++) {
    final ch = doc.chapters[i];
    if (i < 12) stdout.writeln('ch $i title=[${ch.title}] blocks=${ch.blocks.length} first=[${ch.blocks.isEmpty ? '' : ch.blocks.first.text}]');
  }
  for (final entry in doc.toc.take(8)) {
    stdout.writeln('toc: ${entry.chapter} ${entry.anchor} ${entry.title}');
  }
}
