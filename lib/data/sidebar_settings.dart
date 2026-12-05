import 'package:flutter_riverpod/flutter_riverpod.dart';

/// 宽屏左侧那条「会话列表」栏是否展开。
///
/// 本地会话（历史栏）和远程会话（主机会话列表）各记一份：用户收起其中一边，
/// 不该把另一边也一起收掉。只记在进程内——收起是个临时动作，下次启动回到展开
/// 更符合预期，也免得多一次安全存储读写。

class SidebarOpen extends Notifier<bool> {
  @override
  bool build() => true;

  void setOpen(bool value) {
    if (state != value) state = value;
  }
}

final localSidebarOpenProvider = NotifierProvider<SidebarOpen, bool>(
  SidebarOpen.new,
);

final remoteSidebarOpenProvider = NotifierProvider<SidebarOpen, bool>(
  SidebarOpen.new,
);
