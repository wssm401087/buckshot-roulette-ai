extends SceneTree

const EngineScript = preload("res://ai/ai_game.gd")
const BuiltinScript = preload("res://ai/ai_builtin.gd")
const RulesScript = preload("res://ai/ai_rules.gd")

var failures := 0
var checks := 0


func check(condition: bool, label: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		printerr("FAIL: " + label)
	else:
		print("PASS: " + label)


func _initialize() -> void:
	test_privacy_and_names()
	test_item_mechanics()
	test_autoplay_matrix()
	test_builtin_view_only()
	print("==== ENGINE TESTS: %d checks, %d failures ====" % [checks, failures])
	quit(1 if failures > 0 else 0)


func make_engine(count: int, pool_mode: String = "multi", rounds: int = 2, seed: int = 12345) -> RefCounted:
	var e = EngineScript.new()
	var cfgs: Array = []
	for i in range(count):
		cfgs.append({"name": "P%d" % i, "kind": "builtin", "provider": {}})
	e.setup_game(cfgs, {"rounds": rounds, "loads_per_round": 4, "pool_mode": pool_mode, "seed": seed})
	e.start_match()
	return e


func test_privacy_and_names() -> void:
	var e = EngineScript.new()
	var long_name: String = "超长名字🚀" + "龙".repeat(400) + "End"
	var cfgs := [
		{"name": long_name, "kind": "human", "provider": {}},
		{"name": "AI_名字 with spaces\nnewline", "kind": "builtin", "provider": {}},
		{"name": "", "kind": "builtin", "provider": {}},
		{"name": "😀😃😄😁", "kind": "builtin", "provider": {}}
	]
	e.setup_game(cfgs, {"rounds": 2, "loads_per_round": 4, "pool_mode": "multi", "seed": 42})
	e.start_match()
	check(e.players[0].name == long_name, "long arbitrary name preserved verbatim")
	check(str(e.players[1].name) == "AI_名字 with spaces\nnewline", "multilingual/newline name preserved")
	check(str(e.players[2].name) == "", "empty name preserved")
	# 强制一个已知且不会被逻辑推断泄露的局面：两实两空，第一发实弹，其余未知。
	e.shells = ["live", "blank", "live", "blank"]
	e.remaining_live = 2
	e.remaining_blank = 2
	for p in e.players:
		p.knowledge = ["", "", "", ""]
	e.players[0].knowledge[0] = "live"
	var v0: Dictionary = e.get_view_for(0)
	var v1: Dictionary = e.get_view_for(1)
	check(str(v0.self.private_knowledge.effective_current_shell) == "live", "player 0 sees own magnifier result")
	check(str(v1.self.private_knowledge.effective_current_shell) == "unknown", "player 1 cannot see player 0 private result")
	check(not v1.shells.has("order") and not v1.has("shells_order"), "view exposes no actual shell order")
	check(JSON.stringify(v0).find("[\"live\",\"blank\"") == -1, "view JSON has no hidden order array")
	check(v0.players[0].name == long_name, "full long name included in LLM view")
	check(v0.legal_actions.size() > 0, "legal actions available for active player")
	# 公开数量只剩一种时，逻辑推断对所有人都成立。
	e.shells = ["blank", "blank"]
	e.remaining_live = 0
	e.remaining_blank = 2
	for p in e.players:
		p.knowledge = ["", ""]
	check(str(e.get_view_for(3).self.private_knowledge.effective_current_shell) == "blank", "public-count inference gives blank")
	e.shells = ["live", "live"]
	e.remaining_live = 2
	e.remaining_blank = 0
	for p in e.players:
		p.knowledge = ["", ""]
	var v_inf: Dictionary = e.get_view_for(2)
	check(str(v_inf.self.private_knowledge.effective_current_shell) == "live", "public-count inference gives live")


func test_item_mechanics() -> void:
	# 4 人，手铐/干扰器/遥控/肾上腺素/逆变器/啤酒/手机
	var e = make_engine(4, "multi", 2, 7)
	e.round_over = false
	e.match_over = false
	e.current_pid = 0
	e.shells = ["blank", "live", "live", "blank"]
	e.remaining_live = 2
	e.remaining_blank = 2
	for p in e.players:
		p.alive = true
		p.hp = 5
		p.max_hp = 5
		p.items = []
		p.skip_turns = 0
		p.knowledge = ["", "", "", ""]
	e.turn_direction = 1
	e.sawed = false
	# 0 号拿手铐、逆变器、放大镜、啤酒、手锯、手机、兴奋剂；1 号拿香烟
	e.players[0].items = ["handcuffs", "inverter", "magnifier", "burner_phone", "adrenaline", "handsaw", "beer"]
	e.players[1].items = ["cigarettes"]
	# 手铐目标 1
	var a = {"action": "use_item", "item": "handcuffs", "target_id": 1}
	check(str(e.validate_action(0, a)) == "", "handcuffs target validation")
	check(e.submit_action(0, a).ok, "handcuffs submission")
	check(e.players[1].skip_turns == 1, "handcuffs adds skip")
	# 放大镜
	a = {"action": "use_item", "item": "magnifier"}
	check(e.submit_action(0, a).ok, "magnifier use")
	check(str(e.players[0].knowledge[0]) == "blank", "magnifier sees actual current shell")
	check(str(e.players[1].knowledge[0]) == "", "magnifier stays private")
	# 逆变器 blank -> live
	a = {"action": "use_item", "item": "inverter"}
	check(e.submit_action(0, a).ok, "inverter use")
	check(str(e.shells[0]) == "live", "inverter flips current shell")
	check(e.remaining_live == 3 and e.remaining_blank == 1, "inverter updates public counts")
	check(str(e.players[0].knowledge[0]) == "live", "inverter flips existing knowledge")
	# 手机窥探未来第2或3发
	a = {"action": "use_item", "item": "burner_phone"}
	check(e.submit_action(0, a).ok, "burner phone use")
	var known_future := 0
	for idx in range(1, 4):
		if str(e.players[0].knowledge[idx]) != "":
			known_future += 1
			check(str(e.players[0].knowledge[idx]) == str(e.shells[idx]), "phone knowledge matches actual future shell")
	check(known_future == 1, "phone reveals exactly one future shell")
	# 手锯
	a = {"action": "use_item", "item": "handsaw"}
	check(e.submit_action(0, a).ok, "handsaw use")
	check(e.sawed, "handsaw sets sawed")
	# 兴奋剂夺取 1 号的香烟（0 号满血，仍应合法并消耗）
	var adr_actions = []
	for la in e.legal_actions_for(0):
		if la.get("item", "") == "adrenaline":
			adr_actions.append(la)
	check(adr_actions.size() == 1 and str(adr_actions[0].steal_item) == "cigarettes", "adrenaline legal action lists steal item")
	check(e.submit_action(0, adr_actions[0]).ok, "adrenaline use")
	check(e.players[1].items.is_empty() and not ("adrenaline" in e.players[0].items), "adrenaline removes attacker item and steals victim item")
	# 1 号应被跳过
	e.current_pid = 1
	check(e.apply_skip(1), "skip applies to jammed/cuffed active player")
	check(e.current_pid == 2 and e.players[1].skip_turns == 0, "skip advances to next living player and consumes stack")
	# 2 号回合切回 0 号测试啤酒+手锯
	e.current_pid = 0
	# 当前 top 为 live，beer 退出后剩余三个位置
	var top_before = e.shells[0]
	a = {"action": "use_item", "item": "beer"}
	check(e.submit_action(0, a).ok, "beer use")
	check(str(e.shells[0]) != top_before or e.shells.size() == 3, "beer removes first shell")
	check(e.shells.size() == 3, "beer shrinks chamber by one")
	check(e.current_pid == 0, "beer keeps turn when shells remain")
	# 0 号锯短状态仍为真；射击 2 号（当前首发生效）
	var before_hp = int(e.players[2].hp)
	# 此时首发给 shell 未知；直接强制为 live 以验证 2 点伤害
	e.shells[0] = "live"
	e.remaining_live = 3 if e.remaining_live >= 3 else e.remaining_live
	# remaining counts 与实际一致性仅影响推断，这里重新校准
	e.remaining_blank = e.shells.count("blank")
	e.remaining_live = e.shells.count("live")
	e.players[2].knowledge = ["", "", ""]
	e.players[0].knowledge = ["", "", ""]
	e.current_pid = 0
	check(e.submit_action(0, {"action": "shoot", "target_id": 2}).ok, "shoot target submit")
	check(int(e.players[2].hp) == before_hp - 2, "sawed live shot deals 2 damage")
	check(not e.sawed, "sawed resets after shot")
	check(e.current_pid == 1, "turn passes to next living after shot")
	# 非法动作
	check(not e.submit_action(0, {"action": "shoot", "target_id": 2}).ok, "out-of-turn action rejected")
	# 约束：不能手铐自己，不能重复使用已不存在的道具
	check(e.validate_action(3, {"action": "use_item", "item": "handcuffs", "target_id": 3}) != "", "cannot handcuff self")
	check(e.validate_action(3, {"action": "use_item", "item": "magnifier"}) != "", "cannot use item not owned")

	# 2 人单人道具池：2 人不能有 remote；4 人多人有 remote/jammer
	var e2 = make_engine(2, "multi", 1, 9)
	check(not ("remote" in e2._pool_for_game()), "2-player multiplayer pool excludes remote")
	var e4 = make_engine(4, "multi", 1, 9)
	check("remote" in e4._pool_for_game() and "jammer" in e4._pool_for_game(), "4-player multiplayer pool includes jammer/remote")
	var es = make_engine(2, "single", 1, 9)
	check("handcuffs" in es._pool_for_game() and "expired_medicine" in es._pool_for_game(), "single pool includes handcuffs/medicine")


func test_autoplay_matrix() -> void:
	for count in [2, 3, 4]:
		for pool_mode in ["single", "multi"]:
			for seed_value in [1, 2, 3, 4, 5, 17, 99]:
				var e = EngineScript.new()
				var cfgs: Array = []
				for i in range(count):
					cfgs.append({"name": "机器人%d号-名字不限" % i, "kind": "builtin", "provider": {}})
				e.setup_game(cfgs, {"rounds": 3, "loads_per_round": 4, "pool_mode": pool_mode, "seed": seed_value})
				e.start_match()
				var rng := RandomNumberGenerator.new()
				rng.seed = seed_value * 1009 + count
				var steps := 0
				var bad := ""
				while not e.match_over and steps < 12000:
					steps += 1
					if e.round_over:
						var moved: bool = e.next_round()
						if not moved:
							bad = "round_over but next_round failed"
							break
						continue
					var pid: int = int(e.current_pid)
					if pid < 0 or not bool(e.players[pid].alive):
						bad = "invalid current pid %d" % pid
						break
					if int(e.players[pid].skip_turns) > 0:
						if not e.apply_skip(pid):
							bad = "apply_skip failed"
							break
						continue
					var view: Dictionary = e.get_view_for(pid)
					var action: Dictionary = BuiltinScript.choose(view, rng)
					if action.is_empty():
						bad = "builtin returned empty action"
						break
					var res: Dictionary = e.submit_action(pid, action)
					if not bool(res.get("ok", false)):
						bad = "invalid builtin action %s: %s" % [str(action), str(res.get("error", ""))]
						break
					# 不变量
					if e.remaining_live < 0 or e.remaining_blank < 0 or e.shells.size() != e.remaining_live + e.remaining_blank:
						bad = "shell counts invariant broken"
						break
					for pp in e.players:
						if int(pp.hp) < 0 or int(pp.hp) > int(pp.max_hp):
							bad = "hp invariant broken"
							break
					if bad != "":
						break
				var sum_wins := 0
				for w in e.round_wins:
					sum_wins += int(w)
				check(bad == "" and e.match_over and sum_wins == 3 and steps < 12000,
					"autoplay %d players %s seed=%d steps=%d winner=%s (%s)" % [count, pool_mode, seed_value, steps, str(e.match_winner_id), bad])


func test_builtin_view_only() -> void:
	# 构造一个只有视图、没有引擎对象的调用，确保不会依赖隐藏状态。
	var view := {
		"self": {"id": 0, "hp": 3, "max_hp": 3, "items": ["magnifier"], "private_knowledge": {"effective_current_shell": "unknown", "chamber": [{"position": 1, "shell": "unknown"}]}},
		"shells": {"remaining_in_load": 2, "remaining_live": 1, "remaining_blank": 1, "probability_next_live": 0.5},
		"turn": {"direction": "CW", "sawed_barrel": false},
		"players": [{"id": 0, "hp": 3, "alive": true, "items": ["magnifier"], "skip_turns": 0}, {"id": 1, "hp": 3, "alive": true, "items": [], "skip_turns": 0}],
		"legal_actions": [
			{"action": "use_item", "item": "magnifier"},
			{"action": "shoot", "target_id": 0},
			{"action": "shoot", "target_id": 1}
		]
	}
	var action: Dictionary = BuiltinScript.choose(view)
	check(str(action.get("item", "")) == "magnifier", "builtin uses magnifier when current shell unknown")
	# 已知实弹、有手锯 => 使用手锯
	view.self.private_knowledge.effective_current_shell = "live"
	view.self.items = ["handsaw", "magnifier"]
	view.self.private_knowledge.chamber = [{"position": 1, "shell": "live"}]
	view.legal_actions = [
		{"action": "use_item", "item": "handsaw"}, {"action": "use_item", "item": "magnifier"},
		{"action": "shoot", "target_id": 0}, {"action": "shoot", "target_id": 1}
	]
	action = BuiltinScript.choose(view)
	check(str(action.get("item", "")) == "handsaw", "builtin uses handsaw on known live shell")
	# 已知空包弹 => 朝自己开枪
	view.self.private_knowledge.effective_current_shell = "blank"
	view.self.items = []
	view.self.private_knowledge.chamber = [{"position": 1, "shell": "blank"}]
	view.legal_actions = [{"action": "shoot", "target_id": 0}, {"action": "shoot", "target_id": 1}]
	action = BuiltinScript.choose(view)
	check(str(action.get("action", "")) == "shoot" and int(action.get("target_id", -1)) == 0, "builtin self-shoots known blank")
