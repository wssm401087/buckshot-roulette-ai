extends RefCounted
## 对局日志只保存在当前进程内存中：不写文件、不上传网络，程序退出自动释放。
## 只保留本次运行最近的若干局，防止长时间挂机占内存。

const MAX_MATCHES := 6

const ITEM_NAMES_ZH := {
	"handsaw": "手锯", "magnifier": "放大镜", "jammer": "干扰器",
	"cigarettes": "香烟", "beer": "啤酒", "burner_phone": "燃烧手机",
	"expired_medicine": "过期药", "adrenaline": "肾上腺素",
	"inverter": "逆变器", "remote": "指示器遥控器"
}
const ID_TO_NAME := {
	1: "handsaw", 2: "magnifier", 3: "jammer", 4: "cigarettes",
	5: "beer", 6: "burner_phone", 7: "expired_medicine", 8: "adrenaline",
	9: "inverter", 10: "remote"
}

static var matches: Array = []
static var current: Dictionary = {}
static var _llm_seq := 0


static func clear_all() -> void:
	matches.clear()
	current = {}
	_llm_seq = 0


static func _now_text() -> String:
	return Time.get_datetime_string_from_system(false, true)


static func begin_match(meta: Dictionary = {}) -> Dictionary:
	if not current.is_empty() and not bool(current.get("finished", false)):
		finish_match("已开始新对局")
	_llm_seq = 0
	current = {
		"id": matches.size() + 1,
		"started_at": _now_text(),
		"ended_at": "",
		"finished": false,
		"finish_reason": "",
		"mode": str(meta.get("mode", "")),
		"rounds_total": int(meta.get("rounds", 1)),
		"participants": {},
		"rounds": [],
		"llm_calls": [],
		"last_round": 0
	}
	matches.append(current)
	while matches.size() > MAX_MATCHES:
		matches.pop_front()
	return current


static func finish_match(reason: String = "对局结束") -> void:
	if current.is_empty() or bool(current.get("finished", false)):
		return
	current["finished"] = true
	current["ended_at"] = _now_text()
	current["finish_reason"] = reason


static func register_player(sock: int, pname: String, kind: String, model: String = "", protocol: String = "") -> void:
	if current.is_empty():
		return
	var role := "human" if kind == "human" else ("llm" if kind == "llm" else "builtin")
	current.participants[str(sock)] = {
		"socket": sock, "name": pname, "kind": role,
		"model": model, "protocol": protocol
	}


static func player_entry(sock: int) -> Dictionary:
	if current.is_empty():
		return {}
	var key := str(sock)
	if current.participants.has(key):
		return current.participants[key]
	return {"socket": sock, "name": "座位 %d" % sock, "kind": "unknown", "model": "", "protocol": ""}


static func player_name(sock: int) -> String:
	return str(player_entry(sock).get("name", "座位 %d" % sock))


static func role_text(kind: String, model: String = "") -> String:
	match kind:
		"human":
			return "真人玩家"
		"llm":
			return "AI 模型" + ((" · " + model) if model != "" else "")
		"builtin":
			return "系统 AI（内置策略）"
		_:
			return "未知席位"


static func _ensure_round(round_no: int) -> Dictionary:
	if current.is_empty():
		return {}
	if round_no <= 0:
		round_no = maxi(1, int(current.get("last_round", 1)))
	current["last_round"] = round_no
	var rounds: Array = current.rounds
	for r in rounds:
		if int(r.get("number", 0)) == round_no:
			return r
	var entry := {"number": round_no, "winner_socket": -1, "winner_name": "", "turns": [], "started_at": _now_text()}
	rounds.append(entry)
	rounds.sort_custom(func(a, b): return int(a.number) < int(b.number))
	return entry


static func note_round_start(round_no: int) -> void:
	if current.is_empty():
		return
	_ensure_round(round_no)


static func note_round_end(round_no: int, winner_socket: int) -> void:
	if current.is_empty():
		return
	var r := _ensure_round(round_no)
	if int(r.get("winner_socket", -1)) >= 0:
		return
	r["winner_socket"] = winner_socket
	r["winner_name"] = player_name(winner_socket)
	r["ended_at"] = _now_text()


static func ensure_turn(sock: int, round_no: int = -1) -> Dictionary:
	if current.is_empty():
		return {}
	if round_no <= 0:
		round_no = maxi(1, int(current.get("last_round", 1)))
	var r := _ensure_round(round_no)
	var turns: Array = r.turns
	if not turns.is_empty():
		var last: Dictionary = turns[turns.size() - 1]
		if int(last.get("actor", -1)) == sock:
			return last
	var pe := player_entry(sock)
	var turn := {
		"index": turns.size() + 1,
		"actor": sock,
		"actor_name": str(pe.get("name", "座位 %d" % sock)),
		"kind": str(pe.get("kind", "unknown")),
		"model": str(pe.get("model", "")),
		"protocol": str(pe.get("protocol", "")),
		"actions": [],
		"llm_call_ids": []
	}
	turns.append(turn)
	return turn


static func _append_action(sock: int, round_no: int, action: Dictionary) -> void:
	if current.is_empty():
		return
	var turn := ensure_turn(sock, round_no)
	if turn.is_empty():
		return
	var actions: Array = turn.actions
	actions.append(action)


static func note_item_use(sock: int, item_id: int, stealing: bool, round_no: int) -> void:
	if current.is_empty():
		return
	var en := str(ID_TO_NAME.get(item_id, ""))
	var zh := str(ITEM_NAMES_ZH.get(en, en if en != "" else ("道具 #%d" % item_id)))
	var text := ("夺取并立即使用：" if stealing else "使用道具：") + zh + ("（%s）" % en if en != "" else "")
	_append_action(sock, round_no, {"type": "item", "item_id": item_id, "item": en, "text": text, "stealing": stealing})


static func note_item_secondary(sock: int, item_id: int, target_socket: int, round_no: int) -> void:
	if current.is_empty():
		return
	var target_name := player_name(target_socket)
	var action := {"type": "item_target", "item_id": item_id, "target": target_socket, "text": ""}
	if item_id == 3:
		action["text"] = "干扰器指定目标：%s（座位 %d）" % [target_name, target_socket]
	elif item_id == 8:
		action["text"] = "肾上腺素夺取目标：%s（座位 %d）" % [target_name, target_socket]
	else:
		action["text"] = "道具二次目标：%s（座位 %d）" % [target_name, target_socket]
	# 尽量作为上一条使用道具动作的补充说明，避免视觉上拆成两个动作。
	var turn := ensure_turn(sock, round_no)
	var actions: Array = turn.get("actions", [])
	if not actions.is_empty():
		var last: Dictionary = actions[actions.size() - 1]
		if str(last.get("type", "")) == "item":
			last["target"] = target_socket
			last["target_name"] = target_name
			last["detail"] = action["text"]
			return
	_append_action(sock, round_no, action)


static func note_shoot(shooter: int, target: int, shell: String, damage: int, sawed: bool, round_no: int) -> void:
	if current.is_empty():
		return
	var target_name := player_name(target)
	var shell_zh := "实弹" if shell == "live" else "空包弹"
	var self_shot := shooter == target
	var text := ""
	if self_shot:
		text = "开枪 → 自己（%s）：" % target_name
	else:
		text = "开枪 → %s：" % target_name
	text += shell_zh
	if shell == "live":
		text += "，造成 %d 点伤害%s" % [damage, "（锯短枪管）" if sawed else ""]
	else:
		text += "，无伤害"
	_append_action(shooter, round_no, {
		"type": "shoot", "target": target, "target_name": target_name,
		"shell": shell, "damage": damage, "sawed": sawed, "text": text
	})


static func add_llm_call(entry: Dictionary) -> int:
	if current.is_empty():
		return 0
	_llm_seq += 1
	entry["id"] = _llm_seq
	current.llm_calls.append(entry)
	var sock := int(entry.get("actor", -1))
	var round_no := int(entry.get("round", 1))
	if sock >= 0:
		var turn := ensure_turn(sock, round_no)
		var ids: Array = turn.get("llm_call_ids", [])
		ids.append(_llm_seq)
		turn["llm_call_ids"] = ids
	return _llm_seq


static func mark_llm_outcome(call_id: int, patch: Dictionary) -> void:
	if current.is_empty() or call_id <= 0:
		return
	for c in current.llm_calls:
		if int(c.get("id", -1)) == call_id:
			for k in patch.keys():
				c[k] = patch[k]
			return


static func latest_match() -> Dictionary:
	if not current.is_empty():
		return current
	if not matches.is_empty():
		return matches[matches.size() - 1]
	return {}
