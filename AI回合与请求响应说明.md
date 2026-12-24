# AI 如何知道轮到它，以及发给模型的请求与返回

本文对应最终版原版 3D 角色驱动实现。核心文件：

- `source/ai/mp_bot_manager.gd`：回合判定、战局视图 JSON、合法动作、知识同步、把动作翻译成原版请求。
- `source/ai/ai_provider.gd`：OpenAI `/chat/completions` 与 Anthropic `/v1/messages` 请求/响应、JSON 提取、校验重试。
- `source/ai/ai_rules.gd`：发给模型的完整中文规则书与提示词模板。
- `source/ai/ai_builtin.gd`：内置机制策略；它吃完全相同的视图 JSON。

> AI 不读取屏幕、不读取鼠标/画面、也拿不到隐藏弹膛顺序。**所有判断只来自下面这份由原版状态生成的 JSON 视图。**

---

## 一、AI 如何知道“现在是我的回合”

AI 由 `mp_bot_manager.gd` 的 `_process()` 每帧检查原版 3D 房间的状态。只有同时满足以下全部条件，管理器才会给该席位生成视图并调用 AI：

```gdscript
func _process(_delta: float) -> void:
	if not initialized or game_state == null or round_manager == null:
		return
	_sync_knowledge()
	_handle_grabbing()
	if not busy.is_empty():
		_advance_busy()
		return
	if not bool(round_manager.intro_finished):
		return
	if bool(game_state.MAIN_shotgun_loading_in_progress) or bool(game_state.MAIN_item_grabbing_in_progress) or bool(game_state.MAIN_running_win_routine):
		return
	var p = _get_active_prop()          # game_state.MAIN_active_current_turn_socket 对应的原版玩家
	if p == null or not bool(p.cpu_enabled):
		return
	if int(p.health_current) <= 0 or not bool(p.has_turn):
		return
	if bool(p.is_grabbing_items) or bool(p.is_interacting_with_item) or bool(p.is_shooting) or bool(p.is_holding_item_to_place) or bool(p.is_on_secondary_interaction) or bool(p.is_stealing_item) or bool(p.is_viewing_jammer) or bool(p.is_holding_shotgun):
		return
	if _now_ms() < next_think_at:
		return
	_begin_ai_turn(p)
```

翻译成实际条件：

1. 原版回合管理器已经把当前行动者的 socket 写进 `game_state.MAIN_active_current_turn_socket`。
2. 该 socket 对应玩家 `p` 是 CPU 控制的 AI 席位（`p.cpu_enabled == true`）；人类房主席位不进入 AI 决策。
3. 该席位还活着（`health_current > 0`），并且原版已经授予它行动权（`p.has_turn == true`）。原版被干扰器跳过、正在换弹、拾取道具、死亡、结算时，这里都不会调用 AI。
4. 管理器当前没有正在等待的动作/动画（`busy` 为空）。上一次“拿道具/用道具/捡枪/射击”的原版动画和请求结束后，才允许下一次决策。
5. 已经过了原版镜头移动后的短暂停顿（默认约 450ms × 行动节奏，最少 100ms），避免刚切镜头就立刻开枪。

**它在数据里如何确认是自己的回合：**

`_build_view(p)` 生成 JSON 时写入：

```json
"turn": {
  "active_player_id": 1,
  "active_player_name": "Agnes",
  "direction": "CW",
  "load_number": 2,
  "loads_per_round": 4,
  "sawed_barrel": false
},
"self": {
  "id": 1,
  "name": "Agnes"
}
```

同时 `legal_actions` 只会为“当前正在行动且 `has_turn==true`”的席位生成；若不是它的回合，`_legal_actions_for()` 直接返回空数组。因此模型既可以从 `turn.active_player_id == self.id` 确认轮到自己，也可以看到此刻可选的动作清单。

### 一回合内多次询问

AI 使用道具（例如先放大镜、再手铐、再开枪）时，每次只返回一个动作。管理器执行完一个动作后：

- 若原版逻辑把回合交给下一位：`MAIN_active_current_turn_socket` 改变，管理器不再为旧席位请求模型；
- 若该 AI 仍保有行动权（例如空包弹自射连动，或道具使用后 `has_turn` 恢复为 `true`）：管理器会把**更新后的完整视图**重新发给同一个模型，让它决定下一动作；
- 模型不保留跨请求的隐藏记忆；每次调用都是“完整规则书 + 当前完整状态视图”。

### 原版回合与 AI 的时序

```text
原版 MP_RoundManager.PassTurn()
  → MAIN_active_current_turn_socket = 1
  → GiveTurnPermissions(p) / p.has_turn = true
  → mp_bot_manager._process() 检测到条件满足
  → _build_view(p)
  → 内置策略 or 调用 LLM
  → 校验动作
  → 调原版请求（拾取/交互/射击）
  → 原版 PipeData 同步 + 原版 3D 动画
  → 动画/回合完成，busy 清空
  → 若仍为此席位回合，重新构建新视图再问一次；否则等待下一个带 has_turn 的 CPU 席位
```

---

## 二、管理器发给 AI 的到底是什么

发给 LLM 的消息由 `ai_provider.gd::decide()` 构造，固定为两条消息（之后失败重试时才追加）：

```json
[
  { "role": "system", "content": "完整中文规则书 + 该席位角色设定 + 输出约束" },
  { "role": "user",   "content": "当前战局（JSON，程序生成）：\n{...权威状态 JSON...}\n\n请从 legal_actions 中选一个动作，只输出 JSON 对象。" }
]
```

### 2.1 system 消息内容

由 `ai_rules.gd::build_system_prompt(view)` 生成，开头是：

```text
你是 Buckshot Roulette（恶魔轮盘）离线 AI 对战中的 AI 玩家，玩家数字 id 为 1，名字为「Agnes」。
你只能控制这一名玩家，不能控制其他人，也不能假设自己能看到画面、动画或隐藏信息。
```

紧接着是完整的 `RULEBOOK_ZH`，包括：

- 游戏概述、对局轮数、目标；
- 弹匣公开数量与隐藏顺序、`private_knowledge` 含义、推断规则、实弹/空包弹、连动；
- 跳过层数、回合方向、淘汰与下一轮；
- 全部 11 种道具的精确效果（手锯、放大镜、干扰器、手铐、香烟、啤酒、燃烧手机、过期药、逆变器、肾上腺素、指示器遥控器）；
- 合法动作只能从 `legal_actions` 选择；
- JSON 输出字段定义和示例。

如果该席位配置了「追加系统提示」，会再追加：

```text
【玩家自定义补充设定】
<该席位填写的文字>
```

系统提示词末尾要求：`接下来用户消息会给出一个完整、权威的战局 JSON 视图……只输出一个合法 JSON 动作对象。`

### 2.2 user 消息：完整战局 JSON

`mp_bot_manager.gd::_build_view(p)` 以原版 `MP_GameStateManager` 为数据源生成，结构如下（以下数值/事件为 `socket=1` 的示例，不是固定对局）：

```json
{
  "game": "Buckshot Roulette AI Arena",
  "round": {
    "current_round": 2,
    "total_rounds": 3,
    "current_round_winner_id": null,
    "first_dead_player_id": 0
  },
  "turn": {
    "active_player_id": 1,
    "active_player_name": "Agnes",
    "direction": "CW",
    "load_number": 2,
    "loads_per_round": 4,
    "sawed_barrel": false
  },
  "self": {
    "id": 1,
    "name": "Agnes",
    "kind": "llm",
    "hp": 4,
    "max_hp": 5,
    "alive": true,
    "items": ["magnifier", "beer", "jammer"],
    "skip_turns": 0,
    "private_knowledge": {
      "chamber": [
        { "position": 1, "shell": "unknown" },
        { "position": 2, "shell": "live" },
        { "position": 3, "shell": "unknown" },
        { "position": 4, "shell": "blank" }
      ],
      "effective_current_shell": "unknown",
      "note": "chamber 只包含你已揭示或可按公开数量推出的信息；unknown 表示确实未知。"
    }
  },
  "players": [
    {
      "id": 0, "name": "系统", "kind": "builtin",
      "hp": 0, "max_hp": 3, "alive": false,
      "items": [], "skip_turns": 0,
      "round_wins": 0, "total_damage_dealt": 2
    },
    {
      "id": 1, "name": "Agnes", "kind": "llm",
      "hp": 4, "max_hp": 5, "alive": true,
      "items": ["magnifier", "beer", "jammer"], "skip_turns": 0,
      "round_wins": 1, "total_damage_dealt": 3
    },
    {
      "id": 2, "name": "AI 左席", "kind": "llm",
      "hp": 5, "max_hp": 5, "alive": true,
      "items": ["cigarettes", "inverter"], "skip_turns": 0,
      "round_wins": 1, "total_damage_dealt": 4
    },
    {
      "id": 3, "name": "AI 右席", "kind": "builtin",
      "hp": 2, "max_hp": 3, "alive": true,
      "items": ["handsaw", "beer"], "skip_turns": 1,
      "round_wins": 0, "total_damage_dealt": 1
    }
  ],
  "shells": {
    "remaining_in_load": 4,
    "remaining_live": 2,
    "remaining_blank": 2,
    "probability_next_live": 0.5,
    "order_is_hidden": true
  },
  "last_events": [
    "系统 使用 啤酒",
    "Agnes 使用 燃烧手机",
    "AI 左席 准备开枪（目标 socket 0）"
  ],
  "legal_actions": [
    { "action": "use_item", "item": "magnifier" },
    { "action": "use_item", "item": "beer" },
    { "action": "use_item", "item": "jammer", "target_id": 2 },
    { "action": "shoot", "target_id": 0 },
    { "action": "shoot", "target_id": 1 },
    { "action": "shoot", "target_id": 2 },
    { "action": "shoot", "target_id": 3 }
  ],
  "note": "你看不到画面。此 JSON 是程序提供的权威战局视图；请只从 legal_actions 中选择动作。"
}
```

> 上面示例中 `last_events` 是管理器记录的近期 AI 动作摘要；原版 3D 画面、动画进度、鼠标位置、隐藏弹膛实际排列都不会出现在 JSON 中。示例中的 `private_knowledge` 展示的是该模型自己已知/可推断的位置。

### 2.3 信息权限：为什么模型不知道别人的秘密

`mp_bot_manager.gd` 维护每个 socket 自己的知识数组：

- 放大镜：仅把使用者自己的 `knowledge[0]` 写成真实当前子弹；
- 燃烧手机：仅把使用者自己的对应位置写为真实子弹；
- 逆变器：同步翻转已知当前位置者的知识（原版公开剩余数量也变化）；
- 啤酒/射击：所有知识数组左移一位；换新弹匣时清空；
- 根据 `shells.remaining_live / remaining_blank` 与已知位置做唯一性推断，填成 `unknown` 或必然结果。

`_build_view(p)` 只读取 `p` 自己的知识；`players[]` 只包含公开血量、存活、公开道具和跳过状态。实际隐藏子弹顺序虽然被管理器读取用于裁判，但不会写进 `view` 给任何模型。

### 2.4 legal_actions 如何生成

`_legal_actions_for(p)` 根据原版库存与规则实时生成，不会把不合法动作交给 AI：

- `handsaw`：仅当枪管尚未锯短时可使用；
- `magnifier` / `cigarettes` / `beer` / `burner_phone` / `inverter` / `remote`：持有即可用（无额外目标字段）；
- `jammer`：持有且有存活、未被干扰的对手时，为每个合法目标生成一条 `target_id`；
- `adrenaline`：为每个有非肾上腺素道具的存活对手 × 可夺取道具生成动作；若夺到干扰器，再为每个合法内层目标生成带 `inner_target_id` 的版本；
- `shoot`：为每个存活玩家（包括自己）生成一条 `target_id`。

---

## 三、实际发出的 HTTP 请求

### 3.1 OpenAI 兼容协议（`/chat/completions`）

端点拼接（`build_endpoint`）：

- `http://127.0.0.1:11434/v1` → `http://127.0.0.1:11434/v1/chat/completions`
- `https://relay.example.com` → `https://relay.example.com/v1/chat/completions`
- 完整 `.../chat/completions` 原样使用。

请求头：

```http
POST /v1/chat/completions HTTP/1.1
Host: relay.example.com
Content-Type: application/json
Accept: application/json
Cache-Control: no-cache
Authorization: Bearer sk-你的Key
```

请求体（模型名等为示例，`messages` 内容按上文规则书与状态 JSON 填充）：

```json
{
  "model": "gpt-4o-mini",
  "messages": [
    { "role": "system", "content": "你是 Buckshot Roulette……完整规则书……【玩家自定义补充设定】……" },
    { "role": "user", "content": "当前战局（JSON，程序生成）：\n{...}\n\n请从 legal_actions 中选一个动作，只输出 JSON 对象。" }
  ],
  "temperature": 0.4,
  "stream": false,
  "reasoning_effort": "high",
  "speed": 1.5
}
```

> `reasoning_effort` 仅在界面 Effort 非 Off 时发送（Off 不发送）；`speed: 1.5` 仅在 ⚡ 1.5x 开启时发送；两者均为可选字段，旧配置默认不发送。

对应的标准返回（`choices[0].message.content` 里是字符串，字符串内容才是动作 JSON）：

```json
{
  "id": "chatcmpl-xxx",
  "object": "chat.completion",
  "model": "gpt-4o-mini",
  "choices": [
    {
      "index": 0,
      "message": {
        "role": "assistant",
        "content": "{\"action\":\"use_item\",\"item\":\"magnifier\",\"say\":\"先看清楚这一发。\"}"
      },
      "finish_reason": "stop"
    }
  ],
  "usage": { "prompt_tokens": 1800, "completion_tokens": 30, "total_tokens": 1830 }
}
```

程序从 `content` 提取第一个完整 JSON 对象（允许 Markdown ```json 代码块包裹），然后校验动作。

### 3.2 Anthropic Messages 协议（`/v1/messages`）

端点拼接：

- `https://relay.example.com` → `https://relay.example.com/v1/messages`
- `https://relay.example.com/api/anthropic` → `https://relay.example.com/api/anthropic/v1/messages`
- 已填 `/v1` 或完整 `/v1/messages` 时补全/原样使用。

请求头：

```http
POST /api/anthropic/v1/messages HTTP/1.1
Host: relay.example.com
Content-Type: application/json
Accept: application/json
Cache-Control: no-cache
anthropic-version: 2023-06-01
x-api-key: sk-ant-你的Key
Authorization: Bearer sk-ant-你的Key
```

> 同时带 `x-api-key` 与 `Authorization: Bearer` 是为了兼容不同中转站；官方或中转站通常识别其中一个即可。

请求体（注意 `system` 在顶层，`messages` 只有 user/assistant）：

```json
{
  "model": "claude-sonnet-4-5",
  "max_tokens": 1024,
  "system": "你是 Buckshot Roulette……完整规则书……【玩家自定义补充设定】……",
  "messages": [
    { "role": "user", "content": "当前战局（JSON，程序生成）：\n{...}\n\n请从 legal_actions 中选一个动作，只输出 JSON 对象。" }
  ],
  "temperature": 1.0,
  "stream": false,
  "thinking": { "type": "enabled", "budget_tokens": 8192 },
  "speed": 1.5
}
```

> Anthropic 的 Effort 非 Off 时映射为扩展思考预算（Minimal 1024 / Low 2048 / Medium 4096 / High 8192 / XHigh 12288 / Max 16384 / Ultra 24576），同时 `temperature` 固定为 1.0，必要时自动提高 `max_tokens` 到预算 + 1024；Off 不发送 `thinking`。`speed: 1.5` 仅在 ⚡ 1.5x 开启时附加。

正常返回：

```json
{
  "id": "msg_xxx",
  "type": "message",
  "role": "assistant",
  "model": "claude-sonnet-4-5",
  "content": [
    { "type": "thinking", "thinking": "我认为当前……" },
    {
      "type": "text",
      "text": "{\"action\":\"use_item\",\"item\":\"jammer\",\"target_id\":2,\"say\":\"先限制他的下一回合。\"}"
    }
  ],
  "stop_reason": "end_turn",
  "stop_sequence": null,
  "usage": { "input_tokens": 1900, "output_tokens": 35 }
}
```

程序拼接所有 `type == "text"` 的块（忽略 `thinking` 块），再从文本里提取动作 JSON。若少数中转站在 `/v1/messages` 返回 OpenAI 风格 `choices`，程序也有兼容回退。

### 3.3 测试连接请求

点击「测试连接」时只发一次最小请求：

```json
[
  { "role": "system", "content": "你是一个连接测试助手。" },
  { "role": "user", "content": "请只回复：OK" }
]
```

OpenAI 转为 `messages`；Anthropic 转为顶层 `system` + 单条 user `messages`。界面只显示成功或 HTTP/网络错误信息，不打印 API Key。

---

## 四、AI 返回的动作格式

模型必须输出一个 JSON 对象。字段：

| 字段 | 何时需要 | 含义 |
|---|---|---|
| `action` | 总是 | `"use_item"` 或 `"shoot"` |
| `item` | `use_item` | 道具英文 id：`handsaw` / `magnifier` / `jammer` / `cigarettes` / `beer` / `burner_phone` / `inverter` / `adrenaline` / `remote` 等 |
| `target_id` | `shoot`、`jammer`、`adrenaline` | 目标玩家 socket 数字 id（`shoot` 可为自己） |
| `steal_item` | `adrenaline` | 从目标处夺取的道具英文 id |
| `inner_target_id` | 夺取到 `jammer` 时 | 干扰器要作用的内层目标 socket id |
| `say` | 可选 | 一句角色台词，最长 180 字符；仅保存在动作结果里，当前 3D 管理器不作为执行条件，也不强制显示字幕 |

示例：

```json
{"action":"shoot","target_id":2,"say":"这发是实弹，抱歉了。"}
```

```json
{"action":"shoot","target_id":1,"say":"空包弹，继续我的回合。"}
```

```json
{"action":"use_item","item":"beer","say":"先退掉这一发。"}
```

```json
{"action":"use_item","item":"jammer","target_id":2,"say":"先让最危险的那位安静一轮。"}
```

```json
{"action":"use_item","item":"adrenaline","target_id":2,"steal_item":"jammer","inner_target_id":0,"say":"你的干扰器归我了。"}
```

### 返回无效时怎么办

`ai_provider.gd::decide()` 的处理顺序：

1. HTTP 非 2xx / 网络错误 / 超时 / 空内容：直接返回失败。`mp_bot_manager.gd` 记录 `LLM 调用失败：…；本回合回退到内置策略。`，改用 `BuiltinAI.choose(view)` 产生同样合法格式的动作。
2. 返回文本里提取不到 JSON 对象：追加上一次 assistant 输出与 user 修复提示“你上一次的输出无效：模型输出不是可解析的 JSON 对象。请重新阅读当前战局与 legal_actions，只输出一个合法的 JSON 动作对象。”，再请求一次。
3. JSON 能解析但动作不在 `legal_actions`：同上，错误原因改为“模型给出的动作不在 legal_actions 中”，再请求一次。
4. 第二次仍失败：返回失败，管理器回退内置策略。

## 五、收到合法动作后如何操作原版角色

模型返回动作后，`mp_bot_manager.gd` 不直接修改血量或子弹，而是把它翻译为原版请求：

| AI 返回 | 管理器调用 | 原版效果 |
|---|---|---|
| `use_item`（放大镜、香烟、啤酒、干扰器、逆变器等） | `p.item_interaction.InteractWithItemRequest(item_obj, false)`（干扰器还需要 `InteractWIthItemRequest_Secondary({"item_id":3,"item_selected_socket_number":target_id})`） | 原版角色拿起/使用道具动画，`PipeData` 走原版校验并修改原版状态、桌面模型、血量显示器等 |
| `use_item` + `adrenaline` | 先 `InteractWithItemRequest(adrenaline_obj,false)`，等 `p.is_stealing_item==true` 后对目标的道具调用 `InteractWithItemRequest(victim_item,true)`，若夺到干扰器再发二次目标请求 | 原版夺物/使用动画与状态变化 |
| `shoot` + `target_id` | 先 `p.shotgun.PickupShotgun()`，等待拾枪动画后 `p.shotgun.Shoot(null, target_id)` | 原版拾枪、瞄准、后坐力、枪口火焰/烟雾/血迹、血量扣减、死亡/复活、镜头切换与回合结束 |
| 道具分配阶段（不经过模型） | `p.item_manager.GrabItemRequest()` / `PlaceItemRequest(slot)` | 原版角色从公文包取道具、放到桌面模型 |

所以模型只做“决策”，实际 3D 角色动作、血量、弹药、阵营、镜头、动画与结算全部由原版 `mp_main.tscn` 的原版对象执行。AI 下一次看到的 JSON，是这些原版动作执行后的新状态。
