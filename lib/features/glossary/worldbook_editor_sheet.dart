import 'package:material_ui/material_ui.dart';

import '../../domain/translation/worldbook_config.dart';
import 'worldbook_tab_panel.dart';

Future<void> showWorldbookEditorSheet(
  BuildContext context, {
  required String bookId,
  required String bookTitle,
  String? collectionId,
  String? collectionName,
  int maxChars = fixedWorldbookMaxChars,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (ctx) => Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        4,
        20,
        16 + MediaQuery.of(ctx).viewInsets.bottom,
      ),
      child: SingleChildScrollView(
        child: WorldbookTabPanel(
          bookId: bookId,
          bookTitle: bookTitle,
          collectionId: collectionId,
          collectionName: collectionName,
          maxChars: maxChars,
          showTitleHeader: true,
          onCancel: () => Navigator.of(ctx).pop(),
          onSaved: () => Navigator.of(ctx).pop(),
        ),
      ),
    ),
  );
}
