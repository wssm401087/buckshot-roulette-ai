extends RefCounted
## 规则、道具定义与提示词。所有 AI（内置策略与大语言模型）使用同一份公开规则文本。

const ITEM_ORDER := [
	"handsaw", "magnifier", "jammer", "handcuffs", "cigarettes", "beer",
	"burner_phone", "expired_medicine", "inverter", "adrenaline", "remote"
]

const ITEMS := {
	"handsaw": {
		"zh": "手锯",
		"short": "锯短枪管，下一发实弹伤害 +1（变为 2）。每次射击后枪管恢复。",
		"desc": "锯短枪管：下一发射出的实弹造成 2 点伤害。每次射击后失效。"
	},
	"magnifier": {
		"zh": "放大镜",
		"short": "私下查看当前弹膛中的子弹。",
		"desc": "私下查看当前弹膛中的子弹；结果只有使用者知道。"
	},
	"jammer": {
		"zh": "干扰器",
		"short": "指定一名存活对手，使其跳过下一次行动回合。",
		"desc": "指定一名存活对手，使其跳过下一次行动回合；可叠加。"
	},
	"handcuffs": {
		"zh": "手铐",
		"short": "指定一名存活对手，使其跳过下一次行动回合。",
		"desc": "指定一名存活对手，使其跳过下一次行动回合；可叠加。"
	},
	"cigarettes": {
		"zh": "香烟",
		"short": "恢复 1 点生命（不超过生命上限）。",
		"desc": "恢复 1 点生命，不能超过生命上限；满血时使用没有治疗效果。"
	},
	"beer": {
		"zh": "啤酒",
		"short": "退出当前弹膛中的子弹，不造成伤害；所有人都会看到退出的是哪种子弹。",
		"desc": "退出当前弹膛中的子弹，不造成伤害；所有人都会看到退出的是实弹还是空包弹。若退出的是本匣最后一发，装填新弹匣并把回合交给下一位存活玩家。"
	},
	"burner_phone": {
		"zh": "燃烧手机",
		"short": "私下窥探未来某一发子弹的位置与类型。",
		"desc": "私下得知未来某一发（不包含当前这一发）的位置与类型；结果只有使用者知道。没有未来子弹时使用无效果。"
	},
	"expired_medicine": {
		"zh": "过期药",
		"short": "50% 恢复 2 点生命，50% 失去 1 点生命（可能致死）。",
		"desc": "50% 概率恢复 2 点生命（不超过上限），50% 概率失去 1 点生命，可能因此死亡。"
	},
	"inverter": {
		"zh": "逆变器",
		"short": "把当前弹膛中的子弹在实弹/空包弹之间切换；不会公开切换后的结果。",
		"desc": "把当前弹膛中的子弹在实弹与空包弹之间切换；公开的剩余实弹/空包弹数量随之变化，但不会公开切换后的结果。此前知道当前子弹的人会知道切换后的类型。"
	},
	"adrenaline": {
		"zh": "肾上腺素",
		"short": "夺取一名存活对手的一件道具并立即使用（不能夺取肾上腺素）。",
		"desc": "选择一名有道具的存活对手，夺取其中一件非肾上腺素道具并立即由使用者使用。若夺到干扰器或手铐，还要为其选择一名存活对手作为目标。"
	},
	"remote": {
		"zh": "指示器遥控器",
		"short": "反转之后的回合方向（顺时针 <-> 逆时针）。",
		"desc": "反转之后的回合方向：顺时针变为逆时针，或逆时针变为顺时针。当前使用者仍继续行动。"
	}
}

const RULEBOOK_ZH := """【游戏概述】
这是 Buckshot Roulette（恶魔轮盘）的离线 AI 对战版本。每局 2 至 4 名玩家，可由人类与 AI 混合，也可全部由 AI 参加。每人有生命值；轮到你时，可以使用任意多件可用道具，最后必须用霰弹枪朝一名存活玩家（可以自己）开一枪。活到本轮最后一名的人赢得本轮。整场比赛进行若干轮（默认 3 轮），赢得轮数最多者夺冠；若轮数相同，比较累计造成的伤害；仍相同则为平局。

【弹匣与信息】
1. 每次装填会公开本匣的实弹数与空包弹数，但弹膛内的实际排列顺序不会公开给任何人。发射或退出后，公开的剩余实弹/空包弹数量会同步更新。
2. 玩家只能看到公开信息与自己道具揭示的私有信息。视角中的 private_knowledge 就是你独有的信息；其中 chamber 列出每个位置的已知结果或 unknown。概率 probability_next_live 由公开剩余数量计算。
3. 每名玩家当前持有的道具属于公开信息（会出现在 players[].items 中）；但道具揭示出的具体结果只属于使用者。
4. 推理规则：如果所有未知位置中剩余的实弹数或空包弹数为 0，就能确定未知位置的类型。请充分利用已知位置和剩余数量；不要假设知道他人的私有信息。
5. 实弹造成 1 点伤害；若枪管已被手锯锯短，该发实弹造成 2 点伤害。空包弹不造成伤害。
6. 朝自己开出空包弹时，你立即继续行动（不换人）；若这是本匣最后一发，则仍会装入新弹匣并轮到下一位存活玩家。朝自己开出实弹会受到伤害。朝别人射击后，若目标未死亡，回合通常交给下一位存活玩家。
7. 本匣打空后会自动装入新弹匣；新弹匣装好后轮到下一位存活玩家。每回合默认 4 次装填后循环使用预设分布。

【回合与状态】
1. 使用大多数道具不会结束你的回合；使用道具后仍可继续使用道具或开枪。
2. 跳过标记（skip_turns）：当轮到你行动时，每有 1 层跳过标记，你失去这次行动机会，层数减 1，然后轮到下一位存活玩家。手铐和干扰器各增加 1 层。
3. 回合方向：CW 表示按玩家编号从小到大循环，CCW 表示从大到小循环；只有存活玩家参与循环。遥控器反转方向。
4. 玩家生命降到 0 即被淘汰（本轮不能再次行动）。当只剩 1 名存活玩家时本轮结束；随后所有人以新的生命值开始下一轮，道具清空并重新发放。

【道具规则】
- handsaw（手锯）：消耗；锯短枪管，使下一发射出的实弹伤害变为 2。每次射击后恢复原状。已经锯短时不能再次使用。
- magnifier（放大镜）：消耗；私下查看当前弹膛，结果只写入使用者的 private_knowledge。
- jammer（干扰器）：消耗；必须指定一名存活对手为目标，使其跳过下一次行动回合（skip_turns +1）。
- handcuffs（手铐）：消耗；必须指定一名存活对手为目标，使其跳过下一次行动回合（skip_turns +1）。
- cigarettes（香烟）：消耗；恢复 1 点生命，不超过生命上限。
- beer（啤酒）：消耗；退出当前弹膛的子弹，不造成伤害，并向所有人公开退出的是实弹还是空包弹。若本匣因此打空，则装填新弹匣并轮到下一位存活玩家。
- burner_phone（燃烧手机）：消耗；私下窥探未来某一发（不是当前这一发）子弹的位置与类型，结果只写入使用者的 private_knowledge。没有未来子弹时无效果。
- expired_medicine（过期药）：消耗；50% 概率恢复 2 点生命（不超过上限），50% 概率失去 1 点生命（可能致死）。
- inverter（逆变器）：消耗；把当前弹膛的子弹切换为相反类型；公开剩余数量变化但不公开结果。此前知道当前子弹的人会翻转其知识。
- adrenaline（肾上腺素）：消耗；选择一名拥有非肾上腺素道具的存活对手，夺取其中一件并立即由你使用。若夺到干扰器或手铐，还需指定一名存活对手（可以是原持有者）作为目标。被夺走的道具会从对方物品栏移除。
- remote（指示器遥控器）：消耗；反转回合方向（CW <-> CCW）。当前玩家仍继续行动。

【合法动作与输出格式】
程序会在 legal_actions 中罗列你此刻所有合法动作。你只能从 legal_actions 中选择一项，不要发明不存在的动作、道具、目标或数值。
只输出一个 JSON 对象，不要输出 Markdown 代码块或额外说明。字段：
- "action": "use_item" 或 "shoot"
- "item": 当 action 为 use_item 时，填合法动作里的道具英文 id
- "target_id": 目标玩家的数字 id；当合法动作有该字段时必须原样填写
- "steal_item": 仅 adrenaline 需要，填被夺取道具的英文 id
- "inner_target_id": 仅当夺到的道具是 jammer 或 handcuffs 时需要，填内层目标的数字 id
- "say": 一句简短的中文角色台词或战术自述（建议 30 字以内，可省略）
示例：{"action":"use_item","item":"magnifier","say":"让我先看看这一发。"}
示例：{"action":"shoot","target_id":0,"say":"这发是实弹，抱歉了。"}
若你的第一反应不是合法动作，请重新对照 legal_actions；无效输出会被程序拒绝或回退到内置策略。"""


static func item_zh(id: String) -> String:
	if ITEMS.has(id):
		return ITEMS[id]["zh"]
	return id


static func item_desc(id: String) -> String:
	if ITEMS.has(id):
		return ITEMS[id]["desc"]
	return id


static func item_short(id: String) -> String:
	if ITEMS.has(id):
		return ITEMS[id]["short"]
	return id


static func shell_zh(shell: String) -> String:
	if shell == "live":
		return "实弹"
	if shell == "blank":
		return "空包弹"
	if shell == "unknown" or shell == null or shell == "":
		return "未知"
	return str(shell)


static func kind_zh(kind: String) -> String:
	if kind == "human":
		return "人类"
	if kind == "builtin":
		return "内置 AI"
	if kind == "llm":
		return "LLM AI"
	return kind


static func build_system_prompt(view: Dictionary) -> String:
	var pid := int(view.get("self", {}).get("id", 0))
	var pname := str(view.get("self", {}).get("name", ""))
	if pname == "":
		pname = "（无名）"
	return "你是 Buckshot Roulette（恶魔轮盘）离线 AI 对战中的 AI 玩家，玩家数字 id 为 %d，名字为「%s」。你只能控制这一名玩家，不能控制其他人，也不能假设自己能看到画面、动画或隐藏信息。\n\n%s\n\n【本局决策输入】\n接下来用户消息会给出一个完整、权威的战局 JSON 视图。它已经按信息权限裁剪：没有实际弹膛顺序，没有他人的私有知识。请严格基于该 JSON 的 self、players、shells、private_knowledge、last_events 与 legal_actions 做决策。只输出一个合法 JSON 动作对象。" % [pid, pname, RULEBOOK_ZH]


static func build_user_prompt(view: Dictionary) -> String:
	return "当前战局（JSON，程序生成）：\n" + JSON.stringify(view, "  ", false) + "\n\n请从 legal_actions 中选一个动作，只输出 JSON 对象。"


static func build_repair_prompt(error_text: String) -> String:
	return "你上一次的输出无效：%s\n请重新阅读当前战局与 legal_actions，只输出一个合法的 JSON 动作对象。" % error_text


static func sanitize_say(value: Variant) -> String:
	var s := str(value if value != null else "")
	s = s.replace("\r", " ").replace("\n", " ").strip_edges()
	if s.length() > 180:
		s = s.substr(0, 180) + "…"
	return s
