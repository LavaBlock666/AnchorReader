import 'package:material_ui/material_ui.dart';

class WordNotePage extends StatefulWidget {
  const WordNotePage({super.key, required this.word, required this.initialNote});

  final String word;
  final String initialNote;

  @override
  State<WordNotePage> createState() => _WordNotePageState();
}

class _WordNotePageState extends State<WordNotePage> {
  late final TextEditingController _controller =
      TextEditingController(text: widget.initialNote);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('笔记 · ${widget.word}'),
        actions: [
          TextButton(
            onPressed: () => _controller.clear(),
            child: const Text('清空'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(_controller.text),
            child: const Text('保存'),
          ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: TextField(
          controller: _controller,
          autofocus: true,
          maxLines: null,
          expands: true,
          textAlignVertical: TextAlignVertical.top,
          decoration: const InputDecoration(
            border: OutlineInputBorder(),
            hintText: '记录这个词的笔记…',
          ),
        ),
      ),
    );
  }
}
