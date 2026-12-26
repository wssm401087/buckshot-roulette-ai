# Buckshot Roulette AI 对战版（原版 3D 角色驱动）

> 想了解「AI 如何判断回合、每一步发给模型什么 system/user 消息、OpenAI / Anthropic 原始请求与返回是什么」，请看独立文档：**[AI回合与请求响应说明.md](AI回合与请求响应说明.md)**。

这是一个单文件整合的原版引擎修改版。**对局阶段不再是自写文字游戏**：点击开始后进入原版 `mp_main` 多人 3D 场景，继续使用原版角色模型、面具、手部、霰弹枪、道具与台面模型、第一/第三人称动作、镜头、粒子、音效、血量显示器与交互界面。AI 通过调用原版交互请求和同步管线来操控属于它的原版 3D 角色。

## 启动

双击 **`Buckshot Roulette AI.exe`** 即可。

- 修改后的数据包已嵌入该 exe，不需要额外 PCK 或启动脚本。
- 请让同目录的 `steam_api64.dll`、`steam_api64.rne`、`steam_emu.ini` 与 exe 保持在一起（它们是原版引擎的 Steam 运行组件）。
- 默认窗口 1280×720；在配置页按 **F11** 切换全屏 / 窗口。
- 进入 3D 对局后按原版按键操作：人类房主使用原版鼠标 / 键盘 / 视角 / 道具交互。
- 请保持所在目录路径为英文/ASCII（例如本目录 Buckshot Roulette AI Edition）；原版 Steam 模拟 DLL 对中文目录路径敏感。

## 启动后的配置页（仅用于建房与 AI 配置）

配置页仍由原来的 `ai_arena.gd` 提供：它只负责选择模式、修改玩家名字、选择每个 AI 来源、填写 LLM 接口和点击开始；**点击开始后立即切换到原版 3D 场景，不再出现自写牌桌对局界面**。

### 三种模式

| 模式 | 席位 | 说明 |
|---|---|---|
| 单人 · 人机对战 | 2 人 | 你是 1 号位（原版第一人称操作），1 名 AI 在原版 3D 桌上操控对手角色 |
| 单人 · AI 对抗 | 2 人 | 两个原版 3D 角色都由 AI 操控，你观看原版动作与镜头 |
| 多人 · AI 房 | 2–4 人 | 房主可亲自操作、其余为 AI；也可全 AI 自动对局 |

- 单人模式复用原版多人 3D 场景的双人桌（两张原版角色模型，使用原版 3D 界面与动作），以便支持完整自定义名字与 LLM 控制。
- 多人房 2 人时角色坐在原版双人相对的两个座位（socket 1 与 3），3/4 人按原版座位排列。
- 每个席位（人类与 AI）的名字在配置页直接编辑，输入框无最大长度、无字符集限制，支持中英文、符号、空格、Emoji、空名字。名字会传给原版角色 `user_name`、3D 头顶名牌（完整显示，不截断 19 字）、AI 状态视图与 LLM 提示词；过长名字只在按钮等小控件上视觉省略。
- 默认界面中文（`TranslationServer` 强制 ZHS；原版界面本身由游戏语言资源显示）。

### AI 来源：内置机制 / 大语言模型 API

每个 AI 席位独立选择：

1. **内置机制（本地策略）**：沿用并扩展原版 `DealerIntelligence` 思路的本地概率/道具策略。它只读取与 LLM 相同的、按权限裁剪的战局 JSON 视图，不需要网络。
2. **大语言模型 API（OpenAI / Anthropic 双协议）**：每个席位可单独配置「接口协议」、接口预设、地址、模型、Key、温度、超时、最大输出 tokens、追加系统提示，并可「测试连接」。

- **OpenAI 兼容协议**：Ollama（`http://127.0.0.1:11434/v1`）、LM Studio（`http://127.0.0.1:1234/v1`）、OpenAI、DeepSeek、任意 `/chat/completions` 中转站；地址可填 `/v1`、完整 `/chat/completions` 或仅主机名。
- **Anthropic Messages 协议（新增）**：调用 `POST /v1/messages`，适合 Claude 官方或提供 Anthropic Messages 接口的中转站。

### 中转站 / Anthropic `v1/messages` 配置

在 AI 设置弹窗的「接口协议」选择 **`Anthropic Messages · /v1/messages（中转站/Claude）`**：

- API 地址填中转站根地址：`https://relay.example.com` → 自动请求 `https://relay.example.com/v1/messages`；
- 带路径前缀：`https://relay.example.com/api/anthropic` → `https://relay.example.com/api/anthropic/v1/messages`；
- 已经填到 `/v1`：自动补 `/messages`；填完整 `.../v1/messages` 则原样使用；
- 模型名称填中转站支持的模型，例如 `claude-sonnet-4-5` 或中转站自定义模型名；
- 请求头：`anthropic-version: 2023-06-01`、`x-api-key: <Key>`，并**同时附带** `Authorization: Bearer <Key>` 以兼容多数中转站；
- 请求体：`model`、`max_tokens`（界面「输出」字段，默认 1024）、`temperature`、`stream:false`、顶层 `system`（完整规则书+追加提示），以及只含 `user` / `assistant` 的 `messages`；
- 响应解析：读取 `content[].type=="text"` 的文本块（自动忽略 `thinking` 块），同时兼容少数中转站返回 OpenAI `choices` 的情况；
- 输出 JSON 提取、合法动作校验、一次修正重试、内置策略回退对两种协议完全一致。
- 无论 OpenAI 还是 Anthropic，均由 Godot 原生 `HTTPRequest` 发出，不经浏览器，无 CORS。

**本地请求无 CORS**：调用由 Godot 原生 `HTTPRequest` 直接发出，不经过浏览器，无预检请求。API Key 只保存在本机：

```text
%APPDATA%\Godot\app_userdata\Buckshot Roulette\ai_arena_settings.json
```


### 自定义道具与子弹（新增，按原版规则）

- 主配置页左下「开始对局」上方新增 **自定义道具 / 子弹** 按钮，弹窗可滚动，支持：
  - 总开关：关闭时完全使用原版随机规则；开启后以下设置应用到所有轮次与 4 次循环装填。
  - 起始生命：`-1` 使用原版随机范围；也可填 1–10 固定值。
  - 9 种原版多人道具（手锯、放大镜、干扰器、香烟、啤酒、燃烧手机、肾上腺素、逆变器、指示器遥控器）：可逐项启用/禁用，并设置「每人上限」「场上上限」。
  - 4 个弹匣：分别设置实弹、空包弹、道具数；`-1` 表示随机（与原版相同：任一数量为 -1 时该匣实弹/空包随机）；实弹与空包弹不能同时为 0。
- 配置会写入本机设置文件，仅影响 AI 竞技场，不改变经典原版游戏菜单；界面会显示「已开启」。

### 对局日志查看窗口（新增，仅内存）

- 主配置页顶栏新增 **日志** 按钮。每轮/整场结束返回配置页后点击即可弹出「对局日志」面板；面板可滚动，并支持在下拉框切换本次运行期间的多局记录。
- **只保存在当前进程内存中**：不写文件、不上传网络、不占用磁盘；程序退出后自动释放清空。为避免长时间挂机占用内存，只保留本次运行最近 6 局；点击「退出」或关闭窗口会立即清空。
- 面板内容（全部为可视化文字，不是代码）：
  - 对局概览：开始/结束时间、模式、设置轮数、参战阵容；每位玩家标明真人玩家 / AI 模型（含模型名与协议）/ 系统 AI（内置策略）。
  - 每轮标题与本轮胜者。
  - 每次行动卡片：行动者名字、座位号、身份、模型；本回合使用/夺取道具次数与开枪次数；按先后列出使用过的道具、目标（如干扰器指定谁）、每次开枪打的是谁、实弹/空包弹、伤害与是否锯短枪管。真人、AI、系统 AI 的行动都会记录。
  - 该回合的模型调用：模型名、协议、Effort、⚡ 1.5x、温度、max_tokens、请求地址、是否成功、动作是否执行，以及是否回退到系统内置逻辑和原因。
  - 每次请求的 HTTP 状态码（如 HTTP 200、HTTP 401 或无响应）和校验结果（是否合法动作 / 非法重试原因）。
  - 可展开查看 **模型输入内容**（实际发送的 system/user/修正重试消息）、**模型输出正文**、**原始响应 JSON**；若模型或中转站返回了 OpenAI `reasoning_content` / `thinking` 块或 Anthropic `thinking` 块，会额外出现「查看模型思考内容」下拉按钮。未返回思考内容时会提示未透传。
- 日志不记录 API Key、Authorization 请求头等密钥信息。

### 可滚动 AI 设置弹窗、思考强度滑块与 ⚡ 1.5x 开关（新增）

- **弹窗可滚动**：AI 设置弹窗改为固定高度，字段区放进 `ScrollContainer`（右侧滚动条，支持鼠标滚轮/拖动）；底部的同步选项、「测试连接」「取消」「保存」始终固定可见，小窗口下不再被截断。
- **Effort 思考强度滑块**：8 个离散等级，实际显示英文：`Off < Minimal < Low < Medium < High < XHigh < Max < Ultra`，每个 AI 席位独立保存。
  - OpenAI 兼容协议：非 Off 时在请求体发送 `"reasoning_effort": "minimal" | "low" | "medium" | "high" | "xhigh" | "max" | "ultra"`；`Off` 完全不发送该字段（保持旧行为，兼容 DeepSeek 官方等不支持此字段的接口）。
  - Anthropic Messages 协议：非 Off 时发送扩展思考 `"thinking": {"type":"enabled","budget_tokens": N}`，并将 `temperature` 设为 1.0；若当前 `max_tokens` 不大于思考预算，程序会自动提高 `max_tokens = budget + 1024`（上限 32768）。预算映射：Minimal 1024、Low 2048、Medium 4096、High 8192、XHigh 12288、Max 16384、Ultra 24576。
  - 不同模型/中转站支持的等级不同；若官方接口只接受 low/medium/high，请选择对应档位，收到 400 时换档或调回 Off。
- **⚡ 1.5x 加速开关**：位于 Effort 行右侧，关闭显示 `⚡ 1.5x OFF`，开启显示 `⚡ 1.5x ON` 并高亮。开启后在请求体附加 `"speed": 1.5`（OpenAI 与 Anthropic 均只在开启时发送；作为加速扩展字段，需中转站/模型接口实际支持；不支持时关闭即可恢复原请求）。默认关闭，不影响旧配置。
- 已用模拟接口核对请求体：OpenAI `high + 1.5x` 发送 `reasoning_effort=high, speed=1.5`；Anthropic `XHigh + 1.5x` 发送 `thinking.budget_tokens=12288, max_tokens=13312, temperature=1, speed=1.5`；`Off` 且未开启加速时以上字段均不发送。

### 从接口拉取模型列表（新增）

- AI 设置弹窗「模型名称」右侧新增 **拉取模型** 按钮：点击后按当前协议请求模型列表接口，并在下方显示「选择模型」下拉框。
  - OpenAI 兼容协议：`GET /v1/models`（从 `/chat/completions` 或 `/v1` 地址自动推导）；
  - Anthropic Messages 协议：`GET /v1/models`，携带 `anthropic-version`、`x-api-key`（及 Bearer）。
- 拉取成功后自动选中当前模型（若存在），否则默认选中列表第一项并填入；可随时在下拉框切换，也可继续直接在「模型名称」输入框手动输入/修改（不会被锁定）。
- 支持 OpenAI `data[].id`、Anthropic `data[].id + display_name`、以及 `models[]` 等常见返回格式；401/404/空列表/网络错误都会在状态栏用中文提示，提示可手动填写模型名称。
- 修改 API 地址、接口协议或接口预设时，旧模型列表会自动隐藏/清空，避免选到错误中转站的模型。

### 慢速模型 / DeepSeek / 中转站 Token 空烧、不行动修复

- 原因：旧版 LLM 请求等待期间没有锁住该席位，管理器仍在每约 1.5 秒检查并再次发起请求。Agnes 等响应快的模型能在 1.5 秒内返回所以正常；DeepSeek 官方和部分中转站 GPT 响应超过 1.5 秒，于是每个旧请求都被更新的一次请求作废，结果表现为 Token 一直烧、AI 永远不行动。
- 修复：每个席位增加 `llm_pending` 在途锁。从发出请求开始到 HTTP 返回并处理完之前，绝不重复请求；只有当前请求返回、校验、启动原版动画后，才允许下一动作或下一次请求。若动作合法但原版交互未能启动，则记录原因并回退内置策略，不会继续空转。
- 已用 3.5 秒延迟的本地模拟接口实测：请求按顺序到达（约 4.2 秒一笔），拿到返回后正常抓起霰弹枪并进入 `shotgun_pickup` / 原版 3D 动作，不再出现并发请求风暴。
- DeepSeek 官方思考型模型（如 `deepseek-reasoner`）建议把界面「超时」调到 120–300 秒，再点「测试连接」确认模型名和 Key；普通 `deepseek-chat` 一般默认 45–90 秒即可。中转站 GPT 如较慢也可按需增大超时。

### 配置页鼠标光标修复

- 原版多人 3D 场景会通过 `Input.set_mouse_mode(Input.MOUSE_MODE_HIDDEN)` 隐藏系统鼠标并设置全局自定义准星，这些是进程级全局状态。返回配置页时如果未重置，就会出现「有时鼠标没显示」。
- 现在配置页启动、每次重建/返回时都会 `Input.set_mouse_mode(VISIBLE)` 并 `Input.set_custom_mouse_cursor(null)` 恢复系统箭头；配置页 `_process` 每帧兜底确保鼠标模式为可见。3D 对局内仍由原版逻辑控制鼠标显示。

### 开场动画与道具盒点击修复

- **开场动画已恢复**：正常点击「开始对局」后，会播放原版多人模式的完整开场镜头与动画（约 19 秒，`MP_IntroManager.MainIntroSetup()`），不再跳过；只有命令行自动化测试参数 `--ai-test=...` 才为提速跳过，手动加 `--ai-play-intro` 可让测试也播放。
- **道具盒 / 托盘点击兜底**：普通房主道具分配阶段，如果 3D 碰撞体或鼠标射线偶尔没命中，原版 `MainInteractionEvent()` 这次点击会没有状态变化；现在 `MP_InteractionManager._input` 只在「点击前后拿取/放置状态都没变化」时补发等价的 `GrabItemRequest()`（空手）或放置到第一个空槽的 `PlaceItemRequest(slot)`（手持道具）。原版正常命中时不重复触发。已实机验证：点击道具盒能抓出物品（进入手持状态），再点托盘可成功放置并恢复可抓取状态，全程为原版第一人称动画。
- 只有自动测试（`--ai-test=...`）仍跳过开场；正常玩家启动不会跳过。

### 文本输入修复（退格 / Delete / 方向键 / 全选）

原版 `project.godot` 将 `ui_text_backspace`、`ui_text_delete`、`ui_text_select_all` 等文本编辑动作保存成了空事件列表，导致输入框只能打入字符，退格、Delete、方向键和 Ctrl+A 都没反应。现已在配置页启动时通过 `InputMap` 按 Godot 默认键位补齐这些文本动作：退格、Delete、左右上下、Home/End、Ctrl+左右按词移动、Ctrl+Backspace/Delete 按词删除、Ctrl+A 全选、Ctrl+Home/End、回车提交。已在真实程序中验证退格删除与 Ctrl+A 替换 URL。

## AI 如何控制原版角色

新增的 `res://ai/mp_bot_manager.gd` 挂在原版 `MP_UserInstanceHandler` 下，仅对 `cpu_enabled=true` 的席位生效：

1. **读取原版状态**：从原版 `MP_GameStateManager` 读取血量、存活、座位、回合方向、公开道具、当前弹匣真实状态（只用于发给裁判逻辑按权限裁剪，不把顺序发给 AI）、干扰器状态、枪管是否锯短等。
2. **信息裁剪**：为每个 AI 生成与自写内核相同格式的 JSON，只包含公开信息、它自己的私有弹膛知识（放大镜 / 燃烧手机 / 逆变器 / 啤酒 / 公数量推断）和 `legal_actions`。LLM 不能看到隐藏弹夹顺序或别人的私有知识。
3. **完整规则书**：每次 LLM 调用的 `system` 消息自动附带完整中文规则（回合、实弹空包、连动、伤害、跳过、方向、全部道具精确效果、合法动作与 JSON 输出格式），`user` 消息是权威状态 JSON。非法 JSON 或非法动作会自动修正重试一次；仍失败回退内置策略，不中断对局。
4. **调用原版请求包**：AI 的动作不是直接改数值，而是像本地玩家一样触发原版请求，再走原版 `PacketManager.PipeData` / `MP_PacketVerification` / `MP_UserInstanceHandler` 的完整链路：
   - 道具拾取阶段：`GrabItemRequest()` → `PlaceItemRequest(slot)`，原版双手从公文包取道具并放到桌面模型上；
   - 使用道具：`MP_ItemInteraction.InteractWithItemRequest()`，以及干扰器/肾上腺素的 `InteractWIthItemRequest_Secondary()`，触发原版角色第一/第三人称道具动画和状态变化；
   - 开枪：`MP_ShotgunInteraction.PickupShotgun()` → `Shoot(null, target_socket)`，播放原版拾枪、瞄准、后坐力、枪口火焰、烟雾、血迹、镜头切换、死亡/复活与残血动画；
   - 放大镜/燃烧手机/逆变器/啤酒/肾上腺素等揭示信息由管理器按真实使用者同步到其知识，便于下一次决策。
5. **原版 3D 舞台**：原版 `mp_main.tscn`、四套原版角色模型与座位、所有原版场景模型、材质、着色器、动画、粒子和声音原封不动保留；只是在原版调试本地房基础上，把原本未实现的 `cpu_enabled` 临时机器人接上了真正的 AI 控制器。
6. **房主人类**：`cpu_enabled=false` 的席位不经过 AI 管理器，保留原版第一人称输入、道具拾取界面与 shotgun 瞄准操作。

### 对原版多人脚本的必要修补

这些修补只解决在本地 AI 房/调试房暴露出的原版缺陷，不改变正常联机玩法：

- `MP_UserInstanceHandler.gd`：`SetupDictionary_test()` 改为从本地 AI 房配置生成 2–4 个座位、名字、cpu 标记；启动 `mp_bot_manager`。
- `MP_ShotgunInteraction.gd`：修正原版状态 bug——`ReceivePacket_Shoot` 会把非射手也永远标成 `is_shooting=true`；现在只给真正的射手置位，并在 `CheckIfEndingTurn` 复位。否则 AI 第一次行动后就无法再行动。
- `MP_PacketVerification.gd`：修正原版燃烧手机分别随机两次造成「报出的位置」与「报出的子弹」可能不一致的问题。
- `MP_RoundManager.gd`：CPU 席位发回合权限时关闭人类鼠标/键盘交互权限，防止观战时误点，但 `has_turn` 照常由原版流程设置。
- `MP_UserStateManager.gd`：本地房 3D 头顶名牌显示完整自定义名字并可见。
- `MP_OutroManager.gd` / `MP_InteractionIntermediary.gd`：本地 AI 房结算或退出后回到配置页，而不是进入联机大厅。

## 对局规则（原版多人规则）

- 2 人初始生命 3–4，3 人 4–5，4 人 3–5；每轮结束胜者继续，整场轮数可在配置页选 1–7。
- 每轮约 4 次装填循环（原版 `mp_main` 的多人预设分布与道具上限）；每人每次装填可抓 2–4 / 3–5 / 3–4 件不等，最多 8 格。
- 实弹 1 点伤害；手锯锯短后下一发实弹 2 点伤害；空包弹自射继续回合；本匣空后换弹匣并轮到下一位存活玩家。
- 多人道具池：手锯、放大镜、干扰器、香烟、啤酒、燃烧手机、肾上腺素、逆变器、指示器遥控器（2 人原版规则不生成遥控器）。
- 所有伤害、淘汰、回合跳过、道具模型手势、死亡与结算均为原版 3D 场景原生执行。

## 文件结构

```text
Buckshot Roulette AI Edition/
  Buckshot Roulette AI.exe     ← 双击启动；原版引擎 + 内嵌最终修改 PCK
  steam_api64.dll/.rne, steam_emu.ini ← 原版运行依赖
  AI对战使用说明.md
  source/
    ai/                         新增：配置页、规则、内置策略、LLM 客户端、MP 3D AI 管理器
    scripts/GlobalVariables.gd  原版自动加载脚本（默认中文 + 本地房配置字段）
    multiplayer_scripts/        被修补的原版多人脚本
    tests/test_ai_core.gd       内置策略离线自测
```

## 已完成的验证

- **真实原版 3D 场景、4 个全 AI（1 轮）**：从配置页自动进入 `mp_main.tscn`；四个原版角色自动抓取桌面道具、使用道具、拾取霰弹枪、选择目标射击；3D 血量显示器从 5 依次下降、出现淘汰/复活与换弹匣；日志出现 `running win routine with winning socket: 3`、`game has concluded`，结算后自动回到配置页并可再次开始。截图确认原版角色模型、面具、手部、霰弹枪、桌面道具与自定义名牌（含中文/Emoji/英文）均显示正常。
- **真实原版 3D 场景、2 个 AI（单人观战）**：两个 socket 1/3 原版角色入座，自动完成拾取并进入 `shooting` 阶段。
- **真实原版 3D 场景、人机（房主人类 + 1 AI）**：房主进入原版第一人称公文包道具拾取界面，AI 席位自动完成抓取；人类输入未被替换，仍由原版逻辑处理。
- **内置策略 / 规则核心**：90 项离线断言通过（从旧内核继承的规则、隐私与 42 场 2/3/4 人随机对局测试）。
- **LLM 客户端（双协议）**：本地模拟接口 13 项断言全部通过——Anthropic `/v1/messages` 端点补全、连接测试、合法动作、代码块 JSON、`thinking`+`text` 多块响应、非法输出修正重试、401 错误透传，以及 OpenAI 协议回归；请求日志核对确认 `x-api-key`、`anthropic-version`、Bearer、`max_tokens=777`、顶层 `system`、消息列表无 system role、追加提示样例标记与规则书均正确，且无 `Origin` 头。
- **真实程序配置页**：已用鼠标键盘验收退格删除、Ctrl+A 全选替换 URL、接口协议切换为 Anthropic Messages 以及界面状态提示。
- **模型拉取**：本地模拟接口 12 项断言全部通过，覆盖 OpenAI/Anthropic 模型端点推导、`data[].id` / `display_name` 解析、跨协议请求头、401 透传、空列表和空地址提示；请求日志确认只发送 GET，并携带正确 Bearer / `x-api-key` / `anthropic-version`。

## 补充说明

- 「原版游戏」按钮仍保留在配置页右上角，重置本地房标记并进入原始主菜单；可玩未修改的原版单人 3D 模式或原版 Steam 联机（依赖本机 Steam 模拟环境）。
- 本地 AI 房所有 3D 演出都在同一进程内执行；不需要联网、不需要 Steam 好友、不需要开多个窗口。
