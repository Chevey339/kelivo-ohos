<p align="center">
  <img src="./kelivo-ArkTS/docs/banner.png" alt="Kelivo-ArkTS" width="100%" />
</p>

<h1 align="center">Kelivo-ArkTS</h1>

<p align="center">
  <strong>Native ArkTS Multi-Model AI Chat, MCP &amp; Agent Automation Workbench for HarmonyOS NEXT (API 26.0.1) — with Flutter OpenHarmony source at repository root</strong>
</p>

<p align="center">
  <a href="./README.md">简体中文</a> · <strong>English</strong> · <a href="./kelivo-ArkTS/README.en.md">ArkTS Subdirectory README</a>
</p>

<p align="center">
  <a href="https://github.com/peryixing-lab/Kelivo-ArkTS/tree/kelivo-ArkTS"><img src="https://img.shields.io/badge/Branch-kelivo--ArkTS-7C3AED?style=flat-square" alt="kelivo-ArkTS Branch" /></a>
  <img src="https://img.shields.io/badge/HarmonyOS-NEXT%20API%2026.0.1%20%C2%B7%20ArkTS-111111?style=flat-square" alt="HarmonyOS NEXT API 26.0.1 ArkTS" />
  <img src="https://img.shields.io/badge/Features-MCP%20%C2%B7%20Sandbox%20%C2%B7%2026%20Search-9333EA?style=flat-square" alt="MCP Sandbox 26 Search" />
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-AGPL--3.0-blue.svg?style=flat-square" alt="AGPL-3.0 License" /></a>
</p>

<p align="center">
  <a href="#building-from-source--unit-tests"><strong>Build from Source</strong></a> ·
  <a href="#what-this-app-can-do">Core Features</a> ·
  <a href="#harmonyos-sandbox-security--permissions">Security &amp; Permissions</a> ·
  <a href="#project-structure">Project Structure</a> ·
  <a href="#license--acknowledgments">License</a>
</p>

---

> Want a desktop-grade multi-model AI workbench on a pure HarmonyOS phone, tablet, or 2in1 device — supporting OpenAI / Anthropic / Gemini / ChatGPT subscriptions and multi-key rotation, bundled with an MCP toolchain, local sandbox file access, a multi-tab built-in browser, and a 960vp three-column tablet layout, all without any cross-platform wrapper?

When looking for a full-featured AI client on HarmonyOS NEXT, users typically run into several real-world roadblocks:

- Cross-platform ports or WebView wrappers fail to deliver native integration with HarmonyOS tablet widescreen split views, immersive light materials, the system security sandbox, and Asset Store key vaulting;
- Most mobile chat apps stop at basic messaging, lacking approvable multi-turn MCP tool loops, isolated file workspaces, 26 web search adapters, and interactive GenUI rendering;
- Migrating chat history, assistant configs, and encrypted cloud backups from other ecosystems (Flutter Kelivo / Cherry Studio / Chatbox) often suffers from incomplete format alignment and lossy imports.

This repository contains two editions:
- **[`kelivo-ArkTS/`](kelivo-ArkTS/) (Primary)**: Rebuilt natively from the ground up on **HarmonyOS NEXT (API 26.0.1 · compatible with 26.0.0 · Stage Model · Pure ArkTS / ArkUI)**, fully aligning interaction flows, protocol capabilities, and data formats with upstream [Chevey339/kelivo](https://github.com/Chevey339/kelivo), while deeply integrating the system security sandbox, Asset Store, RelationalStore SQLite, an 8-tab ArkWeb browser, and HarmonyOS immersive light window adaptation.
- **Repository Root (`lib/`, `ohos/`, `assets/`, `pubspec.yaml`)**: Flutter OpenHarmony port source code kept alongside for reference (see [README_ZH_CN.md](README_ZH_CN.md)).

---

## What This App Can Do

### 1. Multi-Protocol Model Providers & Configuration
- **Full Protocol Family**: Supports OpenAI Chat Completions, OpenAI Responses API (`/responses`), Anthropic Messages (including Prompt Caching), Google Gemini, and Vertex AI (including `generateImages` image generation mode).
- **Multi-Model & Multi-Key Pools**: Per-provider multi-model management (with Vision / Tool / Reasoning / Image Gen capability tagging and auto-detection), local Ollama capability probing, and multi-API-key rotation pools (Round-Robin / Priority / Least-Used / Random + automatic 429 cooldown backoff).
- **Enterprise Networking & Customization**: HTTP Proxy configuration, custom request headers / Body JSON, automatic exponential backoff retries, API balance queries, and `ai-provider:v1:` provider QR code scanning/generation.
- **ChatGPT Subscription Sign-In**: Located under **Providers → OpenAI → Configure**, or accessible from the **Configure** page when adding a new provider. Choose **Sign in with ChatGPT**, authorize plan usage in the system browser, and return to the app. Kelivo fetches the model list for your account and sends requests via the official Responses API. Connected providers can be re-authorized or opened to **Manage Usage**. [OpenAI Integration Guide](https://developers.openai.com/siwc/token-sharing-open-source)
- **OpenCode Go Subscription Quota**: Viewable on the provider's **Configure** page. Once a primary API key is bound, the page displays remaining percentages and reset times for 5-hour, weekly, and monthly quotas. The **Models** page is used to fetch and edit models.

### 2. Chat Workbench & Rich Interactive Rendering
- **SQLite Persistence Architecture**: Uses `@kit.ArkData` `relationalStore` to persist conversations, messages, HTTP request logs, outgoing context snapshots, and daily token statistics, automatically migrating legacy JSON data on first launch; sensitive keys are vaulted exclusively in `@kit.AssetStoreKit`.
- **Full Markdown + GenUI Engine**: Supports H1–H6, GFM tables, task lists, syntax-highlighted code blocks with one-tap copy, block/inline math equations, and upstream's signature **`kelivo-ui` native interactive component rendering (cards, metrics, progress bars, bar charts, status buttons)**.
- **Artifacts & Web Preview**: Built-in ArkWeb Rich Preview supports HTML, SVG, Mermaid, PlantUML, LaTeX, and persistent `*.app.html` app bridging (`kelivo.readJson` / `saveJson`).
- **Advanced Message Actions**: Multi-version regeneration with `< ›` switching, inline/full-text editing, quoted message replies, conversation branching (Fork), single/multi-select export (Markdown / plain text), Ephemeral chats, in-conversation search, outline Mini-map, AI auto-naming and suggested follow-ups, multi-attachment support (PDF / DOCX / image / audio / code), and image OCR.
- **Context Engineering**: Circular context budget monitor, in-place summary compaction, undo compaction, compaction into a forked conversation, and role-specific default models (Chat / Naming / Translation / OCR / Memory).

### 3. Web Search, MCP & Device Ecosystem Tools
- **26 Search Engine Adapters**: Keyless engines (DuckDuckGo, Bing HTML, etc.) and commercial/self-hosted engines (Tavily, SearXNG, Exa, Brave, Perplexity, etc.), supporting multi-key rotation, switching between `pre_search` and autonomous `agent_tool` modes, plus `web_fetch` for full-page content extraction.
- **Multi-MCP Server Hub**: Concurrently hosts multiple Streamable HTTP and Legacy SSE servers, supports `mcpServers` JSON import, includes built-in `kelivo_fetch_url`, and provides per-tool enable/disable toggles, auto-approve switches, and multi-turn Agent tool-calling loops (with Unified Diff previews, inline approval cards, and full-access mode).
- **Local Sandbox Workspaces**: Creates isolated workspaces under the app sandbox `filesDir/workspaces/`, supporting local file import and browsing/editing, and exposes `read_file`, `write_file`, `edit_file` (returning Unified Diffs), `list_dir`, `glob`, `grep`, and `view_image` to models while automatically redacting environment secrets (`***`) in outputs.
- **Agent Skills**: Built-in `visualize` (`kelivo-ui`) and `skill-creator`, supporting skill imports from GitHub repos/URLs, `SKILL.md`, and ZIP archives, loaded on demand via progressive disclosure using `read_skill`.
- **Multi-Tab Built-In Browser + 3-Column Tablet Layout**: Keeps up to 8 live `Web` tabs open concurrently with bookmark management, supporting `kelivo://workspace/...` local previews and **19 browser control actions** (`open` / `render` / `extract` / `snapshot` / `click` / `type` / `select_option` / `press` / `scroll` / `wait` / `evaluate`, etc.); tablets 960vp and wider support a three-column (History + Chat + Browser/Workspace) workbench.
- **Device & Interactive Tools**: `get_time_info`, `calculate` (a safe recursive-descent math evaluator with no `eval()`), `clipboard_tool`, `text_to_speech`, `read_chat_context`, interactive card prompt suspension via `ask_user_input`, and permission-gated access to system calendar (`calendar_query` / `calendar_create`) and location (`get_current_location`).

### 4. Memory, Prompt Engineering, Voice, Sync & Personalization
- **Long-Term Memory Hub**: Post-chat gated extraction of identity/workflow/tone/instruction memories and user profiles, similarity-based deduplication and merging, cache-friendly system block injection, and `memory_search` / `memory_save` / `memory_delete` tools exposed to models.
- **Advanced Assistant & Persona Engineering**: 4-tab assistant editor (avatar, tags, dedicated model, background tint, template variables like `{{date}}` / `{{user_name}}`, Few-shot preset messages, dedicated MCP/Skill/Worldbook/Workspace bindings, regex `input/output/display` rules, quick phrases), plus SillyTavern/Kelivo Worldbook JSON import/export and prompt injection cards (including Socratic learning mode).
- **Voice TTS / ASR**: System offline speech synthesis + 11 cloud TTS players (floating control bar) + native real-time microphone dictation and cloud speech-to-text.
- **Full Sync, Backup & Third-Party Migration**: WebDAV and S3 (AWS SigV4) cloud backup, AES-256-GCM + PBKDF2-SHA256 encryption, selective backup scopes, local snapshots (automatic safety snapshot before restore), and importers for all Flutter Kelivo versions, Cherry Studio, and Chatbox.
- **Analytics, Diagnostics, Scheduled Tasks & System Integration**: 91-day token heatmap, 14-day distribution bar chart, model/assistant leaderboards; HTTP and context capture logs, sandbox storage analyzer and cleanup, tool schema description overrides; automated scheduled tasks with missed-run catch-up on launch; bilingual translation panel; 6 dual-mode color palettes, bubble styles, wallpapers, font scaling, and **6 languages (简体中文 / 繁體中文 / English / 한국어 / Русский / Türkçe)**; haptic feedback, keep-screen-awake, completion notifications, and system share-text intake.

### 5. HarmonyOS Immersive Light, Full-Screen Window & API 26.0.1 Adaptation
- **Global Material Architecture (`ohos.arkui.UIMaterial.state = "enable"`)**: The main chat page uses `WithTheme` + `Navigation` (`BarStyle.STACK` + `ScrollEffectType.GRADUAL_BLUR`) for seamless vertical gradual blur between the title bar and message list; circular header buttons use `ButtonType.Circle` + `ButtonStyleMode.TEXTUAL` + `ImmersiveMaterial` (`ULTRA_THIN` / `colorInvert`), attached strictly within officially supported scopes such as the `Navigation` title bar, popup menus (`bindMenu`), `promptAction.showToast`, `bindSheet` (switching between system materials and fallback blur based on device capability), and `Toggle`/`Slider` controls to prevent out-of-scope deactivation.
- **Full-Screen Immersive Window & Multi-Form Avoidance (`WindowController`)**: Enables `setWindowLayoutFullScreen(true)` after window load in `EntryAbility`, uniformly calculates system bars, gesture navigation bar, display cutouts (portrait/landscape/dual cutouts), and top-right caption-button avoidance rects for floating/freeform windows (`getTitleButtonRect()`, `vp`), publishing `windowTopInsetVp`, `windowBottomInsetVp`, `windowTitleRightAvoidVp`, `windowFocused`, `windowFocusChangeReason`, and `reduceMotionEnabled` to `AppStorage`; responds dynamically to system light/dark mode, window focus changes (API 26.0.1+), and Reduce Motion accessibility settings, and restores system bar properties and unregisters named listeners on window destruction.
- **Capability Probing & Graceful Degradation**: `ImmersiveMaterialStyle` checks `typeof deviceInfo.apiAvailable === 'function' && deviceInfo.apiAvailable('26.0.0')` (as well as `deviceInfo.apiAvailable('26.0.1')` for API 26.0.1 features) and `uiMaterial.isImmersiveMaterialSupported()`, exposing live semantic API version via `runtimeApiVersionLabel()` and probing real-time device tier via `hdsMaterial.getSystemMaterialTypes()` (API 23+); when unsupported by the device or toggled off by the user under **Appearance -> Immersive Light & Spatial Visuals**, it automatically falls back to `BlurStyle.COMPONENT_THICK` / `COMPONENT_ULTRA_THICK` and standard translucent glass layers while preserving safe-area avoidance and system light/dark polarity switching.
- **API 26.0.1 Incremental Capabilities & Safe Restricted-Permission Probing**: While keeping 26.0.0 compatibility, incrementally integrates `BackgroundTasksKit` (`startContinuousTask` / `updateDataTransferProgress`), ArkWeb blank-screen monitoring (`enableBlankScreenMonitor` / `onMonitoredBlankScreen`), `Navigation.configuration({ recyclePagesOnLowMemory: true })` / `preloadPath`, incremental `LazyForEach` message syncing (`ChatMessageDataSource` + `onDataReloaded(true)`), TaskPool + `JSON.parseSendable` async backup parsing, `DialogPresenter`, `SheetTitleBarHoverMode`, `AudioSessionScene.AUDIO_SESSION_SCENE_VOICE_MESSAGE`, native `PDFKit` attachment preview (`PdfView` + `HighlightRect`), `HdsColorPicker`, `PickerColorMode`, `StartOptions.preferDefaultBrowser`, and `RuntimeDiagnostics` (`hidebug.getAppRunningUniqueId`, `deviceInfo.kernelVersion`, `hiAppEvent.registerExternalLogManager`). Restricted/ACL capabilities (`EXEC_CLI_TOOL` / `UPDATE_SCOPE_FONT` / `WINDOW_TOPMOST`) are probed read-only via `canIUse` and `checkAccessTokenSync` inside Diagnostics without over-requesting permissions in `module.json5`.

---

## HarmonyOS Sandbox Security & Permissions

Constrained by HarmonyOS NEXT security boundaries, the app never directly accesses arbitrary host terminal shells or the root filesystem:
1. Code and file workspaces are strictly confined to the app's internal sandbox directory (`filesDir/workspaces/<id>/`), with path normalization blocking traversal outside the sandbox.
2. Permissions involving sensitive hardware or privacy (microphone, calendar read/write, precise location, notifications) are requested only when the user explicitly enables the feature or a model invokes the corresponding tool triggering a runtime authorization dialog, and can be revoked anytime in System Settings.

---

## Building from Source & Unit Tests

The native ArkTS project resides in [`kelivo-ArkTS/`](kelivo-ArkTS/), with `targetSdkVersion` and `modelVersion` set to HarmonyOS `26.0.1` (`compatibleSdkVersion` stays at `26.0.0` for 26.0.0 compatibility), supporting `phone`, `tablet`, and `2in1`.

Run from the default macOS DevEco Studio installation path:

```sh
cd kelivo-ArkTS
studio=/Applications/DevEco-Studio.app/Contents
export JAVA_HOME="$studio/jbr/Contents/Home"
export DEVECO_SDK_HOME="$studio/sdk"
export PATH="$JAVA_HOME/bin:$studio/tools/node/bin:$PATH"

# Build debug HAP package
"$studio/tools/hvigor/bin/hvigorw" --mode module -p product=default -p module=entry@default assembleHap --no-daemon

# Build release HAP package (output under entry/build/default/outputs/default/)
"$studio/tools/hvigor/bin/hvigorw" --mode module -p product=default -p module=entry@default -p buildMode=release assembleHap --no-daemon

# Run local ArkTS unit tests (entry/src/test/LocalUnit.test.ets)
"$studio/tools/hvigor/bin/hvigorw" --mode module -p product=default -p module=entry@default test --no-daemon
```

> **Signing note**: The tracked `build-profile.json5` intentionally contains no machine-local signing inputs, so the `assembleHap` commands above build an unsigned HAP (`entry-default-unsigned.hap`) on clean checkouts and CI runners. To build a signed HAP for device installation, either configure signing in DevEco Studio (**File → Project Structure → Signing Configs**) or place your local `signingConfigs` in the gitignored `kelivo-ArkTS/build-profile.local.json5` (automatically merged by `hvigorfile.ts`, e.g. `{ "signingConfig": "default", "signingConfigs": [...] }`).

---

## Project Structure

| Path | Description |
| :--- | :--- |
| [`kelivo-ArkTS/`](kelivo-ArkTS/) | **Native HarmonyOS NEXT ArkTS project (Primary edition)** |
| [`kelivo-ArkTS/AppScope/`](kelivo-ArkTS/AppScope/) | App-level configuration, bundle identifier, and global static resources |
| [`kelivo-ArkTS/entry/src/main/ets/entryability/`](kelivo-ArkTS/entry/src/main/ets/entryability/) | Stage model entry `EntryAbility` and full-screen immersive window lifecycle management |
| [`kelivo-ArkTS/entry/src/main/ets/pages/Index.ets`](kelivo-ArkTS/entry/src/main/ets/pages/Index.ets) | Main chat workbench, three-column tablet split view, and navigation entry |
| [`kelivo-ArkTS/entry/src/main/ets/components/`](kelivo-ArkTS/entry/src/main/ets/components/) | Rich-text ArkUI Markdown, `kelivo-ui` GenUI components, approval cards, PDF preview, and multi-tab browser view |
| [`kelivo-ArkTS/entry/src/main/ets/core/`](kelivo-ArkTS/entry/src/main/ets/core/) | Multi-protocol model clients, MCP/sandbox/browser tool loops, SQLite database, long-term memory, WebDAV/S3 encrypted backup, API 26.0.1 capability probing, and immersive light window controller |
| [`kelivo-ArkTS/entry/src/test/`](kelivo-ArkTS/entry/src/test/) | Local ArkTS unit tests (`LocalUnit.test.ets`) |
| [`lib/`](lib/) · [`ohos/`](ohos/) · [`assets/`](assets/) · [`pubspec.yaml`](pubspec.yaml) | Flutter OpenHarmony port source code & assets (see [README_ZH_CN.md](README_ZH_CN.md)) |

---

## License & Acknowledgments

- Licensed under the **[GNU Affero General Public License v3.0 (AGPL-3.0)](LICENSE)**.
- Upstream project: [Chevey339/kelivo](https://github.com/Chevey339/kelivo) — thanks to the upstream community for establishing the protocol architecture, interaction patterns, and ecosystem formats.
