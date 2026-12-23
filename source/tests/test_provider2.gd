extends SceneTree
const Provider = preload("res://ai/ai_provider.gd")
const EngineScript = preload("res://ai/ai_game.gd")
const BASE := "http://127.0.0.1:18765"
var failures := 0
var checks := 0

func check(cond: bool, label: String) -> void:
	checks += 1
	if cond:
		print("PASS: " + label)
	else:
		failures += 1
		printerr("FAIL: " + label)

func _initialize() -> void:
	call_deferred("_run")

func cfg(proto: String, base_path: String) -> Dictionary:
	return {
		"mode": "llm", "protocol": proto, "preset": "custom",
		"base_url": BASE + base_path, "model": "claude-mock",
		"api_key": "sk-ant-test-123", "temperature": 0.3,
		"timeout": 10, "max_tokens": 777, "extra_system": "ANTH_EXTRA_MARKER"
	}

func _run() -> void:
	var p = Provider.new()
	root.add_child(p)
	check(p.build_endpoint("http://relay.test", "anthropic") == "http://relay.test/v1/messages", "Anthropic root -> /v1/messages")
	check(p.build_endpoint("https://relay.test/api/anthropic/v1", "anthropic") == "https://relay.test/api/anthropic/v1/messages", "Anthropic /v1 -> /v1/messages")
	check(p.build_endpoint("https://relay.test/v1/messages", "anthropic") == "https://relay.test/v1/messages", "Anthropic full endpoint preserved")
	check(p.build_endpoint("http://relay.test/foo", "openai") == "http://relay.test/foo/v1/chat/completions", "OpenAI endpoint still works")
	check(p._is_anthropic({"protocol": "openai", "base_url": "https://relay.test/v1/messages"}), "URL ending /messages auto-detected")
	# 连接测试
	var c = cfg("anthropic", "/anthvalid")
	var r = await p.test_connection(c)
	check(bool(r.get("ok", false)) and str(r.get("message", "")).find("OK") != -1, "Anthropic test_connection: " + str(r.get("error", "")))
	# 决策
	var e = EngineScript.new()
	e.setup_game([{"name": "甲", "kind": "builtin", "provider": {}}, {"name": "乙", "kind": "builtin", "provider": {}}], {"rounds": 1, "loads_per_round": 4, "pool_mode": "single", "seed": 9})
	e.start_match()
	var view = e.get_view_for(e.current_pid)
	var r2 = await p.decide(c, view)
	check(bool(r2.get("ok", false)), "Anthropic decide valid: " + str(r2.get("error", "")))
	if bool(r2.get("ok", false)):
		check(e.validate_action(int(e.current_pid), r2.action) == "", "Anthropic action passes legal validation")
	# fenced
	check(bool((await p.decide(cfg("anthropic", "/anthfenced"), view)).get("ok", false)), "Anthropic fenced JSON parsed")
	# thinking + text blocks
	check(bool((await p.decide(cfg("anthropic", "/anththinking"), view)).get("ok", false)), "Anthropic response skips thinking block and reads text block")
	# retry
	var r4 = await p.decide(cfg("anthropic", "/anthretry"), view)
	check(bool(r4.get("ok", false)) and int(r4.get("attempts", 0)) == 2, "Anthropic invalid output repaired on second call")
	# 401
	var r5 = await p.test_connection(cfg("anthropic", "/anthunauth"))
	check(not bool(r5.get("ok", true)) and str(r5.get("error", "")).find("401") != -1 and str(r5.get("error", "")).find("mock anthropic unauthorized") != -1, "Anthropic 401 error surfaced")
	# OpenAI regression
	var r6 = await p.test_connection(cfg("openai", "/valid"))
	# 注意 /valid 端点是 OpenAI stub，按 protocol=openai 会走 /valid/v1/chat/completions
	check(bool(r6.get("ok", false)), "OpenAI connection regression")
	print("==== PROVIDER2 TESTS: %d checks, %d failures ====" % [checks, failures])
	p.queue_free()
	quit(1 if failures > 0 else 0)
