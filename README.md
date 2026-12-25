# Buckshot Roulette AI Edition（原版 3D 角色驱动）

> [!IMPORTANT]
> 🤖 **本项目由 DeepSeek-V4.1-Flash-1214 全程自主完成！**
>
> 从原版 `Buckshot Roulette.exe` 的 PCK / PE 逆向解包、GDScript 源码分析与多人状态机梳理，到让 AI 真正接管原版 3D 角色的 `mp_bot_manager`、OpenAI / Anthropic Messages 双协议 LLM 接入、输入与鼠标/动画/点击修复、单文件内嵌打包、实机测试验收，再到 GitHub 仓库创建与 Release 发布，**全部由 AI 自己破解、自己修改、自己测试、自己部署**。人类只负责提出需求和点击运行。

把《Buckshot Roulette（恶魔轮盘）》原版多人 3D 场景改造成可离线游玩的 AI 对战版：**保留原版角色模型、道具、霰弹枪、动画、镜头、粒子和界面**，由内置策略或 OpenAI / Anthropic Messages 兼容大语言模型控制原版 3D 角色行动。

## 一键下载

### [⬇️ 下载 Windows 完整版 ZIP（约 943 MB）](https://github.com/wssm401087/buckshot-roulette-ai/releases/download/v1.3.0/Buckshot-Roulette-AI-Edition-v1.3.0-win64.zip)

SHA-256：

```text
9d28df3a7195c8d0edcfc4b5c765d2734988eed20cebac3ca63ba05cfbeddb7f
```

也可以直接到 [Releases 页面](https://github.com/wssm401087/buckshot-roulette-ai/releases/tag/v1.3.0) 下载。

### 解压后怎么用

1. 下载 ZIP，**解压到纯英文路径**（例如 `D:\Buckshot Roulette AI Edition\`，不要放在中文目录）。
2. 打开 `Buckshot Roulette AI Edition` 文件夹，双击 **`Buckshot Roulette AI.exe`**。
3. 选择模式、修改玩家名字、为每个 AI 席位选择「内置机制」或「大语言模型 API」。
4. 点击「开始对局」，进入原版 3D 场景；默认先播放原版开场动画。

> 解压后必须保留同目录的 `steam_api64.dll`、`steam_api64.rne`、`steam_emu.ini`。不要只移动 exe。
> 不需要安装 Steam、Godot、Python 或 Node.js。配置页按 F11 可切换全屏。

## 功能

- **单人模式**：人机对战（你 vs 1 个 AI）、AI 对抗观战（2 个 AI）。
- **多人 AI 房**：2–4 个原版 3D 角色；房主可亲自操作、其余为 AI；也可以全部由 AI 自动对战。
- **AI 来源按席位独立选择**：
  - 内置机制（本地概率/道具策略，无需网络）；
  - OpenAI 兼容 `/chat/completions`；
  - Anthropic Messages `/v1/messages`（支持 Claude 官方或中转站）。
- **模型列表拉取**：设置弹窗里点击「拉取模型」可从接口拉取模型并下拉选择，也支持手动填写模型名。
- **可滚动 AI 设置弹窗**：小窗口下字段区可用滚轮/滚动条上下滚动，底部测试/保存按钮固定可见。
- **Effort 思考强度滑块**：`Off < Minimal < Low < Medium < High < XHigh < Max < Ultra` 八档，实际显示英文；OpenAI 发送 `reasoning_effort`，Anthropic 映射为扩展思考预算。
- **⚡ 1.5x 加速开关**：开启后请求附加 `speed: 1.5`（需接口支持），默认关闭。
- **对局日志查看窗口**：顶栏「日志」按钮；按回合展示真人 / AI / 系统 AI 的行动、道具、目标与开枪结果；显示模型名、HTTP 状态码、输入正文、输出正文、思考内容（可展开）以及是否成功、是否回退系统逻辑。日志只保存在当前进程内存，不写本地文件，退出自动清空。
- **手持物与动画修复**：修复第三人称拿枪动画 `Animation not found` 导致手在动但枪没举起；按原版真实动画时长等待，避免节奏调快时提前开枪/用道具；干扰器、肾上腺素和抓取道具改为状态驱动并带防重复锁，残留状态会强制复位手部动画，避免道具粘手影响被射击。
- **任意名字**：人类与 AI 名字无长度和中英文限制，支持符号/Emoji，并显示在原版角色头顶。
- **完整规则与信息隔离**：每个 LLM 会收到完整中文规则书、自己可见的战局 JSON、私有弹膛知识与 `legal_actions`；看不到画面、隐藏弹膛顺序或他人私有知识。
- **非法输出处理**：JSON/动作不合法时自动修正重试一次，仍失败回退内置策略。
- **慢模型保护**：DeepSeek 官方、GPT 中转站等响应较慢的模型不会重复并发请求导致 Token 空烧；等待期间锁定当前席位，收到返回后才执行动作。

## 电脑要求

| 项目 | 说明 |
|---|---|
| 系统 | Windows 10 / 11 64 位 |
| 显卡 | 支持 Vulkan 的独立显卡（原版 Forward+ 渲染器必需） |
| 处理器 / 内存 | 官方最低 i3 + 2GB；四 AI 满场景建议四核 CPU + 8GB 内存 |
| 磁盘 | 完整版程序约 1.53 GB，建议预留 2 GB 以上 |
| 网络 | 仅使用在线 LLM 时需要；内置策略可完全离线 |
| 目录 | 必须使用英文/ASCII 路径（Steam 模拟 DLL 对中文路径敏感） |

## 文档

- [AI 对战使用说明](AI对战使用说明.md)：模式、配置、LLM 接口、中转站、常见问题。
- [AI 回合与请求响应说明](AI回合与请求响应说明.md)：AI 如何判断回合、发给模型的完整请求示例、OpenAI/Anthropic 原始返回示例、如何翻译成原版请求。
- [完整中文规则书](完整中文规则书.txt)：每次调用 LLM 时随 `system` 一起发送的完整规则原文。

## 已实现的关键修复

- 恢复原版多人场景完整开场动画（仅自动测试模式跳过）。
- 修复道具分配阶段 3D 碰撞体偶尔没点中道具盒/托盘：状态未变化时自动补发原版抓取/放置请求。
- 修复配置页鼠标偶尔不显示：返回配置页强制恢复可见鼠标与系统箭头。
- 修复配置页退格/Delete/方向键/全选失效：补回 `ui_text_*` 的默认按键事件。
- 修复慢 LLM 响应导致重复请求、Token 持续消耗但 AI 不行动：增加 `llm_pending` 在途锁。
- 新增 Anthropic `/v1/messages` 协议与 `/v1/models` 模型拉取。

## 仓库内容与源码

本仓库跟踪文档、修改后的源码、测试脚本和构建说明；**完整可执行文件与原版资源不提交进 Git**，放在 [Releases](https://github.com/wssm401087/buckshot-roulette-ai/releases) 的 ZIP 附件中。

- `source/ai/`：配置页、内置策略、规则书、双协议 LLM 客户端、原版 3D AI 管理器 `mp_bot_manager.gd`。
- `source/multiplayer_scripts/`：为本地 AI 房修补的原版多人脚本。
- `source/scripts/GlobalVariables.gd`：原版自动加载脚本（默认中文与本地房配置字段）。
- `source/tests/`：AI 核心、模型拉取等离线测试与模拟接口。
- [source/构建与源码说明.md](source/构建与源码说明.md)：打包/嵌入方式。

## 说明

本仓库只包含修改脚本、文档与测试；可运行完整包使用原版游戏引擎与资源，原版游戏及其素材版权归原作者与发行方所有。
