import 'package:material_ui/material_ui.dart';

import '../features/library/library_page.dart';
import 'theme.dart';

class AnchorReaderApp extends StatelessWidget {
  const AnchorReaderApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'AnchorReader',
      debugShowCheckedModeBanner: false,
      theme: buildAnchorTheme(),
      home: const LibraryPage(),
    );
  }
}
