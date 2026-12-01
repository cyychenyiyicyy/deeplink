/// 应用根部的本地化配置。
///
/// 这里必须同时给出**两套** Material 的本地化：
///
/// - `package:material_ui` —— 主界面自己用的那套 Material（Flutter 3.47 起 Material
///   搬进了这个包）；
/// - `package:flutter/material.dart` —— SDK 里那份还没迁移的旧 Material，
///   `flutter_markdown_plus`（消息正文）仍在用它构建 `SelectableText`。
///
/// 为什么非得放在根上：文字选择条会被插到**根 Overlay**（
/// `Overlay.of(context, rootOverlay: true)`），拿不到 `MessageContent` 内部那份局部
/// `Localizations`。少了 SDK 那一套时，长按选字会抛「No MaterialLocalizations found」，
/// 选择条那一层是全屏的 `_CaptureAll`，于是整屏被 `RenderErrorBox` 的浅灰底
/// （release 下 `0xF0C0C0C0`）盖住、点什么都没反应，只能按返回键退出。
///
/// 两套 delegate 的 `type` 不同，`Localizations` 按 type 去重，互不冲突；顺序上
/// material_ui 在前，保证主界面拿到的还是它自己那套。
library;

import 'package:flutter_localizations/flutter_localizations.dart' as sdk;
import 'package:material_ui/material_ui.dart';

const List<LocalizationsDelegate<dynamic>> deeplinkLocalizationsDelegates = [
  ...GlobalMaterialLocalizations.delegates,
  // flutter_localizations 里这份也已经标了 deprecated（官方让用 material_ui 那套），
  // 但 flutter_markdown_plus 一天没迁过去，SDK 那份 Material 就还得有人喂；
  // 等它迁完，这两行连同 main.dart 里的 sdk_ui.Theme 一起删。
  // ignore: deprecated_member_use
  ...sdk.GlobalMaterialLocalizations.delegates,
];
