# Deeplink

[![Android CI](https://github.com/cyychenyiyicyy/deeplink/actions/workflows/android.yml/badge.svg)](https://github.com/cyychenyiyicyy/deeplink/actions/workflows/android.yml)

Deeplink 是面向 Android 手机和平板的 Flutter 客户端。它支持 DeepSeek 聊天、OpenAI 和 Anthropic 兼容的模型 API，也可以远程连接运行 DSH 的主机。

## 功能

| 功能 | 当前支持 |
| --- | --- |
| 模型 API | DeepSeek、OpenAI Chat Completions、Anthropic Messages 和自定义兼容地址。选择预设供应商后可直接填 API Key，也可手填自定义模型 ID |
| 模型与思考 | 在聊天输入栏点击模型，使用分档滑条调整支持的思考强度，再点模型名称切换供应商或模型 |
| 本地会话 | 会话历史、按标题搜索和草稿恢复，数据保存在设备的 SQLite 数据库 |
| 远程连接 | DSH Remote 中继账号登录、SSH 密码或私钥、HTTPS 网关启动令牌 |
| 远程会话 | 浏览、新建、发送消息、流式查看、停止、重命名、派生、置顶和归档。会话页还提供工作区文件预览和后台任务 |
| 主机管理 | 查看主机工作区、定时任务和运行记录，立即运行已有定时任务，启停可管理的插件 |
| Android 界面 | Material 3，跟随系统明暗外观。手机底部导航，平板侧栏导航和聊天历史并排显示 |

## 安装测试版

系统要求为 Android 9（API 28）或更高版本。打开 [最新 Release](https://github.com/cyychenyiyicyy/deeplink/releases/latest)，在 Assets 下载 `.apk` 安装。`main` 分支的测试构建可以从 [Android CI](https://github.com/cyychenyiyicyy/deeplink/actions/workflows/android.yml) 下载。

## 快速开始

**连接模型供应商**

1. 在「设置 → 添加供应商」搜索 DeepSeek、OpenAI、Anthropic 或其他供应商。供应商入口和模型资料来自内置目录，也可手动刷新在线目录。
2. 选择预设供应商并填写 API Key。连接自建服务时，选择「自定义 API」并填写协议和 API 地址。供应商不提供模型列表时，可填写模型 ID。
3. 返回「聊天」，由输入栏上的模型按钮进入思考设置。点击弹窗顶部的模型名称选择模型后发送消息。

**连接 DSH 主机**

1. 打开「主机」，选择 DSH Remote、SSH 或 HTTPS 网关。
2. DSH Remote 输入中继地址和邮箱账号，选择已注册主机。SSH 输入主机和认证信息，可启动 DSH Web 或接入已运行的实例。HTTPS 网关使用网关地址和启动令牌。
3. 首次连接 SSH 或 DSH Remote 时，与主机上显示的公钥指纹核对。进入主机后，通过「会话」「工作区」「连接」访问对应功能。

当前远程界面仍在补齐旧客户端的能力。扫码与 OAuth、P2P 通道、附件传输、会话分享与备份、权限交互、终端、插件市场和完整的定时任务编辑仍待迁移。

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

[Android CI 工作流](.github/workflows/android.yml) 在推送到 `main`、提出 Pull Request、推送版本标签或手动触发时运行。`main` 和版本标签使用固定证书签名，Pull Request 生成调试包。推送与 `pubspec.yaml` 版本匹配的 `v*` 标签后，Actions 会检查证书并自动发布 APK 和 SHA-256 到 GitHub Releases。带预发行后缀的标签会发布为预览版，例如 `v0.2.0-dev.1`。

从 `v0.1.0` 调试签名过渡到固定签名时，Android 会将它们视为不同签名的安装包。后续使用同一证书签发的版本可直接覆盖升级。

## 项目结构

| 路径 | 职责 |
| --- | --- |
| `lib/main.dart` | 应用主题、页面路由和自适应导航 |
| `lib/features/chat/` | 模型 API、会话状态和聊天界面 |
| `lib/features/models/` | 供应商目录、模型列表和思考强度设置 |
| `lib/features/hosts/` | DSH Remote、SSH、HTTPS 网关和远程主机界面 |
| `lib/features/settings/` | 模型连接测试及 API Key 设置 |
| `lib/data/` | 依赖注入、SQLite 会话存储与平台安全存储 |
| `test/` | 协议、存储与布局测试 |

## 开发方向

- 补齐远程会话、工作区和主机管理的高级操作。
- 评估接入 Codex 等其他会话或主机服务。

## 相关项目与文档

- [DeepSeek Chat Pad](https://github.com/cyychenyiyicyy/deepseek-chat-pad) 提供 DSH 网关协议及会话数据规则的参考。
- [DeepSeek API 文档](https://api-docs.deepseek.com/) 说明模型列表、认证与流式对话接口。
- [Models.dev](https://models.dev/) 和 [OpenModels](https://openmodels.run/) 提供模型元数据和供应商目录。
- [DSH Remote](https://github.com/liguobao/ds-harness-remote) 提供 DSH 中继协议和主机组件。
