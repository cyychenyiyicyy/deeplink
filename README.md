# Deeplink

[![Android CI](https://github.com/cyychenyiyicyy/deeplink/actions/workflows/android.yml/badge.svg)](https://github.com/cyychenyiyicyy/deeplink/actions/workflows/android.yml)

Deeplink 是面向 Android 手机和平板的 Flutter 客户端。它支持 DeepSeek 聊天、OpenAI 和 Anthropic 兼容的模型 API，也可以远程连接运行 DSH 的主机。

## 功能

| 功能 | 当前支持 |
| --- | --- |
| 模型 API | DeepSeek、OpenAI Chat Completions、Anthropic Messages 和自定义兼容地址。可搜索在线供应商并用 API Key 连接，也可手填自定义模型 ID |
| 模型与思考 | 在聊天输入栏点击模型，使用分档滑条调整支持的思考强度，再点模型名称切换供应商或模型 |
| 消息渲染 | 本地与远程会话共用 Markdown、GFM 表格、代码块和 LaTeX，思考与工具详情可展开 |
| 本地会话 | 会话历史、草稿和可选联网搜索。搜索是交给模型的 `web_search` 工具，模型按需调用，最多三轮；来源可查看 |
| 历史导入 | 「设置 → 数据」里导入 DeepSeek 官方 App 导出的历史包（`deepseek_data-日期.zip`，导出格式 v3）：会话、思考、图片都进来，按 `current_message_id` 还原当前分支。**包多大都行**——自研流式 ZIP 读取（只读中央目录，条目按 64 KB 边读边解、图片直接落盘），不把整包读进内存；带实时解析进度，可随时取消 |
| 远程连接 | DSH Remote 邮箱密码与服务器支持的第三方浏览器或扫码授权、SSH 密码或私钥、HTTPS 网关启动令牌 |
| 远程会话 | 宽屏上会话列表常驻左侧、会话留在同一页（不再进单独页面，也没有返回键），手机上列表收进抽屉；列表按最近活动分组（今天/昨天/近 7 天/更早），可搜索与筛选；「新对话」先写再发，发出去才创建会话。可发送、停止、重命名、派生、置顶和归档，会话与草稿可缓存。往上滑到更早那端会**自动翻页**加载历史，不用点按钮 |
| 远程附件 | 会话里可以发**图片**（内联进 prompt，一条消息最多 20 张，对齐远程主机默认上限）和**文件**（先 `fileUploads/upload` 换回执，再随消息发）。新对话也一起发——之前那条路会把附件丢掉。模型读不了图片时自动改成文件发一次，消息不会白丢 |
| 会话设置 | 输入框上方直接选**模型与思考强度**、**权限模式**；新对话还能选 **agent 预设（模式）** 与 **工作区**，首次发送时按顺序落到会话上并记住上次选择 |
| 人与会话 | **权限审批**弹窗（允许一次 / 拒绝）、**提问**弹窗（选项 + 手动输入）、**目标**与**计划**条显示在输入框上方、运行中发送可选**插话 / 排队 / 打断**三种方式 |
| 远程消息 | 工具调用按 callId 归并成一行（支持 `tool/call`、`tool/result`、助手消息里的工具块三种来源），展开是等宽代码井；**交付文件固定显示在会话末尾**，点击走工作区预览 |
| 远程文件 | 浏览工作区，预览文本、Markdown、图片与 PDF；分块下载并使用 Android 文件选择器保存 |
| 主机管理 | 查看主机工作区、定时任务和运行记录，立即运行已有定时任务，启停可管理的插件 |
| 检查更新 | 「设置 → 关于与更新」里手动检查 GitHub Releases；打开「预览版本（dev 渠道）」会把 -dev.N 一起检查，启动时也可自动检查一次 |
| Android 界面 | Material 3，跟随系统明暗外观。手机底部导航，平板侧栏导航和聊天历史并排显示。本地/远程的会话列表都能收起；token 集中在 `lib/ui/deeplink_ui.dart`，字号可在「设置 → 对话字号」调整 |
| 宠物 | 站在输入框上方胶囊的顶边上（胶囊那排收起来时站回输入框），**在整条会话容器里左右任意走**，摸一下会跳；一轮做完、出错、等你确认时会冒气泡。内置三只（靛蓝小鲸、小像素鱼、云朵团），可在「设置 → 宠物」选大小（小/标准/大/自定义 50%–300%）、安静模式，并导入自己的宠物包（与 dsh-Go 的宠物包同格式，上限也照它的：整包 64MB、单表 8MB） |
| 运行状态 | 生成时输入框上方有一行「它在干嘛」：在等模型、在想、在写，或者按工具名说「正在翻文件 / 正在改代码 / 正在跑命令」，每 6–10 秒换一句（自己创作的文案，深夜和清早还有几句不同的） |

## 安装测试版

系统要求为 Android 9（API 28）或更高版本。打开 [最新 Release](https://github.com/cyychenyiyicyy/deeplink/releases/latest)，在 Assets 下载 `.apk` 安装。`main` 分支的测试构建可以从 [Android CI](https://github.com/cyychenyiyicyy/deeplink/actions/workflows/android.yml) 下载。

## 快速开始

**连接模型供应商**

1. 打开「设置 → 添加供应商」。应用自动读取 OpenModels 供应商目录和 Models.dev，列出具备兼容 API 地址的供应商。在线目录不可用时显示内置目录，并提供刷新。
2. 选择预设供应商并填写 API Key。连接自建服务时，选择「自定义 API」并填写协议和 API 地址。供应商不提供模型列表时，可填写模型 ID。
3. 返回「聊天」，由输入栏上的模型按钮进入思考设置。点击弹窗顶部的模型名称选择模型后发送消息。

OpenCode Go 的聊天模型由其公开模型接口提供。Deeplink 会为同一对话重复使用 `x-opencode-session`。API Key 在首次推理时验证。 [OpenCode Go 文档](https://opencode.ai/docs/console/go/)

在输入栏打开「联网」后，模型会在需要时调用 `web_search`（最多三轮、每次搜索的来源可查），普通问答不会强制搜索。可在「设置 → 联网搜索」选择服务。Exa 无需 API Key，Tavily 使用单独配置的 Key，DeepSeek 使用已保存的官方 DeepSeek API Key。

**界面与字号**

字号、圆角、间距、动效时长都定义在 `lib/ui/deeplink_ui.dart`，页面里不再写字面量。正文基准 15，可在「设置 → 对话字号」按小/标准/大/特大调整。

**连接 DSH 主机**

1. 打开「主机」，选择 DSH Remote、SSH 或 HTTPS 网关。
2. DSH Remote 可用邮箱密码登录，或从当前中继公布的第三方登录方式中选择浏览器授权或让另一台设备扫码。授权后选择已注册的主机。SSH 可启动 DSH Web 或接入已运行的实例。HTTPS 网关使用网关地址和启动令牌。
3. 首次连接 SSH 或 DSH Remote 时，与主机上显示的公钥指纹核对。连接后平板侧栏展示远程会话，手机进入会话列表。「主机设置」可打开工作区和其他主机工具。
4. DSH Remote 会保存可刷新的设备登录状态和上次连接的主机。检测到断线后会自动重连，最后一次失败会显示错误和重连入口。手动断开会停止重连，可在 DSH Remote 账户页单独退出登录。
5. 会话工具栏可浏览工作区文件；主机声明的交付文件显示在会话末尾。输入框上方可换模型/思考强度/权限，新对话还能选模式与工作区。「设置 → 远程会话缓存」可停用或清除设备上的远程缓存。

**宠物**

「设置 → 宠物」里挑一只（内置三只，也可以导入），再调大小：**小 / 标准 / 大**，或**自定义**拖滑条（标准的 50%–300%，拖动时上面实时预览）。宠物站在输入框上方那排设置胶囊的顶边上，那排收起来（离线、只读）时站回输入框。左右拖动时走的是**整条会话容器**，不是脚下那条胶囊——胶囊只决定它站多高。点一下它会跳一下，长按能打开宠物设置或直接「不显示」。

导入的宠物包是一个 ZIP：里面有 `pack.json` 和它点名的 PNG 帧表，格式与 dsh-Go 的宠物包（schema 1）一致，只读展示要用的字段（画布、站立点、内容框、动画表、状态映射）；那边的 `hitBoxes`、`roam` 等悬浮窗/工坊字段读到也不报错，只是不用。装好放在应用私有目录 `pets/<id>/`，长按列表里导入的那只可以删掉。

当前远程界面仍在补齐旧客户端的能力。主机设备配对、P2P 通道、会话分享与备份、终端、插件市场和完整的定时任务编辑仍待迁移。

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
| `lib/ui/deeplink_ui.dart` | 字号、间距、圆角、动效 token 与共用小部件 |
| `lib/features/chat/` | 模型 API、会话状态和聊天界面 |
| `lib/features/chat/import/` | DeepSeek 官方历史包的解析、流式导入与进度界面 |
| `lib/features/models/` | 供应商目录、模型列表和思考强度设置 |
| `lib/features/hosts/` | DSH Remote、SSH、HTTPS 网关、会话列表与远程会话界面 |
| `lib/features/settings/` | 模型连接测试、API Key 与外观设置 |
| `lib/features/pets/` | 宠物：`pack.json` 解析与动画、落点（胶囊）、宠物层、选择器与设置页 |
| `lib/features/hosts/running_status.dart` | 生成中的那行状态文案：「它在干嘛」的阶段判断与换句 |
| `lib/data/` | 依赖注入、SQLite 会话存储、平台安全存储、最小 ZIP 读取与流式 ZIP 读取 |
| `tool/make_pets.py` | 生成内置宠物素材（`assets/pets/<id>/`），改画法就改它再重跑 |
| `test/` | 协议、存储、布局、宠物包与宠物落点的测试 |

## 开发方向

- 补齐远程会话、工作区和主机管理的高级操作。
- 评估接入 Codex 等其他会话或主机服务。

## 相关项目与文档

- [DeepSeek Chat Pad](https://github.com/cyychenyiyicyy/deepseek-chat-pad) 提供 DSH 网关协议及会话数据规则的参考。
- [DeepSeek API 文档](https://api-docs.deepseek.com/) 说明模型列表、认证与流式对话接口。
- [Models.dev](https://models.dev/) 和 [OpenModels](https://openmodels.run/) 提供模型元数据和供应商目录。
- [DSH Remote](https://github.com/liguobao/ds-harness-remote) 提供 DSH 中继协议和主机组件。
