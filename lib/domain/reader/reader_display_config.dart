/// 阅读器系统通知栏显示模式。
enum StatusBarMode {
  native('native', '原生'),
  builtIn('built_in', '内置'),
  hidden('hidden', '隐藏');

  const StatusBarMode(this.id, this.label);

  final String id;
  final String label;

  static StatusBarMode fromId(String? id) {
    for (final value in StatusBarMode.values) {
      if (value.id == id) return value;
    }
    return StatusBarMode.native;
  }
}

/// 阅读器顶部「书名·章节」信息位置。
enum TopInfoPlacement {
  hidden('hidden', '隐藏'),
  pageTop('page_top', '正文顶部');

  const TopInfoPlacement(this.id, this.label);

  final String id;
  final String label;

  static TopInfoPlacement fromId(String? id) {
    if (id == hidden.id) return hidden;
    return pageTop;
  }
}

/// 翻页模式底部进度信息排布方式。
enum BottomInfoLayout {
  hidden('hidden', '隐藏'),
  centered('centered', '底部居中'),
  splitEdges('split_edges', '底部两侧'),
  builtInBar('built_in_bar', '状态栏');

  const BottomInfoLayout(this.id, this.label);

  final String id;
  final String label;

  static BottomInfoLayout fromId(String? id) {
    for (final value in BottomInfoLayout.values) {
      if (value.id == id) return value;
    }
    return BottomInfoLayout.centered;
  }
}

/// 滚动模式进度信息弹窗位置。
enum ScrollInfoMode {
  hidden('hidden', '隐藏'),
  floatingRight('floating_right', '右下小窗'),
  floatingLeft('floating_left', '左下小窗'),
  builtInBar('built_in_bar', '状态栏');

  const ScrollInfoMode(this.id, this.label);

  final String id;
  final String label;

  static ScrollInfoMode fromId(String? id) {
    for (final value in ScrollInfoMode.values) {
      if (value.id == id) return value;
    }
    return ScrollInfoMode.hidden;
  }
}
