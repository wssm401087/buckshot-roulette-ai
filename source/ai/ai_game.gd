extends RefCounted
## 纯逻辑的恶魔轮盘 AI 对战引擎。所有 AI 决策都只通过 get_view_for(pid) 获取信息。

const Rules = preload("res://ai/ai_rules.gd")

const SEQUENCE_PRESETS := {
	2: [[1, 2], [2, 1], [2, 2], [3, 2], [1, 1], [2, 3], [3, 3], [3, 1], [4, 2]],
	3: [[2, 3], [3, 2], [3, 3], [4, 3], [2, 2], [3, 4], [4, 4], [4, 2], [3, 1], [1, 1]],
	4: [[3, 4], [3, 2], [3, 3], [4, 3], [2, 2], [3, 4], [4, 4], [4, 2], [3, 1], [2, 1]]
}

const ITEM_CAPS := {
	"handsaw": 2, "magnifier": 2, "jammer": 1, "handcuffs": 1,
	"cigarettes": 2, "beer": 4, "burner_phone": 4,
	"expired_medicine": 2, "inverter": 3, "adrenaline": 2, "remote": 1
}

const ITEM_POOL_SINGLE := [
	"handsaw", "magnifier", "handcuffs", "cigarettes", "beer",
	"burner_phone", "expired_medicine", "inverter", "adrenaline"
]
const ITEM_POOL_MULTI := [
	"handsaw", "magnifier", "jammer", "cigarettes", "beer",
	"burner_phone", "inverter", "adrenaline", "remote"
]

var rng := RandomNumberGenerator.new()
var players: Array = []
var rounds_total: int = 3
var loads_per_round: int = 4
var pool_mode: String = "single"
var round_index: int = 0
var load_index: int = 0
var round_wins: Array = []
var damage_dealt: Array = []
var kills: Array = []
var round_over: bool = false
var match_over: bool = false
var match_winner_id: int = -1
var round_winner_id: int = -1
var first_dead_pid: int = -1
var current_pid: int = -1
var turn_direction: int = 1
var shells: Array = []
var remaining_live: int = 0
var remaining_blank: int = 0
var sawed: bool = false
var last_action_summary: String = ""
var log_entries: Array = []
var _seq_bag: Array = []
var _total_items_used: int = 0
var _total_shots: int = 0
var _round_number_snapshot: int = 0


func setup_game(player_configs: Array, options: Dictionary = {}) -> void:
	rounds_total = clampi(int(options.get("rounds", 3)), 1, 9)
	loads_per_round = clampi(int(options.get("loads_per_round", 4)), 1, 8)
	pool_mode = str(options.get("pool_mode", "single"))
	if options.has("seed"):
		rng.seed = int(options["seed"])
	else:
		rng.randomize()
	players = []
	for i in range(player_configs.size()):
		var cfg: Dictionary = player_configs[i]
		var p := {
			"id": players.size(),
			"name": str(cfg.get("name", "")),
			"kind": str(cfg.get("kind", "builtin")),
			"provider": cfg.get("provider", {}),
			"hp": 1, "max_hp": 1, "alive": true,
			"items": [], "skip_turns": 0, "knowledge": []
		}
		players.append(p)
	round_wins = []
	damage_dealt = []
	kills = []
	for i in range(players.size()):
		round_wins.append(0)
		damage_dealt.append(0)
		kills.append(0)
	round_index = 0
	round_over = false
	match_over = false
	match_winner_id = -1
	round_winner_id = -1
	first_dead_pid = -1
	_seq_bag = []
	log_entries = []
	_total_items_used = 0
	_total_shots = 0


func start_match() -> void:
	# setup_game 已清空数据；若外部在 setup 之后再次调用，允许重复开始但保留配置。
	round_index = 0
	round_over = false
	match_over = false
	match_winner_id = -1
	round_winner_id = -1
	first_dead_pid = -1
	for i in range(players.size()):
		round_wins[i] = 0
		damage_dealt[i] = 0
		kills[i] = 0
	_seq_bag = []
	log_entries = []
	_total_items_used = 0
	_total_shots = 0
	_start_round()


func _start_round() -> void:
	round_over = false
	round_winner_id = -1
	sawed = false
	load_index = 0
	round_winner_id = -1
	for i in range(players.size()):
		var p: Dictionary = players[i]
		p.alive = true
		p.items = []
		p.skip_turns = 0
		p.knowledge = []
		p.hp = 0
	var n := players.size()
	var hmin := 3
	var hmax := 4
	if n == 3:
		hmin = 4
		hmax = 5
	elif n >= 4:
		hmin = 3
		hmax = 5
	var start_hp := rng.randi_range(hmin, hmax)
	for p in players:
		p.hp = start_hp
		p.max_hp = start_hp
	if first_dead_pid >= 0 and first_dead_pid < players.size():
		current_pid = first_dead_pid
	else:
		current_pid = rng.randi_range(0, n - 1)
	turn_direction = 1
	_log("━━━ 第 %d / %d 轮开始 ━━━" % [round_index + 1, rounds_total], "round")
	_log("本轮初始生命值：%d。先手：%s。" % [start_hp, _display_name(current_pid)], "info")
	_prepare_load(true)


func _pool_for_game() -> Array:
	if pool_mode == "multi":
		var arr: Array = ITEM_POOL_MULTI.duplicate()
		if players.size() == 2:
			arr.erase("remote")
		return arr
	return ITEM_POOL_SINGLE.duplicate()


func _draw_shell_counts() -> Array:
	if _seq_bag.is_empty():
		var presets: Array = SEQUENCE_PRESETS.get(players.size(), SEQUENCE_PRESETS[2])
		for pair in presets:
			_seq_bag.append([int(pair[0]), int(pair[1])])
		_shuffle(_seq_bag)
	var chosen = _seq_bag.pop_back()
	return chosen


func _shuffle(arr: Array) -> void:
	for i in range(arr.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var tmp = arr[i]
		arr[i] = arr[j]
		arr[j] = tmp


func _prepare_load(is_round_start: bool) -> void:
	load_index = (load_index % loads_per_round) + 1
	var counts := _draw_shell_counts()
	remaining_live = int(counts[0])
	remaining_blank = int(counts[1])
	shells = []
	for i in range(remaining_live):
		shells.append("live")
	for i in range(remaining_blank):
		shells.append("blank")
	_shuffle(shells)
	sawed = false
	for p in players:
		p.knowledge = []
		for i in range(shells.size()):
			p.knowledge.append("")
	var n := players.size()
	var imin := 2
	var imax := 4
	if n == 3:
		imin = 3
		imax = 5
	elif n >= 4:
		imin = 3
		imax = 4
	var item_amount := rng.randi_range(imin, imax)
	_award_items(item_amount)
	_log("第 %d 次装填：%d 发实弹、%d 发空包弹（顺序保密）；存活玩家各抽取最多 %d 件道具。" % [load_index, remaining_live, remaining_blank, item_amount], "load")
	last_action_summary = "新弹匣已装填：%d 实弹 / %d 空包弹" % [remaining_live, remaining_blank]


func _award_items(amount: int) -> void:
	var pool := _pool_for_game()
	for p in players:
		if not bool(p.alive):
			continue
		for k in range(amount):
			if p.items.size() >= 8:
				break
			var choices: Array = []
			for item in pool:
				if p.items.count(item) < int(ITEM_CAPS.get(item, 2)):
					choices.append(item)
			if choices.is_empty():
				break
			p.items.append(choices[rng.randi_range(0, choices.size() - 1)])


func _display_name(pid: int) -> String:
	if pid < 0 or pid >= players.size():
		return "未知玩家"
	var n := str(players[pid].name)
	if n == "":
		return "无名玩家#%d" % pid
	return n


func get_display_name(pid: int) -> String:
	return _display_name(pid)


func _alive_count() -> int:
	var c := 0
	for p in players:
		if bool(p.alive):
			c += 1
	return c


func _next_alive(from_pid: int) -> int:
	var n := players.size()
	if n == 0:
		return -1
	var idx := from_pid
	if idx < 0 or idx >= n:
		idx = 0
		for i in range(n):
			if bool(players[i].alive):
				return i
		return -1
	for step in range(1, n + 1):
		var j := posmod(idx + step * turn_direction, n)
		if bool(players[j].alive):
			return j
	return -1


func _log(text: String, kind: String = "info") -> void:
	log_entries.append({"text": text, "kind": kind, "pid": -1})
	if log_entries.size() > 500:
		log_entries.pop_front()


func add_system_log(text: String, kind: String = "warn") -> void:
	log_entries.append({"text": text, "kind": kind, "pid": -1})
	if log_entries.size() > 500:
		log_entries.pop_front()


func add_dialogue(pid: int, say: String) -> void:
	var clean := Rules.sanitize_say(say)
	if clean == "":
		return
	log_entries.append({"text": clean, "kind": "say", "pid": pid})
	if log_entries.size() > 500:
		log_entries.pop_front()


func _shift_knowledge() -> void:
	for p in players:
		if p.knowledge.size() > 0:
			p.knowledge.pop_front()


func private_effective_array(pid: int) -> Array:
	if pid < 0 or pid >= players.size():
		return []
	var p: Dictionary = players[pid]
	var result: Array = []
	for i in range(p.knowledge.size()):
		var v := str(p.knowledge[i])
		result.append(v if v != "" else "unknown")
	# 逻辑推断：如果未知位置里只剩实弹或只剩空包弹，则全部可确定。
	var known_live := 0
	var known_blank := 0
	for v in result:
		if v == "live":
			known_live += 1
		elif v == "blank":
			known_blank += 1
	var unseen_live := int(remaining_live) - known_live
	var unseen_blank := int(remaining_blank) - known_blank
	for i in range(result.size()):
		if result[i] == "unknown":
			if unseen_live <= 0 and unseen_blank > 0:
				result[i] = "blank"
			elif unseen_blank <= 0 and unseen_live > 0:
				result[i] = "live"
	return result


func _effective_current(pid: int) -> String:
	var eff := private_effective_array(pid)
	if eff.is_empty():
		return "unknown"
	return str(eff[0])


func _opponents_alive(pid: int) -> Array:
	var out: Array = []
	for p in players:
		if int(p.id) != pid and bool(p.alive):
			out.append(int(p.id))
	return out


func _can_use_any(p: Dictionary) -> bool:
	var actions := legal_actions_for(int(p.id))
	for a in actions:
		if a.get("action", "") == "use_item":
			return true
	return false


func legal_actions_for(pid: int) -> Array:
	var actions: Array = []
	if match_over or round_over or pid < 0 or pid >= players.size():
		return actions
	if pid != current_pid or not bool(players[pid].alive) or int(players[pid].skip_turns) > 0 or shells.is_empty():
		return actions
	var p: Dictionary = players[pid]
	var seen_items: Array = []
	for item in Rules.ITEM_ORDER:
		if not (item in p.items) or item in seen_items:
			continue
		seen_items.append(item)
		match item:
			"handsaw":
				if not sawed:
					actions.append(_mk_action("use_item", item))
			"magnifier", "cigarettes", "beer", "burner_phone", "expired_medicine", "inverter", "remote":
				actions.append(_mk_action("use_item", item))
			"jammer", "handcuffs":
				for oid in _opponents_alive(pid):
					actions.append(_mk_action("use_item", item, oid))
			"adrenaline":
				for oid in _opponents_alive(pid):
					var other: Dictionary = players[oid]
					var distinct_steal: Array = []
					for stolen in other.items:
						if stolen == "adrenaline" or stolen in distinct_steal:
							continue
						distinct_steal.append(stolen)
						if stolen == "jammer" or stolen == "handcuffs":
							for inner in _opponents_alive(pid):
								actions.append(_mk_action("use_item", "adrenaline", oid, stolen, inner))
						else:
							actions.append(_mk_action("use_item", "adrenaline", oid, stolen))
	for other in players:
		if bool(other.alive):
			actions.append(_mk_action("shoot", "", int(other.id)))
	return actions


func _mk_action(action: String, item: String = "", target_id: int = -999, steal_item: String = "", inner_target_id: int = -999) -> Dictionary:
	var d := {"action": action}
	if item != "":
		d["item"] = item
	if target_id != -999:
		d["target_id"] = target_id
	if steal_item != "":
		d["steal_item"] = steal_item
	if inner_target_id != -999:
		d["inner_target_id"] = inner_target_id
	return d


func _normalize_action(raw: Variant) -> Dictionary:
	var src: Dictionary = raw if raw is Dictionary else {}
	var a := {
		"action": str(src.get("action", "")),
		"item": str(src.get("item", "")),
		"target_id": -999,
		"steal_item": str(src.get("steal_item", "")),
		"inner_target_id": -999,
		"say": Rules.sanitize_say(src.get("say", ""))
	}
	if src.has("target_id") and src["target_id"] != null:
		a.target_id = int(src["target_id"])
	if src.has("inner_target_id") and src["inner_target_id"] != null:
		a.inner_target_id = int(src["inner_target_id"])
	return a


func _sig(action: Dictionary) -> String:
	return "%s|%s|%d|%s|%d" % [
		str(action.get("action", "")), str(action.get("item", "")),
		int(action.get("target_id", -999)), str(action.get("steal_item", "")),
		int(action.get("inner_target_id", -999))
	]


func _strip_for_match(action: Dictionary) -> Dictionary:
	var out: Dictionary = {
		"action": str(action.get("action", "")),
		"item": str(action.get("item", "")),
		"target_id": int(action.get("target_id", -999)),
		"steal_item": str(action.get("steal_item", "")),
		"inner_target_id": int(action.get("inner_target_id", -999))
	}
	return out


func validate_action(pid: int, raw: Variant) -> String:
	if match_over:
		return "对局已结束"
	if round_over:
		return "本轮已结束"
	if pid < 0 or pid >= players.size():
		return "玩家不存在"
	if pid != current_pid:
		return "现在不是该玩家的行动回合"
	if not bool(players[pid].alive):
		return "该玩家已被淘汰"
	if int(players[pid].skip_turns) > 0:
		return "该玩家本回合被跳过"
	if shells.is_empty():
		return "弹膛为空"
	var action := _normalize_action(raw)
	var sig := _sig(_strip_for_match(action))
	for legal in legal_actions_for(pid):
		if _sig(_strip_for_match(legal)) == sig:
			return ""
	return "动作不在合法动作列表中：%s" % _sig(_strip_for_match(action))


func submit_action(pid: int, raw: Variant) -> Dictionary:
	var err := validate_action(pid, raw)
	if err != "":
		return {"ok": false, "error": err}
	var action := _normalize_action(raw)
	if str(action.say) != "":
		add_dialogue(pid, str(action.say))
	if action.action == "use_item":
		_apply_use_item(pid, action)
	else:
		_apply_shoot(pid, action.target_id)
	return {"ok": true, "action": action, "round_over": round_over, "match_over": match_over, "last_action": last_action_summary}


func apply_skip(pid: int) -> bool:
	if match_over or round_over or pid != current_pid or pid < 0 or pid >= players.size():
		return false
	var p: Dictionary = players[pid]
	if int(p.skip_turns) <= 0:
		return false
	p.skip_turns = int(p.skip_turns) - 1
	_log("%s 被跳过本回合（剩余跳过层数 %d）。" % [_display_name(pid), int(p.skip_turns)], "skip")
	last_action_summary = "%s 被跳过本回合" % _display_name(pid)
	current_pid = _next_alive(pid)
	return true


func force_skip_current(pid: int) -> bool:
	if match_over or round_over or pid != current_pid:
		return false
	_log("%s 的行动无法执行，程序自动跳过本次行动。" % _display_name(pid), "warn")
	last_action_summary = "%s 被自动跳过" % _display_name(pid)
	current_pid = _next_alive(pid)
	return true


func _get_player(pid: int) -> Dictionary:
	if pid >= 0 and pid < players.size():
		return players[pid]
	return {}


func _consume_item(p: Dictionary, item: String) -> bool:
	var idx: int = p.items.find(item)
	if idx == -1:
		return false
	p.items.remove_at(idx)
	return true


func _apply_use_item(pid: int, action: Dictionary) -> void:
	var actor: Dictionary = players[pid]
	var item: String = action.item
	_consume_item(actor, item)
	_total_items_used += 1
	last_action_summary = ""
	_perform_item_effect(pid, item, action.target_id, action.steal_item, action.inner_target_id, false)
	# 道具致死检查
	if bool(actor.alive) == false and not round_over:
		_resolve_after_possible_death(pid)
	if round_over or match_over:
		return
	if shells.is_empty():
		var next_pid := _next_alive(pid)
		if next_pid >= 0:
			current_pid = next_pid
			_prepare_load(false)
		return
	if not bool(actor.alive):
		current_pid = _next_alive(pid)
		return
	current_pid = pid


func _perform_item_effect(pid: int, item: String, target_id: int, steal_item: String, inner_target_id: int, via_adrenaline: bool) -> void:
	var actor: Dictionary = players[pid]
	var actor_name := _display_name(pid)
	var used_label := Rules.item_zh(item)
	var prefix := ""
	if via_adrenaline:
		prefix = "夺来的"
	match item:
		"handsaw":
			sawed = true
			_log("%s 使用%s%s：锯短枪管，下一发实弹将造成 2 点伤害。" % [actor_name, prefix, used_label], "item")
			last_action_summary = "%s 使用了%s%s" % [actor_name, prefix, used_label]
		"magnifier":
			if shells.size() > 0:
				actor.knowledge[0] = shells[0]
			_log("%s 使用%s%s，查看了当前弹膛（结果仅本人可见）。" % [actor_name, prefix, used_label], "item")
			last_action_summary = "%s 使用了%s%s" % [actor_name, prefix, used_label]
		"burner_phone":
			var idx := -1
			if shells.size() > 1:
				idx = rng.randi_range(1, shells.size() - 1)
				actor.knowledge[idx] = shells[idx]
				_log("%s 使用%s%s，窥探了未来某一发子弹（位置与类型仅本人可见）。" % [actor_name, prefix, used_label], "item")
			else:
				_log("%s 使用%s%s，但电话里只有忙音（没有未来子弹可窥探）。" % [actor_name, prefix, used_label], "item")
			last_action_summary = "%s 使用了%s%s" % [actor_name, prefix, used_label]
		"cigarettes":
			var before := int(actor.hp)
			actor.hp = mini(int(actor.hp) + 1, int(actor.max_hp))
			var gained := int(actor.hp) - before
			if gained > 0:
				_log("%s 使用%s%s，恢复 %d 点生命（%d/%d）。" % [actor_name, prefix, used_label, gained, int(actor.hp), int(actor.max_hp)], "item")
			else:
				_log("%s 使用%s%s，但生命已满，没有恢复生命。" % [actor_name, prefix, used_label], "item")
			last_action_summary = "%s 使用了%s%s" % [actor_name, prefix, used_label]
		"beer":
			if shells.size() > 0:
				var top := str(shells[0])
				if top == "live":
					remaining_live = maxi(0, remaining_live - 1)
				else:
					remaining_blank = maxi(0, remaining_blank - 1)
				shells.remove_at(0)
				_shift_knowledge()
				_log("%s 使用%s%s，退出了一枚%s（剩余 %d 实弹 / %d 空包弹）。" % [actor_name, prefix, used_label, Rules.shell_zh(top), remaining_live, remaining_blank], "item")
				last_action_summary = "%s 使用%s退出了一枚%s" % [actor_name, prefix, Rules.shell_zh(top)]
		"inverter":
			if shells.size() > 0:
				var old := str(shells[0])
				var new_shell := "blank" if old == "live" else "live"
				shells[0] = new_shell
				if old == "live":
					remaining_live = maxi(0, remaining_live - 1)
					remaining_blank += 1
				else:
					remaining_blank = maxi(0, remaining_blank - 1)
					remaining_live += 1
				for p in players:
					if p.knowledge.size() > 0 and str(p.knowledge[0]) != "":
						p.knowledge[0] = "blank" if str(p.knowledge[0]) == "live" else "live"
				_log("%s 使用%s%s，当前弹膛的子弹被切换（结果不公开；剩余 %d 实弹 / %d 空包弹）。" % [actor_name, prefix, used_label, remaining_live, remaining_blank], "item")
				last_action_summary = "%s 使用了%s%s" % [actor_name, prefix, used_label]
		"jammer", "handcuffs":
			var target: Dictionary = _get_player(target_id)
			if not target.is_empty() and bool(target.alive) and target_id != pid:
				target.skip_turns = int(target.skip_turns) + 1
				_log("%s 使用%s%s瞄准 %s：%s 将跳过下一次行动回合。" % [actor_name, prefix, used_label, _display_name(target_id), _display_name(target_id)], "item")
				last_action_summary = "%s 对 %s 使用了%s%s" % [actor_name, _display_name(target_id), prefix, used_label]
		"remote":
			turn_direction *= -1
			var dir_zh := "顺时针" if turn_direction == 1 else "逆时针"
			_log("%s 使用%s%s，回合方向反转为%s。" % [actor_name, prefix, used_label, dir_zh], "item")
			last_action_summary = "%s 使用了%s%s，回合方向反转" % [actor_name, prefix, used_label]
		"expired_medicine":
			var success := rng.randf() < 0.5
			if success:
				var before := int(actor.hp)
				actor.hp = mini(int(actor.hp) + 2, int(actor.max_hp))
				_log("%s 使用%s%s：幸运生效，恢复 %d 点生命（%d/%d）。" % [actor_name, prefix, used_label, int(actor.hp) - before, int(actor.hp), int(actor.max_hp)], "item")
				last_action_summary = "%s 使用%s%s成功恢复生命" % [actor_name, prefix, used_label]
			else:
				actor.hp = maxi(0, int(actor.hp) - 1)
				_log("%s 使用%s%s：药物失效，失去 1 点生命（%d/%d）。" % [actor_name, prefix, used_label, int(actor.hp), int(actor.max_hp)], "item")
				last_action_summary = "%s 使用%s%s失效，失去 1 点生命" % [actor_name, prefix, used_label]
				if int(actor.hp) == 0:
					_mark_dead(pid)
		"adrenaline":
			var victim: Dictionary = _get_player(target_id)
			if not victim.is_empty() and bool(victim.alive) and target_id != pid:
				var stolen_idx: int = victim.items.find(steal_item)
				if stolen_idx != -1 and steal_item != "adrenaline":
					victim.items.remove_at(stolen_idx)
					_log("%s 使用%s%s，从 %s 处夺走了%s并立即使用。" % [actor_name, prefix, used_label, _display_name(target_id), Rules.item_zh(steal_item)], "item")
					_perform_item_effect(pid, steal_item, inner_target_id, "", -1, true)


func _mark_dead(pid: int) -> void:
	if pid < 0 or pid >= players.size():
		return
	if not bool(players[pid].alive):
		return
	players[pid].alive = false
	players[pid].skip_turns = 0
	if first_dead_pid == -1:
		first_dead_pid = pid
	_log("%s 倒下了。" % _display_name(pid), "death")


func _resolve_after_possible_death(actor_pid: int) -> void:
	var alive := _alive_count()
	if alive <= 1:
		var winner := -1
		for p in players:
			if bool(p.alive):
				winner = int(p.id)
				break
		_finish_round(winner)
		return


func _apply_shoot(pid: int, target_id: int) -> void:
	_total_shots += 1
	var actor: Dictionary = players[pid]
	var target: Dictionary = players[target_id]
	var top := str(shells[0])
	var dmg := 2 if sawed else 1
	var was_sawed := sawed
	sawed = false
	if top == "live":
		remaining_live = maxi(0, remaining_live - 1)
	else:
		remaining_blank = maxi(0, remaining_blank - 1)
	shells.remove_at(0)
	_shift_knowledge()
	var actor_name := _display_name(pid)
	var target_name := _display_name(target_id)
	if top == "live":
		var before := int(target.hp)
		var real_dmg := mini(dmg, before)
		target.hp = maxi(0, before - dmg)
		damage_dealt[pid] = int(damage_dealt[pid]) + real_dmg
		var saw_text := "（锯短枪管）" if was_sawed else ""
		_log("%s 朝 %s 扣动扳机 —— 实弹%s！造成 %d 点伤害，%s 生命 %d/%d。" % [actor_name, target_name, saw_text, dmg, target_name, int(target.hp), int(target.max_hp)], "shot_live")
		last_action_summary = "%s 朝 %s 开枪：实弹，造成 %d 点伤害" % [actor_name, target_name, dmg]
		if int(target.hp) <= 0:
			kills[pid] = int(kills[pid]) + 1
			_mark_dead(target_id)
	else:
		_log("%s 朝 %s 扣动扳机 —— 空包弹，没有伤害。" % [actor_name, target_name], "shot_blank")
		last_action_summary = "%s 朝 %s 开枪：空包弹" % [actor_name, target_name]
	if _alive_count() <= 1:
		var winner := -1
		for p in players:
			if bool(p.alive):
				winner = int(p.id)
				break
		_finish_round(winner)
		return
	var keep_turn := (target_id == pid and top == "blank" and not shells.is_empty())
	if shells.is_empty():
		var next_pid := _next_alive(pid)
		if next_pid >= 0:
			current_pid = next_pid
			_prepare_load(false)
	elif keep_turn:
		current_pid = pid
	else:
		current_pid = _next_alive(pid)


func _finish_round(winner_pid: int) -> void:
	if round_over:
		return
	round_over = true
	round_winner_id = winner_pid
	_log("━━━ 第 %d 轮结束：%s 存活并赢得本轮 ━━━" % [round_index + 1, _display_name(winner_pid)], "round")
	last_action_summary = "%s 赢得第 %d 轮" % [_display_name(winner_pid), round_index + 1]
	if winner_pid >= 0:
		round_wins[winner_pid] = int(round_wins[winner_pid]) + 1
	if round_index + 1 >= rounds_total:
		_finish_match()


func _finish_match() -> void:
	match_over = true
	var best_wins := -1
	var best_damage := -1
	var winners: Array = []
	for i in range(players.size()):
		var rw := int(round_wins[i])
		if rw > best_wins:
			best_wins = rw
			best_damage = int(damage_dealt[i])
			winners = [i]
		elif rw == best_wins:
			if int(damage_dealt[i]) > best_damage:
				best_damage = int(damage_dealt[i])
				winners = [i]
			elif int(damage_dealt[i]) == best_damage:
				winners.append(i)
	if winners.size() == 1:
		match_winner_id = int(winners[0])
		_log("★★★ 比赛结束：%s 以 %d 个轮胜、%d 点总伤害夺冠！★★★" % [_display_name(match_winner_id), best_wins, best_damage], "match")
	else:
		match_winner_id = -1
		_log("★★★ 比赛结束：轮胜与伤害均相同，%d 名玩家并列第一（平局）。★★★" % winners.size(), "match")


func next_round() -> bool:
	if match_over or not round_over:
		return false
	if round_index + 1 >= rounds_total:
		return false
	round_index += 1
	_start_round()
	return true


func get_view_for(pid: int) -> Dictionary:
	var p: Dictionary = players[pid] if pid >= 0 and pid < players.size() else {}
	var pub_players: Array = []
	for other in players:
		var arr: Array = []
		for it in other.items:
			arr.append(str(it))
		pub_players.append({
			"id": int(other.id),
			"name": str(other.name),
			"kind": str(other.kind),
			"hp": int(other.hp),
			"max_hp": int(other.max_hp),
			"alive": bool(other.alive),
			"items": arr,
			"skip_turns": int(other.skip_turns),
			"round_wins": int(round_wins[int(other.id)]),
			"total_damage_dealt": int(damage_dealt[int(other.id)])
		})
	var chamber: Array = []
	if not p.is_empty():
		var eff := private_effective_array(pid)
		for i in range(eff.size()):
			chamber.append({"position": i + 1, "shell": str(eff[i])})
	var recent_events: Array = []
	for entry in log_entries:
		if entry.kind == "say":
			continue
		recent_events.append(str(entry.text))
	if recent_events.size() > 14:
		recent_events = recent_events.slice(recent_events.size() - 14, recent_events.size())
	var prob_live := 0.0
	if shells.size() > 0:
		prob_live = float(remaining_live) / float(shells.size())
	var legal: Array = legal_actions_for(pid)
	var active_name := _display_name(current_pid)
	return {
		"game": "Buckshot Roulette AI Arena",
		"round": {
			"current_round": round_index + 1,
			"total_rounds": rounds_total,
			"current_round_winner_id": round_winner_id if round_over else null,
			"first_dead_player_id": first_dead_pid
		},
		"turn": {
			"active_player_id": current_pid,
			"active_player_name": active_name,
			"direction": "CW" if turn_direction == 1 else "CCW",
			"load_number": load_index,
			"loads_per_round": loads_per_round,
			"sawed_barrel": sawed
		},
		"self": {
			"id": pid,
			"name": str(p.get("name", "")),
			"kind": str(p.get("kind", "")),
			"hp": int(p.get("hp", 0)),
			"max_hp": int(p.get("max_hp", 0)),
			"alive": bool(p.get("alive", false)),
			"items": p.get("items", []).duplicate(),
			"skip_turns": int(p.get("skip_turns", 0)),
			"private_knowledge": {
				"chamber": chamber,
				"effective_current_shell": _effective_current(pid),
				"note": "chamber 只包含你已揭示或可按公开数量推出的信息；unknown 表示确实未知。"
			}
		},
		"players": pub_players,
		"shells": {
			"remaining_in_load": shells.size(),
			"remaining_live": remaining_live,
			"remaining_blank": remaining_blank,
			"probability_next_live": snapped(prob_live, 0.001),
			"order_is_hidden": true
		},
		"last_events": recent_events,
		"legal_actions": legal,
		"note": "你看不到画面。此 JSON 是程序提供的权威战局视图；请只从 legal_actions 中选择动作。"
	}


func get_scoreboard() -> Array:
	var out: Array = []
	for p in players:
		out.append({
			"id": int(p.id), "name": str(p.name), "kind": str(p.kind),
			"hp": int(p.hp), "max_hp": int(p.max_hp), "alive": bool(p.alive),
			"round_wins": int(round_wins[int(p.id)]),
			"damage": int(damage_dealt[int(p.id)]),
			"kills": int(kills[int(p.id)])
		})
	return out
