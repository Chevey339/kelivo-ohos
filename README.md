<p align="center">
  <img src="./kelivo-ArkTS/docs/banner.png" alt="Kelivo-ArkTS" width="100%" />
</p>

<h1 align="center">Kelivo-ArkTS</h1>

<p align="center">
  <strong>HarmonyOS NEXT（API 26.0.1）纯原生 ArkTS 多模型 AI 对话、MCP 与 Agent 自动化工作台（附根目录 Flutter OpenHarmony 源码）</strong>
</p>

<p align="center">
  <strong>简体中文</strong> · <a href="./README.en.md">English</a> · <a href="./kelivo-ArkTS/README.md">ArkTS 子目录文档</a>
</p>

<p align="center">
  <a href="https://github.com/peryixing-lab/Kelivo-ArkTS/tree/kelivo-ArkTS"><img src="https://img.shields.io/badge/Branch-kelivo--ArkTS-7C3AED?style=flat-square" alt="kelivo-ArkTS Branch" /></a>
  <img src="https://img.shields.io/badge/HarmonyOS-NEXT%20API%2026.0.1%20%C2%B7%20ArkTS-111111?style=flat-square" alt="HarmonyOS NEXT API 26.0.1 ArkTS" />
  <img src="https://img.shields.io/badge/Features-MCP%20%C2%B7%20Sandbox%20%C2%B7%2026%20Search-9333EA?style=flat-square" alt="MCP Sandbox 26 Search" />
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-AGPL--3.0-blue.svg?style=flat-square" alt="AGPL-3.0 License" /></a>
</p>

<p align="center">
  <a href="#从源码构建与单元测试"><strong>源码构建</strong></a> ·
  <a href="#这个应用能帮你搞定什么">核心功能</a> ·
  <a href="#鸿蒙沙箱安全与权限说明">安全与权限</a> ·
  <a href="#项目结构">项目结构</a> ·
  <a href="#开源协议与致谢">开源协议</a>
</p>

---

> 想在纯血鸿蒙手机、平板或 2in1 设备上获得媲美桌面端的多模型 AI 工作台体验——既要支持 OpenAI / Anthropic / Gemini / ChatGPT 订阅与多 Key 轮询，又要自带 MCP 工具链、本地沙箱文件读写、多标签内置浏览器与 960vp 平板三栏分栏，同时完全脱离跨平台套壳？

在 HarmonyOS NEXT 上寻找全功能 AI 客户端时，通常会遇到这几个现实卡点：

- 跨平台移植或 WebView 套壳应用在鸿蒙平板宽屏分栏、沉浸光感材质、系统安全沙箱与 Asset Store 密钥托管上难以做到原生级契合；
- 大多数移动端对话软件只停留在纯聊天层面，缺少可审批的 MCP 多轮工具循环、隔离文件工作区、26 种联网搜索适配器与可交互 GenUI 渲染；
- 从其他生态（Flutter Kelivo / Cherry Studio / Chatbox）迁移历史对话、助手设定与加密云备份时，往往缺乏完整的格式对齐与无损导入能力。

本仓库同时包含两个版本：
- **[`kelivo-ArkTS/`](kelivo-ArkTS/)（主推）**：基于 **HarmonyOS NEXT（API 26.0.1 · 兼容 26.0.0 · Stage 模型 · 纯粹 ArkTS / ArkUI）** 原生重构打造，交互体验、协议能力与生态格式全面对齐上游 [Chevey339/kelivo](https://github.com/Chevey339/kelivo)，深度融合系统安全沙箱、Asset Store、RelationalStore SQLite、ArkWeb 8 标签浏览器与鸿蒙沉浸光感窗口适配。
- **根目录（`lib/`、`ohos/`、`assets/`、`pubspec.yaml`）**：保留 Flutter OpenHarmony 移植版源码供参考与对照（原版说明见 [README_ZH_CN.md](README_ZH_CN.md)）。

---

## 这个应用能帮你搞定什么？

### 1. 多协议模型服务与供应商配置
- **全协议族支持**：OpenAI Chat Completions、OpenAI Responses API (`/responses`)、Anthropic Messages（含 Prompt Caching）、Google Gemini、Vertex AI（含生图模式 `generateImages`）。
- **多模型与多密钥池**：单服务商多模型管理（视觉/工具/推理/生图能力标注与自动识别）、Ollama 本地能力探测；多 API Key 轮询池（轮询 / 优先级 / 最少使用 / 随机 + 429 自动冷却退避）。
- **企业网络与自定义**：HTTP Proxy 代理配置、自定义请求头 / Body JSON、自动指数退避重试、API 余额查询、服务商 `ai-provider:v1:` 二维码扫码/生成。
- **ChatGPT 订阅登录**位于「供应商 → OpenAI → 配置」，也可从新增供应商的「配置」页进入。选择「使用 ChatGPT 登录」，在系统浏览器授权套餐用量后返回应用。Kelivo 按账号读取模型列表，使用官方 Responses API 发送请求。在已连接的供应商中可重新授权或打开「管理用量」。[OpenAI 接入说明](https://developers.openai.com/siwc/token-sharing-open-source)
- **OpenCode Go 订阅额度**可在供应商的「配置」页查看。绑定主 API 密钥后，页面显示 5 小时、周、月额度的剩余百分比与重置时间。「模型」页用于获取和编辑模型。

### 2. 对话工作台与富交互渲染
- **SQLite 持久化架构**：基于 `@kit.ArkData` `relationalStore` 存储会话、消息、HTTP 请求日志、上下文发送快照及每日 Token 统计，首次启动自动迁移旧版 JSON 数据；敏感密钥全程托管于 `@kit.AssetStoreKit`。
- **完整 Markdown + GenUI 引擎**：支持 H1–H6、GFM 表格、任务列表、代码语法高亮与一键复制、块级/行内数学公式，以及上游特色 **`kelivo-ui` 原生可交互组件渲染（卡片、指标、进度条、柱状图、状态按钮）**。
- **Artifacts 与网页预览**：内置 ArkWeb Rich Preview 支持 HTML、SVG、Mermaid、PlantUML、LaTeX 与 `*.app.html` 持久化应用桥接（`kelivo.readJson` / `saveJson`）。
- **高级消息操作**：多版本重新生成与 `< ›` 切换、行内/全文编辑、消息引用回复、会话分支（Fork）、单条/多选导出（Markdown/纯文本）、无痕对话（Ephemeral）、对话内搜索、大纲 Mini-map、AI 自动命名与猜你想问建议、PDF/DOCX/图片/音频/代码多附件及图片 OCR。
- **上下文工程**：上下文环形预算监控、就地摘要压缩、撤销压缩、压缩派生新对话，以及分角色默认模型（对话/命名/翻译/OCR/记忆）。

### 3. 联网搜索、MCP 与设备生态工具
- **26 种搜索引擎适配器**：免密钥引擎（DuckDuckGo、Bing HTML 等）及商业/自建引擎（Tavily、SearXNG、Exa、Brave、Perplexity 等），支持多 Key 轮询、`pre_search` 预搜索与 `agent_tool` 模型自主调用模式切换，配合 `web_fetch` 抓取正文。
- **多 MCP 服务商中心**：同时托管多个 Streamable HTTP 与 Legacy SSE 服务器，兼容 `mcpServers` JSON 导入，内置 `kelivo_fetch_url`，支持单工具启停、免审批开关与 Agent 多轮工具调用循环（含 Unified Diff 预览、内联审批卡片、完全访问模式）。
- **本地沙箱工作区（Sandbox Workspaces）**：在应用沙箱 `filesDir/workspaces/` 下建立隔离工作区，支持本地文件导入与浏览/编辑，向模型开放 `read_file`、`write_file`、`edit_file`（返回 Unified Diff）、`list_dir`、`glob`、`grep`、`view_image`，并在输出中自动脱敏环境变量密钥（`***`）。
- **Agent Skills 技能包**：内置 `visualize`（`kelivo-ui`）与 `skill-creator`，支持从 GitHub 仓库/链接、`SKILL.md` 与 ZIP 压缩包导入技能，通过渐进式披露按需调用 `read_skill`。
- **多标签内置浏览器 + 平板三栏分栏**：最多同时保持 8 个 live `Web` 标签页与书签管理，支持 `kelivo://workspace/...` 本地预览及 **19 个浏览器控制动作**（`open` / `render` / `extract` / `snapshot` / `click` / `type` / `select_option` / `press` / `scroll` / `wait` / `evaluate` 等）；960vp 及以上平板宽屏可开启三栏（历史 + 对话 + 浏览器/工作区）工作台。
- **设备与交互工具**：`get_time_info`、`calculate`（无 `eval()` 安全递归下降数学求值器）、`clipboard_tool`、`text_to_speech`、`read_chat_context`、交互式卡片挂起提问 `ask_user_input`、授权后访问系统日历（`calendar_query` / `calendar_create`）与位置（`get_current_location`）。

### 4. 记忆、提示词工程、语音、同步与个性化
- **长期记忆中心**：对话后门控自动提炼身份/工作流/语气/指令与用户画像、相似度去重合并、缓存友好系统块注入，并向模型提供 `memory_search` / `memory_save` / `memory_delete` 工具。
- **高级助手与角色工程**：4 标签页助手编辑器（头像、标签、专属模型、背景色调、模板变量 `{{date}}` / `{{user_name}}` 等、Few-shot 预设消息、专属 MCP/Skill/世界书/工作区绑定、正则 `input/output/display` 规则、快捷短语），以及 SillyTavern/Kelivo 世界书 JSON 导入导出和指令注入卡片（含苏格拉底学习模式）。
- **语音 TTS / ASR**：系统离线朗读 + 11 种云端 TTS 播放器（悬浮控制栏）+ 原生实时麦克风听写与云端语音转文字。
- **全量同步、备份与第三方迁移**：WebDAV 与 S3（AWS SigV4）云备份、AES-256-GCM + PBKDF2-SHA256 加密、范围勾选备份、本地快照（恢复前自动安全快照），以及 Flutter Kelivo 全版本 / Cherry Studio / Chatbox 导入器。
- **统计、诊断、定时任务与系统集成**：91 天 Token 热力图、14 天分布柱状图、模型/助手排行；HTTP 与上下文抓包日志、沙箱空间分析清理、工具 Schema 描述覆写；自动化定时任务与启动补运行；双语翻译面板；6 套双模调色盘、气泡质感、壁纸、字体缩放与 **6 国语言（简中/繁中/English/한국어/Русский/Türkçe）**；震动反馈、屏幕常亮、完成通知与系统分享文本接收入口。

### 5. HarmonyOS 沉浸光感、全屏窗口与 API 26.0.1 增量适配
- **全局光感材质方案 (`ohos.arkui.UIMaterial.state = "enable"`)**：主对话页通过 `WithTheme` + `Navigation` (`BarStyle.STACK` + `ScrollEffectType.GRADUAL_BLUR`) 实现标题栏与对话列表的纵向渐进模糊融合；顶部标题栏圆形按键使用 `ButtonType.Circle` + `ButtonStyleMode.TEXTUAL` + `ImmersiveMaterial` (`ULTRA_THIN` / `colorInvert`)，仅附着在 `Navigation` 标题栏、弹出菜单 (`bindMenu`)、`promptAction.showToast`、`bindSheet`（按设备能力切换系统材质或降级模糊）及 `Toggle`/`Slider` 控件等官方支持作用域，避免越界失效。
- **全屏沉浸窗口与多形态避让 (`WindowController`)**：在 `EntryAbility` 窗口加载后启用 `setWindowLayoutFullScreen(true)`，统一计算系统栏、手势导航条、屏幕挖孔（横竖屏/双挖孔）及悬浮窗/自由多窗右上角标题避让矩形 (`getTitleButtonRect()`，`vp`)，并将 `windowTopInsetVp`、`windowBottomInsetVp`、`windowTitleRightAvoidVp`、`windowFocused`、`windowFocusChangeReason` 与 `reduceMotionEnabled` 等发布至 `AppStorage`；同步响应系统深浅色切换、窗口焦点变化（API 26.0.1+）与减弱动画无障碍设置，并在窗口销毁时还原系统栏属性与注销命名监听。
- **能力探测与优雅降级**：在 `ImmersiveMaterialStyle` 中先判断 `typeof deviceInfo.apiAvailable === 'function' && deviceInfo.apiAvailable('26.0.0')`（以及针对 API 26.0.1 特性的 `deviceInfo.apiAvailable('26.0.1')`）与 `uiMaterial.isImmersiveMaterialSupported()`，并通过 `runtimeApiVersionLabel()` 展示实时语义化 API 版本、通过 `hdsMaterial.getSystemMaterialTypes()`（API 23+）探测设备实时支持等级；设备不支持或用户在 **外观 -> 沉浸光感与空间视觉** 关闭开关时，自动退回到 `BlurStyle.COMPONENT_THICK` / `COMPONENT_ULTRA_THICK` 与标准半透明玻璃层，窗口安全区避让与极性随系统深浅色切换继续生效。
- **API 26.0.1 增量能力与受限权限安全探测**：在兼容 26.0.0 的前提下分层接入 `BackgroundTasksKit` (`startContinuousTask` / `updateDataTransferProgress`)、ArkWeb 白屏监听归因 (`enableBlankScreenMonitor` / `onMonitoredBlankScreen`)、`Navigation.configuration({ recyclePagesOnLowMemory: true })` / `preloadPath`、`LazyForEach` 增量数据同步 (`ChatMessageDataSource` + `onDataReloaded(true)`)、TaskPool + `JSON.parseSendable` 异步备份解析、`DialogPresenter`、`SheetTitleBarHoverMode`、`AudioSessionScene.AUDIO_SESSION_SCENE_VOICE_MESSAGE`、原生 `PDFKit` 附件预览 (`PdfView` + `HighlightRect`)、`HdsColorPicker` 可视化取色、`PickerColorMode`、`StartOptions.preferDefaultBrowser` 及 `RuntimeDiagnostics`（`hidebug.getAppRunningUniqueId`、`deviceInfo.kernelVersion`、`hiAppEvent.registerExternalLogManager`）；针对 `EXEC_CLI_TOOL` / `UPDATE_SCOPE_FONT` / `WINDOW_TOPMOST` 等受限或 ACL 权限能力仅在「系统探测」页签内执行只读 `canIUse` 与 `checkAccessTokenSync` 探测，不在 `module.json5` 中越权声明。

---

## 鸿蒙沙箱安全与权限说明

受 HarmonyOS NEXT 安全机制限制，应用不直接访问主机任意终端 Shell 或根目录文件系统：
1. 代码与文件工作区严格限制于应用内部沙箱目录（`filesDir/workspaces/<id>/`），并通过路径规范化拦截越界访问。
2. 涉及敏感硬件或隐私的权限（麦克风、日历读写、精确定位、通知）均仅在用户主动开启对应功能或模型调用对应工具触发运行时授权对话框时申请，并可在系统设置中随时撤回。

---

## 从源码构建与单元测试

ArkTS 工程位于 [`kelivo-ArkTS/`](kelivo-ArkTS/)，其 `targetSdkVersion` 与 `modelVersion` 为 HarmonyOS `26.0.1`（`compatibleSdkVersion` 保持 `26.0.0` 以兼容 26.0.0 设备），支持 `phone`、`tablet` 与 `2in1`。

在 macOS 默认 DevEco Studio 安装目录下执行：

```sh
cd kelivo-ArkTS
studio=/Applications/DevEco-Studio.app/Contents
export JAVA_HOME="$studio/jbr/Contents/Home"
export DEVECO_SDK_HOME="$studio/sdk"
export PATH="$JAVA_HOME/bin:$studio/tools/node/bin:$PATH"

# 构建 HAP 调试包
"$studio/tools/hvigor/bin/hvigorw" --mode module -p product=default -p module=entry@default assembleHap --no-daemon

# 构建 Release HAP 包（产物位于 entry/build/default/outputs/default/）
"$studio/tools/hvigor/bin/hvigorw" --mode module -p product=default -p module=entry@default -p buildMode=release assembleHap --no-daemon

# 运行本地 ArkTS 单元测试 (entry/src/test/LocalUnit.test.ets)
"$studio/tools/hvigor/bin/hvigorw" --mode module -p product=default -p module=entry@default test --no-daemon
```

> **签名配置说明**：默认仓库配置不包含本机签名证书，以上 `assembleHap` 命令在全新检出或 CI 环境下会直接输出未签名 HAP（`entry-default-unsigned.hap`）。如需生成可安装到真机的已签名 HAP，可在 DevEco Studio 中通过 **File → Project Structure → Signing Configs** 配置签名，或将本地 `signingConfigs` 写入已被 `.gitignore` 忽略的 `kelivo-ArkTS/build-profile.local.json5`（`hvigorfile.ts` 会在构建时自动合并，例如 `{ "signingConfig": "default", "signingConfigs": [...] }`）。

---

## 项目结构

| 路径 | 说明 |
| :--- | :--- |
| [`kelivo-ArkTS/`](kelivo-ArkTS/) | **HarmonyOS NEXT 原生 ArkTS 工程（主推版本）** |
| [`kelivo-ArkTS/AppScope/`](kelivo-ArkTS/AppScope/) | 应用级配置、包标识与全局静态资源 |
| [`kelivo-ArkTS/entry/src/main/ets/entryability/`](kelivo-ArkTS/entry/src/main/ets/entryability/) | Stage 模型入口 `EntryAbility` 与全屏沉浸窗口生命周期管理 |
| [`kelivo-ArkTS/entry/src/main/ets/pages/Index.ets`](kelivo-ArkTS/entry/src/main/ets/pages/Index.ets) | 主对话工作台、平板三栏分栏与导航入口 |
| [`kelivo-ArkTS/entry/src/main/ets/components/`](kelivo-ArkTS/entry/src/main/ets/components/) | ArkUI 富文本 Markdown、`kelivo-ui` GenUI 组件、审批卡片、PDF 预览与多标签浏览器视图 |
| [`kelivo-ArkTS/entry/src/main/ets/core/`](kelivo-ArkTS/entry/src/main/ets/core/) | 多协议模型客户端、MCP/沙箱/浏览器工具循环、SQLite 数据库、长期记忆、WebDAV/S3 加密备份、API 26.0.1 能力探测与沉浸光感窗口控制器 |
| [`kelivo-ArkTS/entry/src/test/`](kelivo-ArkTS/entry/src/test/) | 本地 ArkTS 单元测试（`LocalUnit.test.ets`） |
| [`lib/`](lib/) · [`ohos/`](ohos/) · [`assets/`](assets/) · [`pubspec.yaml`](pubspec.yaml) | Flutter OpenHarmony 移植版源码与资源（参见 [README_ZH_CN.md](README_ZH_CN.md)） |

---

## 开源协议与致谢

- 本项目遵循 **[GNU Affero General Public License v3.0 (AGPL-3.0)](LICENSE)** 协议开源。
- 上游项目：[Chevey339/kelivo](https://github.com/Chevey339/kelivo) — 感谢上游社区奠定的协议体系、交互范式与生态格式。
