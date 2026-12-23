extends SceneTree
const Provider = preload("res://ai/ai_provider.gd")
const BASE := "http://127.0.0.1:18765"
var failures := 0
var checks := 0
func check(c: bool, label: String) -> void:
	checks += 1
	if c: print("PASS: " + label)
	else:
		failures += 1
		printerr("FAIL: " + label)
func cfg(proto: String, path: String) -> Dictionary:
	return {"protocol": proto, "base_url": BASE + path, "api_key": "sk-models-test", "timeout": 10}
func _initialize() -> void: call_deferred("_run")
func _run() -> void:
	var p = Provider.new(); root.add_child(p)
	check(p.build_models_endpoint("https://relay.test", "openai") == "https://relay.test/v1/models", "OpenAI models endpoint from root")
	check(p.build_models_endpoint("https://relay.test/v1/chat/completions", "openai") == "https://relay.test/v1/models", "OpenAI models endpoint strips chat/completions")
	check(p.build_models_endpoint("https://relay.test/api/anthropic/v1/messages", "anthropic") == "https://relay.test/api/anthropic/v1/models", "Anthropic models endpoint strips /messages")
	var r1 = await p.fetch_models(cfg("openai", "/valid"))
	check(bool(r1.get("ok", false)) and int(r1.get("count", 0)) == 3, "OpenAI fetch_models returns 3: " + str(r1.get("error", "")))
	if bool(r1.get("ok", false)):
		var ids = []
		for m in r1.models: ids.append(str(m.id))
		check("gpt-4o-mini" in ids and "deepseek-chat" in ids, "OpenAI model ids parsed")
	var r2 = await p.fetch_models(cfg("anthropic", "/anthvalid"))
	check(bool(r2.get("ok", false)) and int(r2.get("count", 0)) == 3, "Anthropic fetch_models returns 3: " + str(r2.get("error", "")))
	if bool(r2.get("ok", false)):
		var ids2 = []
		for m in r2.models: ids2.append(str(m.id))
		check("claude-sonnet-4-5" in ids2 and str(r2.url).ends_with("/v1/models"), "Anthropic ids and URL parsed")
		check(str(r2.models[0].display) != "", "Anthropic display_name parsed")
	var r3 = await p.fetch_models(cfg("openai", "/unauth"))
	check(not bool(r3.get("ok", true)) and str(r3.get("error", "")).find("401") != -1, "OpenAI models 401 surfaced")
	var r4 = await p.fetch_models(cfg("anthropic", "/anthunauth"))
	check(not bool(r4.get("ok", true)) and str(r4.get("error", "")).find("401") != -1, "Anthropic models 401 surfaced")
	var r5 = await p.fetch_models(cfg("openai", "/empty"))
	check(not bool(r5.get("ok", true)) and str(r5.get("error", "")).find("空") != -1, "Empty model list gives friendly error")
	var r6 = await p.fetch_models({"protocol": "openai", "base_url": "", "api_key": ""})
	check(not bool(r6.get("ok", true)) and str(r6.get("error", "")).find("API") != -1, "Empty URL rejected before request")
	print("==== MODELS TESTS: %d checks, %d failures ====" % [checks, failures])
	p.queue_free(); quit(1 if failures > 0 else 0)
