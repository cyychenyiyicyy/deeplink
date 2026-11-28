# Deeplink

[![Android CI](https://github.com/cyychenyiyicyy/deeplink/actions/workflows/android.yml/badge.svg)](https://github.com/cyychenyiyicyy/deeplink/actions/workflows/android.yml)

面向 Android 平板与手机的 DeepSeek 聊天和 DSH 远程连接客户端，使用 Flutter 和 Material 3 构建。

## 功能

| 功能 | 当前支持 |
| --- | --- |
| DeepSeek 聊天 | 直连官方 API，选择模型与思考强度，流式回复，停止、重新生成和复制 |
| 本地会话 | 会话历史、按标题搜索和草稿恢复，数据保存在设备的 SQLite 数据库 |
| 远程主机 | 认证已有的 DSH HTTPS 网关，浏览主机会话及其工作区和运行状态 |
| API Key | 设置页测试、替换或移除 API Key，通过验证后写入平台安全存储 |
| Android 界面 | 跟随系统明暗外观，手机用底部导航，宽屏可并排查看聊天和历史 |

## 安装测试版

系统要求为 Android 9（API 28）或更高版本。打开 [Android CI](https://github.com/cyychenyiyicyy/deeplink/actions/workflows/android.yml)，选择最近一次成功运行，在 **Artifacts** 下载 `Deeplink-android-debug`。解压后安装 `app-debug.apk`。

## 快速开始

**DeepSeek 聊天**

1. 在「设置」输入自己的 DeepSeek API Key，选择「测试并保存」。
2. 返回「聊天」，选择模型后发送消息。

**连接 DSH 主机**

1. 在「主机」输入已有 DSH 网关的 HTTPS 根地址与启动令牌。
2. 选择「连接主机」，认证成功后即可浏览远程会话。

## 本地开发

需要 Flutter Stable 3.50.1、JDK 17 和 Android SDK（目标 API 36）。连接 Android 设备或启动模拟器后，在仓库根目录运行。

```bash
flutter pub get
flutter run
```

运行检查与测试，或构建调试 APK。

```bash
dart format --output=none --set-exit-if-changed lib test
flutter analyze
flutter test
flutter build apk --debug
```

[Android CI 工作流](.github/workflows/android.yml) 在推送到 `main`、提出 Pull Request 或手动触发时运行。检查和测试通过后，上传调试 APK。

## 项目结构

| 路径 | 职责 |
| --- | --- |
| `lib/main.dart` | 应用主题、页面路由和自适应导航 |
| `lib/features/chat/` | DeepSeek 协议、会话状态和聊天界面 |
| `lib/features/hosts/` | DSH 网关认证、会话协议和主机界面 |
| `lib/features/settings/` | 模型连接测试及 API Key 设置 |
| `lib/data/` | 依赖注入、SQLite 会话存储与平台安全存储 |
| `test/` | 协议、存储与布局测试 |

## 开发方向

- 续接远程会话与远程消息流，补齐 DSH 中继配对和 SSH 接入。
- 评估接入 Codex 等其他会话或主机服务。

## 相关项目与文档

- [DeepSeek Chat Pad](https://github.com/cyychenyiyicyy/deepseek-chat-pad) 提供 DSH 网关协议及会话数据规则的参考。
- [DeepSeek API 文档](https://api-docs.deepseek.com/) 说明模型列表、认证与流式对话接口。
