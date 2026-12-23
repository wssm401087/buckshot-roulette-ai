extends RefCounted
## 内置策略 AI：只读取与 LLM 相同的、按信息权限裁剪后的战局视图。
## 思路沿用原版 DealerIntelligence 的确定弹膛/推断/道具优先级，并扩展到 2-4 人。

const Rules = preload("res://ai/ai_rules.gd")


static func choose(view: Dictionary, rng: RandomNumberGenerator = null) -> Dictionary:
	if rng == null:
		rng = RandomNumberGenerator.new()
		rng.randomize()
	var legal: Array = view.get("legal_actions", [])
	if legal.is_empty():
		return {}
	var self_data: Dictionary = view.get("self", {})
	var pid := int(self_data.get("id", -1))
	var hp := int(self_data.get("hp", 0))
	var max_hp := int(self_data.get("max_hp", 0))
	var items: Array = self_data.get("items", [])
	var shells: Dictionary = view.get("shells", {})
	var rem_total := int(shells.get("remaining_in_load", 0))
	var rem_live := int(shells.get("remaining_live", 0))
	var rem_blank := int(shells.get("remaining_blank", 0))
	var p_live := float(shells.get("probability_next_live", 0.5))
	var turn: Dictionary = view.get("turn", {})
	var sawed := bool(turn.get("sawed_barrel", false))
	var direction := 1 if str(turn.get("direction", "CW")) == "CW" else -1
	var players: Array = view.get("players", [])
	var opponents: Array = []
	for p in players:
		if bool(p.get("alive", false)) and int(p.get("id", -1)) != pid:
			opponents.append(p)
	if opponents.is_empty():
		for a in legal:
			if a.get("action", "") == "shoot":
				return _with_say(a, "只剩我了……")
	var eff_cur := str(self_data.get("private_knowledge", {}).get("effective_current_shell", "unknown"))
	var future_known := _has_future_known(self_data)

	# 1) 先处理确定的恢复道具。
	if hp < max_hp:
		var cig := _find_legal(legal, "use_item", "cigarettes")
		if not cig.is_empty():
			return _with_say(cig, "先来支烟，稳定一下状态。")
		if hp > 1:
			var med := _find_legal(legal, "use_item", "expired_medicine")
			if not med.is_empty():
				return _with_say(med, "赌一把过期药——总比等死强。")

	# 2) 已确定当前为空包弹：把它变成实弹，或安全地朝自己开枪换取连续行动。
	if eff_cur == "blank":
		if rem_live > 0:
			var inv_blank := _find_legal(legal, "use_item", "inverter")
			if not inv_blank.is_empty():
				return _with_say(inv_blank, "空包弹？反过来就是实弹了。")
		var self_blank := _find_shoot_action(legal, pid)
		if not self_blank.is_empty():
			return _with_say(self_blank, "空包弹，朝自己开枪还能继续行动。")

	# 3) 已确定当前为实弹：先强化/控制，再挑最值得打的目标。
	if eff_cur == "live":
		var dmg := 2 if sawed else 1
		if not sawed:
			var saw := _find_legal(legal, "use_item", "handsaw")
			if not saw.is_empty():
				return _with_say(saw, "实弹配锯短的枪管，正好。")
		var stun_live := _pick_stun(legal, players, pid)
		if not stun_live.is_empty():
			return _with_say(stun_live, "先让最危险的那位安静一轮。")
		var remote_live := _pick_remote(legal, players, pid, direction)
		if not remote_live.is_empty():
			return _with_say(remote_live, "换个方向，让威胁更大的人先面对我。")
		var target_live := _pick_shoot_target(legal, players, pid, dmg, rng, false)
		if not target_live.is_empty():
			return _with_say(target_live, "这一发是实弹——只能请你接下了。")

	# 4) 当前未知：先用信息道具，再做概率决策。
	var mag := _find_legal(legal, "use_item", "magnifier")
	if not mag.is_empty():
		return _with_say(mag, "先看清膛里是什么，再决定打谁。")
	if not future_known:
		var phone := _find_legal(legal, "use_item", "burner_phone")
		if not phone.is_empty() and rem_total > 1:
			return _with_say(phone, "让我听听，下一发藏在哪里。")

	var adr := _pick_adrenaline(legal, players, pid, hp, max_hp, p_live, rng)
	if not adr.is_empty():
		return _with_say(adr, "你的道具，现在归我用了。")

	var stun_unknown := _pick_stun(legal, players, pid)
	if not stun_unknown.is_empty():
		return _with_say(stun_unknown, "先限制行动，再慢慢算这一枪。")

	var remote_unknown := _pick_remote(legal, players, pid, direction)
	if not remote_unknown.is_empty():
		return _with_say(remote_unknown, "调整一下行动顺序。")

	# 高风险未知弹膛：用啤酒安全排掉，但若已可确定是实弹则直接打对手。
	if p_live > 0.55 and p_live < 0.999 and rem_total > 1:
		var beer := _find_legal(legal, "use_item", "beer")
		if not beer.is_empty():
			return _with_say(beer, "这一发赌不得，先退掉它。")

	# 实弹概率偏高且还有后续子弹时，先锯短枪管。
	if p_live >= 0.6 and rem_total > 1 and not sawed:
		var saw_unknown := _find_legal(legal, "use_item", "handsaw")
		if not saw_unknown.is_empty():
			return _with_say(saw_unknown, "值得为这一发加点伤害。")

	# 最后的选择：低实弹概率时朝自己开枪争取连动；否则打血最少的对手。
	var self_threshold := 0.42 if hp <= 1 else 0.5
	if p_live < self_threshold:
		var self_shot := _find_shoot_action(legal, pid)
		if not self_shot.is_empty():
			return _with_say(self_shot, "空包弹的概率更大，朝自己开枪。")
	var target_unknown := _pick_shoot_target(legal, players, pid, 2 if sawed else 1, rng, true)
	if not target_unknown.is_empty():
		return _with_say(target_unknown, "这一发值得打向对手。")
	# 保底：任选一个合法动作。
	return _with_say(legal[0], "按合法动作行事。")


static func _has_future_known(self_data: Dictionary) -> bool:
	var chamber: Array = self_data.get("private_knowledge", {}).get("chamber", [])
	for i in range(1, chamber.size()):
		if str(chamber[i].get("shell", "unknown")) != "unknown":
			return true
	return false


static func _find_legal(legal: Array, action: String, item: String = "", target_id: int = -999, steal_item: String = "", inner_target_id: int = -999) -> Dictionary:
	for a in legal:
		if str(a.get("action", "")) != action:
			continue
		if item != "" and str(a.get("item", "")) != item:
			continue
		if item == "" and str(a.get("item", "")) != "":
			continue
		if target_id != -999 and int(a.get("target_id", -999)) != target_id:
			continue
		if target_id == -999 and int(a.get("target_id", -999)) != -999:
			continue
		if steal_item != "" and str(a.get("steal_item", "")) != steal_item:
			continue
		if inner_target_id != -999 and int(a.get("inner_target_id", -999)) != inner_target_id:
			continue
		return a
	return {}


static func _find_shoot_action(legal: Array, target_id: int) -> Dictionary:
	return _find_legal(legal, "shoot", "", target_id)


static func _players_by_id(players: Array) -> Dictionary:
	var out: Dictionary = {}
	for p in players:
		out[int(p.get("id", -1))] = p
	return out


static func _pick_shoot_target(legal: Array, players: Array, pid: int, dmg: int, rng: RandomNumberGenerator, allow_self_fallback: bool) -> Dictionary:
	var by_id := _players_by_id(players)
	var candidates: Array = []
	var killable: Array = []
	for a in legal:
		if str(a.get("action", "")) != "shoot":
			continue
		var tid := int(a.get("target_id", -1))
		if tid == pid:
			continue
		var target: Dictionary = by_id.get(tid, {})
		if target.is_empty() or not bool(target.get("alive", false)):
			continue
		candidates.append({"action": a, "hp": int(target.get("hp", 0)), "items": target.get("items", []).size(), "id": tid})
		if int(target.get("hp", 0)) <= dmg:
			killable.append({"action": a, "hp": int(target.get("hp", 0)), "items": target.get("items", []).size(), "id": tid})
	var pool: Array = killable if not killable.is_empty() else candidates
	if pool.is_empty():
		if allow_self_fallback:
			return _find_shoot_action(legal, pid)
		return {}
	# 血量最低优先；同血量时优先道具更多者（消除资源）；仍相同则随机。
	var best_hp := 999999
	for c in pool:
		best_hp = mini(best_hp, int(c.hp))
	var tied: Array = []
	for c in pool:
		if int(c.hp) == best_hp:
			tied.append(c)
	# 在 tied 中优先道具多者；如果都为空，随机。
	var max_items := -1
	for c in tied:
		max_items = maxi(max_items, int(c.items))
	var top: Array = []
	for c in tied:
		if int(c.items) == max_items:
			top.append(c)
	return top[rng.randi_range(0, top.size() - 1)].action


static func _pick_stun(legal: Array, players: Array, pid: int) -> Dictionary:
	var by_id := _players_by_id(players)
	# 先干扰器后手铐，目标是尚未被跳过且生命最高的对手。
	for item in ["jammer", "handcuffs"]:
		var best: Dictionary = {}
		var best_score := -1
		for a in legal:
			if str(a.get("action", "")) != "use_item" or str(a.get("item", "")) != item:
				continue
			var tid := int(a.get("target_id", -1))
			if tid == pid:
				continue
			var t: Dictionary = by_id.get(tid, {})
			if t.is_empty() or not bool(t.get("alive", false)):
				continue
			if int(t.get("skip_turns", 0)) > 0:
				continue
			# 优先血量高且道具多的对手；跳过已经残血且不致命的对手收益低。
			var score: int = int(t.get("hp", 0)) * 10 + int(t.get("items", []).size())
			if score > best_score:
				best_score = score
				best = a
		if not best.is_empty():
			return best
	return {}


static func _pick_remote(legal: Array, players: Array, pid: int, direction: int) -> Dictionary:
	if players.size() < 3:
		return {}
	var alive: Array = []
	for p in players:
		if bool(p.get("alive", false)):
			alive.append(p)
	if alive.size() < 3:
		return {}
	var idx := -1
	for i in range(alive.size()):
		if int(alive[i].id) == pid:
			idx = i
			break
	if idx == -1:
		return {}
	var n := alive.size()
	var next_p: Dictionary = alive[posmod(idx + direction, n)]
	var prev_p: Dictionary = alive[posmod(idx - direction, n)]
	var next_score := int(next_p.hp) * 20 + int(next_p.items.size()) * 3 + int(next_p.round_wins) * 2
	var prev_score := int(prev_p.hp) * 20 + int(prev_p.items.size()) * 3 + int(prev_p.round_wins) * 2
	if next_score > prev_score:
		return _find_legal(legal, "use_item", "remote")
	return {}


static func _pick_adrenaline(legal: Array, players: Array, pid: int, hp: int, max_hp: int, p_live: float, rng: RandomNumberGenerator) -> Dictionary:
	var by_id := _players_by_id(players)
	var scored: Array = []
	for a in legal:
		if str(a.get("action", "")) != "use_item" or str(a.get("item", "")) != "adrenaline":
			continue
		var tid := int(a.get("target_id", -1))
		var victim: Dictionary = by_id.get(tid, {})
		if victim.is_empty():
			continue
		var stolen := str(a.get("steal_item", ""))
		var score := 10
		match stolen:
			"cigarettes":
				score = 92 if hp < max_hp else 12
			"magnifier":
				score = 82
			"inverter":
				score = 74
			"jammer", "handcuffs":
				score = 66
				var inner := int(a.get("inner_target_id", -1))
				var it: Dictionary = by_id.get(inner, {})
				if not it.is_empty():
					score += int(it.get("hp", 0))
			"handsaw":
				score = 58 if p_live >= 0.5 else 30
			"beer":
				score = 46
			"burner_phone":
				score = 38
			"expired_medicine":
				score = 4
			"remote":
				score = 18
		scored.append({"action": a, "score": score})
	if scored.is_empty():
		return {}
	var best := -999
	for s in scored:
		best = maxi(best, int(s.score))
	var top: Array = []
	for s in scored:
		if int(s.score) == best:
			top.append(s)
	return top[rng.randi_range(0, top.size() - 1)].action


static func _with_say(action: Dictionary, text: String) -> Dictionary:
	var out: Dictionary = action.duplicate()
	out["say"] = text
	return out
