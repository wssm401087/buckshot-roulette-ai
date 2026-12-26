extends Node
## 在原版多人 3D 场景（mp_main.tscn）中驱动 CPU 玩家。
## 只调用原版交互请求 / 包管道，因此使用的是原版角色模型、第一/第三人称动画、道具模型与相机。

const BuiltinAI = preload("res://ai/ai_builtin.gd")
const LLMProvider = preload("res://ai/ai_provider.gd")
const Rules = preload("res://ai/ai_rules.gd")
const LogStore = preload("res://ai/ai_log_store.gd")

const ID_TO_NAME := {
	1: "handsaw", 2: "magnifier", 3: "jammer", 4: "cigarettes",
	5: "beer", 6: "burner_phone", 7: "expired_medicine", 8: "adrenaline",
	9: "inverter", 10: "remote"
}
const NAME_TO_ID := {
	"handsaw": 1, "magnifier": 2, "jammer": 3, "cigarettes": 4,
	"beer": 5, "burner_phone": 6, "expired_medicine": 7, "adrenaline": 8,
	"inverter": 9, "remote": 10
}

var handler
var packets
var intermediary
var game_state
var round_manager
var provider

var initialized := false
var stats: Dictionary = {}
var last_shells: Array = []
var last_round_index := -999
var logged_round_index := -999
var recent_events: Array = []
var busy: Dictionary = {}
var next_think_at := 0
var ai_speed := 1.0
var ai_config_by_socket: Dictionary = {}
var round_count := 3
var debug_status := false
var last_debug_status_ms := 0


func _ready() -> void:
	handler = get_parent()
	provider = LLMProvider.new()
	provider.name = "LocalAIProvider"
	add_child(provider)
	debug_status = "--ai-debug-status" in OS.get_cmdline_user_args()
	var room: Dictionary = GlobalVariables.ai_room_config
	if room.has("speed"):
		ai_speed = clampf(float(room.speed), 0.25, 3.0)
	round_count = int(room.get("rounds", 3))
	for entry in room.get("players", []):
		ai_config_by_socket[int(entry.get("socket", 0))] = entry
	if LogStore.current.is_empty():
		LogStore.begin_match({"mode": str(room.get("mode", "")), "rounds": round_count})
	call_deferred("_try_init")


func _exit_tree() -> void:
	if provider != null and is_instance_valid(provider):
		provider.cancel_all()


func _try_init() -> void:
	if initialized:
		return
	if handler.intermediary == null:
		await get_tree().process_frame
		_try_init()
		return
	intermediary = handler.intermediary
	packets = handler.packets
	round_manager = handler.round
	game_state = intermediary.game_state
	if game_state == null:
		await get_tree().process_frame
		_try_init()
		return
	if handler.instance_property_array.size() < 2 or handler.instance_property_array.size() < int(GlobalVariables.ai_room_config.get("players", []).size()):
		await get_tree().process_frame
		_try_init()
		return
	for p in handler.instance_property_array:
		if p.intermediary == null:
			await get_tree().process_frame
			_try_init()
			return
	stats.clear()
	for p in handler.instance_property_array:
		stats[int(p.socket_number)] = {"knowledge": [], "grab_ready": 0}
		var sock := int(p.socket_number)
		var entry: Dictionary = ai_config_by_socket.get(sock, {})
		var kind := str(entry.get("kind", "builtin"))
		if not bool(p.cpu_enabled):
			kind = "human"
		var cfg: Dictionary = entry.get("provider", {})
		var proto := "anthropic" if str(cfg.get("protocol", "openai")) == "anthropic" else "openai"
		LogStore.register_player(sock, str(p.user_name), kind, str(cfg.get("model", "")), proto)
		if bool(p.cpu_enabled):
			# CPU 控制的活跃席位也只由 AI 操作，关闭原版鼠标/键盘交互权限。
			p.permissions.SetMainPermission(false)
			p.permissions.SetMajorPermission(false)
		# 在 3D 角色头顶显示可自定义的完整名字。
		if p.state_manager != null and p.state_manager.nametag != null:
			p.state_manager.nametag.text = str(p.user_name)
	initialized = true
	print("[LocalAI] 管理器就绪，%d 个席位，其中 CPU=%d" % [handler.instance_property_array.size(), _cpu_count()])


func _cpu_count() -> int:
	var c := 0
	for p in handler.instance_property_array:
		if bool(p.cpu_enabled):
			c += 1
	return c


func _now_ms() -> int:
	return Time.get_ticks_msec()


func _sleep_ai(base_ms: int) -> int:
	return int(float(base_ms) * maxf(ai_speed, 0.25))


func _props_sorted() -> Array:
	var arr: Array = handler.instance_property_array.duplicate()
	arr.sort_custom(func(a, b): return int(a.socket_number) < int(b.socket_number))
	return arr


func _get_prop(sock: int):
	for p in handler.instance_property_array:
		if int(p.socket_number) == sock:
			return p
	return null


func _get_active_prop():
	var sock: int = int(game_state.MAIN_active_current_turn_socket)
	return _get_prop(sock)


func _item_ids(p) -> Array:
	var arr: Array = []
	for slot in range(p.user_inventory.size()):
		var d: Dictionary = p.user_inventory[slot]
		if d != null and d != {}:
			arr.append(int(d.get("item_id", 0)))
	return arr


func _item_names(p) -> Array:
	var out: Array = []
	for id in _item_ids(p):
		if ID_TO_NAME.has(int(id)):
			out.append(str(ID_TO_NAME[int(id)]))
	return out


func _find_slot_by_id(p, item_id: int) -> int:
	for slot in range(p.user_inventory.size()):
		var d: Dictionary = p.user_inventory[slot]
		if d != null and d != {} and int(d.get("item_id", 0)) == item_id:
			return slot
	return -1


func _item_object(p, slot: int):
	var arr: Array = p.user_inventory_instance_array
	if slot >= 0 and slot < arr.size() and arr[slot] != null and is_instance_valid(arr[slot]):
		return arr[slot]
	if game_state != null:
		var slot_dict = game_state.MAIN_inventory_by_socket[int(p.socket_number)][slot]
		if slot_dict is Dictionary and slot_dict != {}:
			return slot_dict.get("item_instance", null)
	return null


func _round_key() -> int:
	return int(game_state.MAIN_active_round_index)


func _sync_knowledge() -> void:
	if game_state == null or game_state.MAIN_active_sequence_dict == null or not game_state.MAIN_active_sequence_dict.has("sequence_in_shotgun"):
		return
	var actual: Array = game_state.MAIN_active_sequence_dict.sequence_in_shotgun
	if not (actual is Array):
		return
	var rk := _round_key()
	if rk != logged_round_index:
		logged_round_index = rk
		LogStore.note_round_start(rk + 1)
	var reset_all := false
	if stats.is_empty():
		return
	if rk != last_round_index or actual.is_empty() and last_shells.is_empty() == false:
		reset_all = true
		last_round_index = rk
		last_shells = []
	# last_shells 为空且 actual 新装入：保持各席位 knowledge 的清空/重建
	if last_shells.is_empty():
		for p in handler.instance_property_array:
			if stats.has(int(p.socket_number)):
				stats[int(p.socket_number)].knowledge = []
	elif actual.is_empty():
		reset_all = true
	elif actual.size() == last_shells.size() - 1:
		# 射出一发 / 啤酒退出：所有知识左移。
		for s in stats.keys():
			var k: Array = stats[s].knowledge
			if k.size() > 0:
				k.pop_front()
			if k.size() > actual.size():
				k.resize(actual.size())
	elif actual.size() == last_shells.size() and actual.size() > 0:
		var same_tail := true
		for i in range(1, actual.size()):
			if str(actual[i]) != str(last_shells[i]):
				same_tail = false
				break
		if not same_tail:
			reset_all = true
		elif str(actual[0]) != str(last_shells[0]):
			# 逆变器切换当前子弹：已知当前子弹的人同步翻转。
			for s in stats.keys():
				var k2: Array = stats[s].knowledge
				if k2.size() > 0 and str(k2[0]) != "":
					k2[0] = "blank" if str(k2[0]) == "live" else "live"
	else:
		reset_all = true
	for p in handler.instance_property_array:
		var sock := int(p.socket_number)
		if not stats.has(sock):
			stats[sock] = {"knowledge": [], "grab_ready": 0}
		var k3: Array = stats[sock].knowledge
		if reset_all or k3.size() != actual.size():
			k3.clear()
			for i in range(actual.size()):
				k3.append("")
		stats[sock].knowledge = k3
	last_shells = actual.duplicate()


func _effective_knowledge(p) -> Array:
	var actual: Array = game_state.MAIN_active_sequence_dict.sequence_in_shotgun
	var sock := int(p.socket_number)
	var k: Array = []
	if stats.has(sock):
		k = stats[sock].knowledge.duplicate()
	if k.size() != actual.size():
		k.clear()
		for i in range(actual.size()):
			k.append("")
	var rem_live := 0
	var rem_blank := 0
	for s in actual:
		if str(s) == "live":
			rem_live += 1
		else:
			rem_blank += 1
	var known_live := 0
	var known_blank := 0
	for v in k:
		if str(v) == "live":
			known_live += 1
		elif str(v) == "blank":
			known_blank += 1
	var unseen_live := rem_live - known_live
	var unseen_blank := rem_blank - known_blank
	for i in range(k.size()):
		if str(k[i]) == "" or str(k[i]) == "unknown":
			if unseen_live <= 0 and unseen_blank > 0:
				k[i] = "blank"
			elif unseen_blank <= 0 and unseen_live > 0:
				k[i] = "live"
			else:
				k[i] = "unknown"
	return k


func _record_event(text: String) -> void:
	recent_events.append(text)
	if recent_events.size() > 12:
		recent_events.pop_front()


func _legal_actions_for(p) -> Array:
	var actions: Array = []
	if p == null or not bool(p.has_turn) or int(game_state.MAIN_active_current_turn_socket) != int(p.socket_number):
		return actions
	var props := _props_sorted()
	var sock := int(p.socket_number)
	var counts: Dictionary = {}
	for id in _item_ids(p):
		counts[int(id)] = int(counts.get(int(id), 0)) + 1
	for item_id in [1, 2, 3, 4, 5, 6, 8, 9, 10]:
		if int(counts.get(item_id, 0)) <= 0:
			continue
		var item_name: String = ID_TO_NAME[item_id]
		match item_name:
			"handsaw":
				if not bool(game_state.MAIN_barrel_sawed_off):
					actions.append({"action": "use_item", "item": "handsaw"})
			"jammer":
				for q in props:
					if int(q.socket_number) != sock and int(q.health_current) > 0 and not bool(q.is_jammed):
						actions.append({"action": "use_item", "item": "jammer", "target_id": int(q.socket_number)})
			"adrenaline":
				for q in props:
					if int(q.socket_number) == sock or int(q.health_current) <= 0:
						continue
					var seen: Dictionary = {}
					for stolen_id in _item_ids(q):
						if int(stolen_id) == 8 or bool(seen.get(int(stolen_id), false)):
							continue
						seen[int(stolen_id)] = true
						var stolen_name: String = ID_TO_NAME.get(int(stolen_id), "")
						if stolen_name == "":
							continue
						if stolen_name == "jammer":
							for inner in props:
								if int(inner.socket_number) != sock and int(inner.health_current) > 0 and not bool(inner.is_jammed):
									actions.append({"action": "use_item", "item": "adrenaline", "target_id": int(q.socket_number), "steal_item": stolen_name, "inner_target_id": int(inner.socket_number)})
						else:
							actions.append({"action": "use_item", "item": "adrenaline", "target_id": int(q.socket_number), "steal_item": stolen_name})
			_:
				actions.append({"action": "use_item", "item": item_name})
	for q in props:
		if int(q.health_current) > 0:
			actions.append({"action": "shoot", "target_id": int(q.socket_number)})
	return actions


func _build_view(p) -> Dictionary:
	var props := _props_sorted()
	var sock := int(p.socket_number)
	var actual: Array = game_state.MAIN_active_sequence_dict.sequence_in_shotgun
	var rem_live := 0
	var rem_blank := 0
	for s in actual:
		if str(s) == "live":
			rem_live += 1
		else:
			rem_blank += 1
	var eff := _effective_knowledge(p)
	var chamber: Array = []
	for i in range(eff.size()):
		chamber.append({"position": i + 1, "shell": str(eff[i])})
	var pub_players: Array = []
	for q in props:
		var qsock := int(q.socket_number)
		pub_players.append({
			"id": qsock,
			"name": str(q.user_name),
			"kind": "human" if not bool(q.cpu_enabled) else str(ai_config_by_socket.get(qsock, {}).get("kind", "builtin")),
			"hp": int(q.health_current),
			"max_hp": int(q.health_on_round_start),
			"alive": int(q.health_current) > 0,
			"items": _item_names(q),
			"skip_turns": 1 if bool(q.is_jammed) else 0,
			"round_wins": int(q.stat_amount_of_cash_earned / 70000),
			"total_damage_dealt": int(q.stat_damage_dealt)
		})
	var prob_live := 0.0
	if actual.size() > 0:
		prob_live = float(rem_live) / float(actual.size())
	return {
		"game": "Buckshot Roulette AI Arena",
		"round": {
			"current_round": int(game_state.MAIN_active_round_index) + 1,
			"total_rounds": round_count,
			"current_round_winner_id": null,
			"first_dead_player_id": int(game_state.MAIN_active_first_socket_to_die)
		},
		"turn": {
			"active_player_id": int(game_state.MAIN_active_current_turn_socket),
			"active_player_name": str(p.user_name),
			"direction": "CW" if str(game_state.MAIN_active_turn_order) == "CW" else "CCW",
			"load_number": int(game_state.MAIN_active_sequence_index_to_pull) + 1,
			"loads_per_round": 4,
			"sawed_barrel": bool(game_state.MAIN_barrel_sawed_off)
		},
		"self": {
			"id": sock,
			"name": str(p.user_name),
			"kind": str(ai_config_by_socket.get(sock, {}).get("kind", "builtin")),
			"hp": int(p.health_current),
			"max_hp": int(p.health_on_round_start),
			"alive": int(p.health_current) > 0,
			"items": _item_names(p),
			"skip_turns": 1 if bool(p.is_jammed) else 0,
			"private_knowledge": {
				"chamber": chamber,
				"effective_current_shell": str(eff[0]) if eff.size() > 0 else "unknown",
				"note": "chamber 只包含你已揭示或可按公开数量推出的信息；unknown 表示确实未知。"
			}
		},
		"players": pub_players,
		"shells": {
			"remaining_in_load": actual.size(),
			"remaining_live": rem_live,
			"remaining_blank": rem_blank,
			"probability_next_live": snapped(prob_live, 0.001),
			"order_is_hidden": true
		},
		"last_events": recent_events.duplicate(),
		"legal_actions": _legal_actions_for(p),
		"note": "你看不到画面。此 JSON 是程序提供的权威战局视图；请只从 legal_actions 中选择动作。"
	}


func _get_anim_length(p, anim_name: String) -> float:
	var animator = null
	if bool(p.is_active):
		animator = p.item_interaction.animator_items_firstperson
	else:
		animator = p.item_interaction.animator_items_thirdperson
	if animator != null:
		var anim = animator.get_animation(anim_name)
		if anim != null:
			return float(anim.length)
	return 2.2


func _item_anim_length(p, item_id: int) -> float:
	var who := "first person" if bool(p.is_active) else "third person"
	return maxf(0.6, _get_anim_length(p, "use item id %d %s" % [item_id, who]))


func _pickup_anim_length(p) -> float:
	if bool(p.is_active):
		return 1.55
	var ap = p.shotgun.get("animator_shotgun_thirdperson")
	if ap != null:
		var anim = ap.get_animation("pick up shotgun thirdperson")
		if anim != null:
			return maxf(0.9, float(anim.length))
	return 2.2


func _think_delay_ms() -> int:
	return _sleep_ai(450)


func _fire_delay_ms(base_ms: int) -> int:
	# 动画时长按原版真实时长等待，不随“观战节奏”缩短，避免动作互相打断。
	return maxi(100, base_ms)


func _write_debug_status() -> void:
	if not debug_status or game_state == null:
		return
	var now := _now_ms()
	if now - last_debug_status_ms < 500:
		return
	last_debug_status_ms = now
	var arr: Array = []
	for p in _props_sorted():
		arr.append({
			"sock": int(p.socket_number), "name": str(p.user_name), "cpu": bool(p.cpu_enabled),
			"active": bool(p.is_active), "hp": int(p.health_current), "turn": bool(p.has_turn),
			"jammed": bool(p.is_jammed), "grab": bool(p.is_grabbing_items), "hold_item": bool(p.is_holding_item_to_place),
			"holding_gun": bool(p.is_holding_shotgun), "shooting": bool(p.is_shooting),
			"interacting": bool(p.is_interacting_with_item), "steal": bool(p.is_stealing_item),
			"view_jammer": bool(p.is_viewing_jammer), "secondary": bool(p.is_on_secondary_interaction),
			"hands_visible": _visible_hand_parts(p)
		})
	var data := {
		"now": now, "active": int(game_state.MAIN_active_current_turn_socket),
		"intro": bool(round_manager.intro_finished), "loading": bool(game_state.MAIN_shotgun_loading_in_progress),
		"grabbing_phase": bool(game_state.MAIN_item_grabbing_in_progress), "win": bool(game_state.MAIN_running_win_routine),
		"busy": busy, "next_think_at": next_think_at, "seq": game_state.MAIN_active_sequence_dict.get("sequence_in_shotgun", []),
		"props": arr
	}
	var f := FileAccess.open("user://ai_mp_status.json", FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(data, "  ", false))
		f.close()


func _visible_hand_parts(p) -> int:
	if p == null or p.get("hands") == null:
		return -1
	var h = p.hands
	var c := 0
	for key in ["hand_parent_default_L", "hand_parent_default_R", "hand_parent_L", "hand_parent_R"]:
		var n = h.get(key)
		if n != null and is_instance_valid(n) and n.visible:
			c += 1
	for key in ["user_item_array_hand_L", "user_item_array_hand_R", "user_item_array_mesh_L", "user_item_array_mesh_R"]:
		var arr = h.get(key)
		if arr != null:
			for n in arr:
				if n != null and is_instance_valid(n) and n.visible:
					c += 1
	return c


func _capture_reveal(p, item_id: int) -> void:
	var sock := int(p.socket_number)
	if not stats.has(sock):
		return
	var actual: Array = game_state.MAIN_active_sequence_dict.sequence_in_shotgun
	var k: Array = stats[sock].knowledge
	if k.size() != actual.size():
		k.clear()
		for i in range(actual.size()):
			k.append("")
	if item_id == 2 and actual.size() > 0:
		k[0] = str(actual[0])
	elif item_id == 6:
		var idx := int(game_state.MAIN_phone_verbal_index)
		if idx >= 1 and idx <= actual.size():
			k[idx - 1] = str(actual[idx - 1])
	stats[sock].knowledge = k


func _process(_delta: float) -> void:
	if not initialized or game_state == null or round_manager == null:
		return
	_sync_knowledge()
	_handle_grabbing()
	_write_debug_status()
	if not busy.is_empty():
		_advance_busy()
		return
	if not bool(round_manager.intro_finished):
		return
	if bool(game_state.MAIN_shotgun_loading_in_progress) or bool(game_state.MAIN_item_grabbing_in_progress) or bool(game_state.MAIN_running_win_routine):
		return
	var p = _get_active_prop()
	if p == null or not bool(p.cpu_enabled):
		return
	if stats.has(int(p.socket_number)) and bool(stats[int(p.socket_number)].get("llm_pending", false)):
		return
	if int(p.health_current) <= 0 or not bool(p.has_turn):
		return
	if bool(p.is_grabbing_items) or bool(p.is_interacting_with_item) or bool(p.is_shooting) or bool(p.is_holding_item_to_place) or bool(p.is_on_secondary_interaction) or bool(p.is_stealing_item) or bool(p.is_viewing_jammer) or bool(p.is_holding_shotgun):
		return
	if _now_ms() < next_think_at:
		return
	_begin_ai_turn(p)


func _begin_ai_turn(p) -> void:
	_sync_knowledge()
	var view := _build_view(p)
	if view["legal_actions"].is_empty():
		return
	var sock := int(p.socket_number)
	var entry: Dictionary = ai_config_by_socket.get(sock, {})
	var kind := str(entry.get("kind", "builtin"))
	if kind != "llm":
		var decision: Dictionary = BuiltinAI.choose(view)
		_apply_decision(p, decision, 0)
		return
	# 异步调用 LLM；不阻塞主线程与渲染。
	var cfg: Dictionary = entry.get("provider", {})
	if cfg.is_empty():
		cfg = {"mode": "llm"}
	var st: Dictionary = stats[sock]
	if bool(st.get("llm_pending", false)):
		return
	st["llm_token"] = int(st.get("llm_token", 0)) + 1
	var token := int(st["llm_token"])
	# 关键：请求期间锁住该席位，绝不能在模型还没返回时按定时器重复发请求。
	# 否则 DeepSeek / 中转站响应超过 1.5 秒时会被不断重发，Token 持续消耗但每次结果都被新 token 作废。
	st["llm_pending"] = true
	var result: Dictionary = await provider.decide(cfg, view)
	var call_id := int(result.get("llm_call_id", 0))
	if not initialized or not is_instance_valid(p):
		if int(st.get("llm_token", -1)) == token:
			st["llm_pending"] = false
		LogStore.mark_llm_outcome(call_id, {"applied": false, "fallback_used": false, "fallback_reason": "管理器已退出，未应用该动作"})
		return
	if int(st.get("llm_token", -1)) != token:
		return
	st["llm_pending"] = false
	if int(game_state.MAIN_active_current_turn_socket) != sock or not bool(p.has_turn) or not busy.is_empty():
		LogStore.mark_llm_outcome(call_id, {"applied": false, "fallback_used": false, "fallback_reason": "响应返回时回合或棋盘状态已变化，丢弃该动作"})
		return
	if bool(result.get("ok", false)):
		var applied := _apply_decision(p, result.action, 0)
		if not applied:
			var apply_msg := "LLM 返回了动作但未能启动原版交互（可能棋盘状态已变化）；回退到内置策略。"
			LogStore.mark_llm_outcome(call_id, {"applied": false, "fallback_used": true, "fallback_reason": apply_msg})
			print("[LocalAI] " + apply_msg)
			_record_event(apply_msg)
			_apply_decision(p, BuiltinAI.choose(_build_view(p)), 0)
		else:
			LogStore.mark_llm_outcome(call_id, {"applied": true, "fallback_used": false, "fallback_reason": ""})
	else:
		var msg := "LLM 调用失败：%s；本回合回退到内置策略。" % str(result.get("error", "未知错误"))
		LogStore.mark_llm_outcome(call_id, {"applied": false, "fallback_used": true, "fallback_reason": msg})
		print("[LocalAI] " + msg)
		_record_event(msg)
		if not initialized or int(game_state.MAIN_active_current_turn_socket) != sock or not bool(p.has_turn) or not busy.is_empty():
			return
		_apply_decision(p, BuiltinAI.choose(_build_view(p)), 0)


func _apply_decision(p, action: Dictionary, _token: int) -> bool:
	if busy.size() > 0 or action.is_empty():
		return false
	var sock := int(p.socket_number)
	if int(game_state.MAIN_active_current_turn_socket) != sock or not bool(p.has_turn):
		return false
	if str(action.get("action", "")) == "shoot":
		return _start_shotgun(p, int(action.get("target_id", sock)))
	else:
		return _start_item(p, action)


func _start_item(p, action: Dictionary) -> bool:
	var item_name := str(action.get("item", ""))
	if not NAME_TO_ID.has(item_name):
		return false
	var item_id: int = int(NAME_TO_ID[item_name])
	var slot := _find_slot_by_id(p, item_id)
	if slot < 0:
		return false
	var item_obj = _item_object(p, slot)
	if item_obj == null:
		return false
	var sock := int(p.socket_number)
	busy = {
		"actor": sock, "item_id": item_id, "item_name": item_name,
		"target": int(action.get("target_id", -1)),
		"steal_item": str(action.get("steal_item", "")),
		"inner_target": int(action.get("inner_target_id", -1)),
		"stage": "item_primary", "fire_at": 0, "started": _now_ms()
	}
	var anim_len := _item_anim_length(p, item_id)
	p.item_interaction.InteractWithItemRequest(item_obj, false)
	if item_id == 2 or item_id == 6:
		_capture_reveal(p, item_id)
	var now := _now_ms()
	_record_event("%s 使用 %s" % [str(p.user_name), Rules.item_zh(item_name)])
	if item_id == 3:
		busy["stage"] = "jammer_wait"
		# 视觉动画按原版真实时长播放，不能用行动节奏把等待压到动画中途。
		# 原版先 Hands_Pickup（第一人称 .6s / 第三人称 .4s），再播干扰器启动动画（含按钮/提示轨）。
		busy["fire_at"] = now + int((anim_len + (0.75 if bool(p.is_active) else 0.55)) * 1000.0)
	elif item_id == 8:
		busy["stage"] = "adrenaline_wait"
		busy["fire_at"] = now + int(maxf(1.8, anim_len + 0.45) * 1000.0)
	else:
		busy["stage"] = "item_wait"
		busy["fire_at"] = now + int((anim_len + 0.55) * 1000.0)
	return true


func _start_shotgun(p, target_socket: int) -> bool:
	if target_socket < 0:
		target_socket = int(p.socket_number)
	busy = {
		"actor": int(p.socket_number), "target": target_socket,
		"stage": "shotgun_pickup", "fire_at": _now_ms() + int((maxf(1.15, _pickup_anim_length(p)) + 0.35) * 1000.0)
	}
	_record_event("%s 准备开枪（目标 socket %d）" % [str(p.user_name), target_socket])
	p.shotgun.PickupShotgun()
	return true


func _complete_busy(reason: String = "") -> void:
	var actor_sock := int(busy.get("actor", -1))
	busy = {}
	next_think_at = _now_ms() + _think_delay_ms()
	if reason != "":
		_record_event(reason)


func _advance_busy() -> void:
	var actor_sock := int(busy.get("actor", -1))
	var p = _get_prop(actor_sock)
	if p == null or not is_instance_valid(p):
		busy = {}
		return
	var stage := str(busy.get("stage", ""))
	var now := _now_ms()
	if int(p.health_current) <= 0 and stage in ["jammer_wait", "jammer_confirm_wait", "adrenaline_wait", "adrenaline_waiting_response", "adrenaline_jammer_wait", "item_wait"]:
		_force_release_item(p)
		_complete_busy()
		return
	match stage:
		"jammer_wait":
			if now >= int(busy.fire_at):
				if int(p.health_current) > 0 and bool(p.has_turn) and bool(p.is_viewing_jammer) and bool(p.is_interacting_with_item) and (bool(p.is_on_jammer_selection) or not bool(p.is_active)) and not bool(p.is_shooting):
					# 第三人称 AI 席位的启动动画不会调用原版 BootupFinished（那是第一人称选择界面的回调），
					# 这里按原版 BootupFinished 的内容补做：刷新合法目标、准备方向选择状态。
					if not bool(p.is_active):
						p.jammer_manager.SetValidTargets()
						p.jammer_manager.previous_input = ""
					var _dir := str(p.GetDirection(int(p.socket_number), int(busy.target)))
					p.jammer_manager.GetInput(_dir)
					if bool(p.jammer_manager.selected_target_is_valid):
						# 完全走原版 ConfirmButton：设置目标屏幕、looping、1.5 秒确认、二次请求、镜头转到目标再回来、退出动画与收手。
						p.jammer_manager.ConfirmButton()
						busy["stage"] = "jammer_confirm_wait"
						var _exit_len := _get_anim_length(p, "use item id 3 first person_secondary exit" if bool(p.is_active) else "use item id 3 third person_secondary exit")
						busy["fire_at"] = now + int((1.5 + maxf(1.2, _exit_len) + 1.2) * 1000.0)
					else:
						p.jammer_manager.Reset()
						_force_release_item(p)
						_complete_busy("干扰器目标已失效，取消本次使用")
				elif not bool(p.is_viewing_jammer) and not bool(p.is_interacting_with_item):
					_complete_busy()
				elif now > int(busy.fire_at) + 3500:
					_force_release_item(p)
					_complete_busy("干扰器等待状态超时，已强制复位手部与道具状态")
		"adrenaline_wait":
			if now >= int(busy.fire_at):
				if bool(p.is_stealing_item) and int(p.health_current) > 0 and bool(p.has_turn):
					var victim = _get_prop(int(busy.target))
					var stolen_id: int = int(NAME_TO_ID.get(str(busy.steal_item), 0))
					if victim != null and stolen_id > 0:
						var vslot := _find_slot_by_id(victim, stolen_id)
						var vobj = _item_object(victim, vslot) if vslot >= 0 else null
						if vobj != null:
							# 先锁住阶段，避免请求发出后定时器再次进入重复夺取。
							busy["stage"] = "adrenaline_waiting_response"
							p.item_interaction.InteractWithItemRequest(vobj, true)
							var stolen_len := _item_anim_length(p, stolen_id)
							_record_event("%s 夺取了 %s 的 %s" % [str(p.user_name), str(victim.user_name), Rules.item_zh(str(busy.steal_item))])
							if stolen_id == 2 or stolen_id == 6:
								_capture_reveal(p, stolen_id)
							if stolen_id == 3:
								busy["stage"] = "adrenaline_jammer_wait"
								busy["fire_at"] = now + int((stolen_len + 0.55) * 1000.0)
							else:
								busy["stage"] = "item_wait"
								busy["fire_at"] = now + int((stolen_len + 0.65) * 1000.0)
						else:
							_force_release_item(p)
							_complete_busy("肾上腺素找不到可夺取的道具，已取消本次使用")
					else:
						_force_release_item(p)
						_complete_busy()
				elif now > int(busy.fire_at) + 5000:
					_force_release_item(p)
					_complete_busy("肾上腺素未进入可夺取状态，已复位")
		"adrenaline_waiting_response":
			# 等待原版处理这次夺取请求并切换 has_turn / is_stealing_item 状态。
			if not bool(p.is_stealing_item):
				_force_release_item(p)
				_complete_busy()
			elif now - int(busy.fire_at) > 2500:
				_force_release_item(p)
				_complete_busy("肾上腺素夺取请求无响应，已复位")
		"adrenaline_jammer_wait":
			if now >= int(busy.fire_at):
				if int(p.health_current) > 0 and bool(p.has_turn) and int(busy.inner_target) >= 0 and bool(p.is_viewing_jammer) and bool(p.is_interacting_with_item) and (bool(p.is_on_jammer_selection) or not bool(p.is_active)):
					if not bool(p.is_active):
						p.jammer_manager.SetValidTargets()
						p.jammer_manager.previous_input = ""
					var _dir2 := str(p.GetDirection(int(p.socket_number), int(busy.inner_target)))
					p.jammer_manager.GetInput(_dir2)
					if bool(p.jammer_manager.selected_target_is_valid):
						p.jammer_manager.ConfirmButton()
						busy["stage"] = "jammer_confirm_wait"
						var _exit_len2 := _get_anim_length(p, "use item id 3 first person_secondary exit" if bool(p.is_active) else "use item id 3 third person_secondary exit")
						busy["fire_at"] = now + int((1.5 + maxf(1.2, _exit_len2) + 1.2) * 1000.0)
					else:
						p.jammer_manager.Reset()
						_force_release_item(p)
						_complete_busy("干扰器目标已失效，取消本次使用")
				elif now > int(busy.fire_at) + 3500:
					_force_release_item(p)
					_complete_busy()
		"item_wait":
			if now >= int(busy.fire_at):
				var active_sock := int(game_state.MAIN_active_current_turn_socket)
				var done_idle: bool = not bool(p.is_interacting_with_item) and not bool(p.is_on_secondary_interaction) and not bool(p.is_stealing_item) and not bool(p.is_viewing_jammer)
				var turn_moved := active_sock != actor_sock
				var requeued: bool = bool(p.has_turn) and done_idle and not bool(p.is_shooting) and not bool(p.is_holding_item_to_place)
				if turn_moved or requeued or int(p.health_current) <= 0 or bool(p.is_grabbing_items) or bool(game_state.MAIN_shotgun_loading_in_progress) or bool(game_state.MAIN_running_win_routine):
					if done_idle:
						_complete_busy()
					elif turn_moved or int(p.health_current) <= 0 or bool(game_state.MAIN_running_win_routine):
						# 回合已经离开该玩家（或角色死亡）却仍残留道具动作：强制收手，防止道具模型粘在手上。
						_force_release_item(p)
						_complete_busy()
		"jammer_exit_wait":
			if now >= int(busy.fire_at):
				var done_idle_j: bool = not bool(p.is_interacting_with_item) and not bool(p.is_on_secondary_interaction) and not bool(p.is_stealing_item) and not bool(p.is_viewing_jammer)
				if done_idle_j:
					_complete_busy()
				elif now > int(busy.fire_at) + 2500:
					_force_release_item(p)
					_complete_busy()
		"jammer_confirm_wait":
			if now >= int(busy.fire_at):
				var done_j: bool = not bool(p.is_interacting_with_item) and not bool(p.is_on_secondary_interaction) and not bool(p.is_stealing_item) and not bool(p.is_viewing_jammer) and not bool(p.jammer_manager.looping)
				if done_j:
					_complete_busy()
				elif now > int(busy.fire_at) + 3000:
					_force_release_item(p)
					_complete_busy()
		"shotgun_pickup":
			if now >= int(busy.fire_at):
				if int(p.health_current) > 0 and bool(p.has_turn) and bool(p.is_holding_shotgun):
					p.shotgun.Shoot(null, int(busy.target))
					busy["stage"] = "shooting"
					busy["fire_at"] = now + 4200
				elif now > int(busy.fire_at) + 2800:
					_complete_busy()
		"shooting":
			if now >= int(busy.fire_at):
				var active_sock2 := int(game_state.MAIN_active_current_turn_socket)
				var idle_shot: bool = not bool(p.is_shooting) and not bool(p.is_holding_shotgun)
				if idle_shot and (active_sock2 != actor_sock or bool(p.has_turn) or int(p.health_current) <= 0 or bool(p.is_grabbing_items) or bool(game_state.MAIN_shotgun_loading_in_progress) or bool(game_state.MAIN_running_win_routine)):
					_complete_busy()
		_:
			_complete_busy()


func _force_release_item(p) -> void:
	if p == null or p.item_interaction == null:
		return
	var ii = p.item_interaction
	if bool(p.is_viewing_jammer):
		# 只用原版退出流程收手，不能硬切 RESET 或隐藏整只手，否则后续手部动画会静止、道具悬浮。
		ii.ReturnJammerAfterTimeout()
	if ii.get("jammer") != null:
		if ii.jammer.get("speaker_fp_jammer_bootup_idle") != null:
			ii.jammer.speaker_fp_jammer_bootup_idle.stop()
		if ii.jammer.get("speaker_tp_jammer_bootup_idle") != null:
			ii.jammer.speaker_tp_jammer_bootup_idle.stop()
		if ii.jammer.get("speaker_fp_jammer_beep_single") != null:
			ii.jammer.speaker_fp_jammer_beep_single.stop()
		ii.jammer.looping = false
		p.is_viewing_jammer = false
	if p.get("jammer_manager") != null:
		p.jammer_manager.looping = false
	p.is_on_jammer_selection = false
	if p.get("oscillator_manager") != null:
		p.oscillator_manager.LerpToOriginal("hands")
	p.is_on_secondary_interaction = false
	p.is_stealing_item = false
	p.is_interacting_with_item = false


func _free_inventory_slot(p) -> int:
	for i in range(p.user_inventory.size()):
		var d: Dictionary = p.user_inventory[i]
		if d == null or d == {}:
			return i
	return -1


func _briefcase_open_ms(p) -> int:
	var ap = null
	var anim_name := ""
	if bool(p.is_active):
		ap = p.item_manager.get("animator_briefcase")
		anim_name = "place briefcase"
	else:
		ap = p.item_manager.get("animator_briefcase_tp")
		anim_name = "place briefcase third person"
	var length_s := 1.1
	if ap != null:
		var anim = ap.get_animation(anim_name)
		if anim != null:
			length_s = maxf(1.1, float(anim.length))
	return int((length_s + 0.25) * 1000.0)


func _handle_grabbing() -> void:
	var now := _now_ms()
	for p in handler.instance_property_array:
		var sock0 := int(p.socket_number)
		if not bool(p.is_grabbing_items):
			if stats.has(sock0) and str(stats[sock0].get("grab_phase", "")) != "":
				stats[sock0]["grab_phase"] = ""
			continue
		if not bool(p.cpu_enabled) or int(p.health_current) <= 0:
			continue
		var sock := int(p.socket_number)
		if not stats.has(sock):
			continue
		if bool(p.is_active):
			p.permissions.SetMajorPermission(false)
		var st: Dictionary = stats[sock]
		if now < int(st.get("grab_ready", 0)):
			continue
		var phase := str(st.get("grab_phase", ""))
		if bool(p.is_holding_item_to_place):
			if phase != "place_sent" and now >= int(st.get("grab_ready", 0)):
				var slot := _free_inventory_slot(p)
				if slot >= 0:
					st["grab_phase"] = "place_sent"
					p.item_manager.PlaceItemRequest(slot)
					# 道具分配是原版手部动画，按真实时长节流，避免高行动节奏下重复请求把物品卡在手上。
					st["grab_ready"] = now + 1100
					st["grab_deadline"] = now + 3600
			elif phase == "place_sent" and now > int(st.get("grab_deadline", 0)):
				st["grab_phase"] = ""
				st["grab_ready"] = now + 700
		else:
			if phase == "":
				# 原版先播开盖/公文包落桌动画，再允许弹出和抓取；不能同一帧点 Grab。
				st["grab_phase"] = "opening"
				st["grab_ready"] = now + _briefcase_open_ms(p)
				st["grab_deadline"] = now + 6000
			elif phase == "opening":
				if now < int(st.get("grab_ready", 0)):
					continue
				st["grab_phase"] = "grab_sent"
				st["grab_ready"] = now + 1250
				st["grab_deadline"] = now + 3500
				p.item_manager.GrabItemRequest()
			elif phase == "place_sent":
				st["grab_phase"] = "grab_sent"
				st["grab_ready"] = now + 1250
				st["grab_deadline"] = now + 3500
				p.item_manager.GrabItemRequest()
			elif phase == "grab_sent":
				if now >= int(st.get("grab_ready", 0)) and now < int(st.get("grab_deadline", 0)):
					# 请求已经发出但原版还在播放抓取动画：只等待，不重复发请求。
					continue
				elif now >= int(st.get("grab_deadline", 0)):
					# 抓取请求未生效才重试一次。
					st["grab_ready"] = now + 1250
					st["grab_deadline"] = now + 3500
					p.item_manager.GrabItemRequest()


func _clear_all() -> void:
	busy = {}
	recent_events.clear()
	last_shells.clear()
	last_round_index = -999
	for s in stats.keys():
		stats[s].knowledge = []
		stats[s].grab_ready = 0
		stats[s]["llm_token"] = int(stats[s].get("llm_token", 0)) + 1
	if provider != null:
		provider.cancel_all()
