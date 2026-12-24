extends SceneTree
const Provider = preload("res://ai/ai_provider.gd")
func _initialize() -> void: call_deferred("_run")
func _run() -> void:
	var p = Provider.new(); root.add_child(p)
	var base := {"base_url": "http://127.0.0.1:18765/valid", "model": "gpt-test", "api_key": "k", "timeout": 10, "max_tokens": 1024, "fast_mode": true, "temperature": 0.4}
	var c1 = base.duplicate(); c1["protocol"] = "openai"; c1["reasoning_effort"] = "high"
	var r1 = await p.chat(c1, [{"role":"user","content":"hi"}])
	print("openai ", r1.get("ok", false), " ", r1.get("error", ""))
	var c2 = base.duplicate(); c2["protocol"] = "anthropic"; c2["base_url"] = "http://127.0.0.1:18765/anthvalid"; c2["reasoning_effort"] = "xhigh"
	var r2 = await p.chat(c2, [{"role":"system","content":"sys"},{"role":"user","content":"hi"}])
	print("anthropic ", r2.get("ok", false), " ", r2.get("error", ""))
	var c3 = base.duplicate(); c3["protocol"] = "openai"; c3["reasoning_effort"] = "off"; c3["fast_mode"] = false; c3["base_url"] = "http://127.0.0.1:18765/valid"
	var r3 = await p.chat(c3, [{"role":"user","content":"hi"}])
	print("off ", r3.get("ok", false), " ", r3.get("error", ""))
	p.queue_free(); quit(0)
