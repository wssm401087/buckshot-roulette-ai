extends SceneTree
const Provider = preload("res://ai/ai_provider.gd")
const LogStore = preload("res://ai/ai_log_store.gd")
var failures := 0
func check(c: bool, label: String) -> void:
	if c: print("PASS: " + label)
	else:
		failures += 1
		printerr("FAIL: " + label)
func _initialize() -> void:
	var p = Provider.new(); root.add_child(p)
	check(p._extract_openai_thinking({"choices":[{"message":{"reasoning_content":"OPENAI_THINK"}}]}) == "OPENAI_THINK", "OpenAI reasoning_content extracted")
	check(p._extract_openai_thinking({"choices":[{"message":{"content":[{"type":"thinking","thinking":"ARRAY_THINK"}]}}]}) == "ARRAY_THINK", "OpenAI content thinking block extracted")
	check(p._extract_anthropic_thinking({"content":[{"type":"thinking","thinking":"ANTH_THINK"},{"type":"text","text":"ok"}]}) == "ANTH_THINK", "Anthropic thinking block extracted")
	LogStore.clear_all()
	LogStore.begin_match({"mode":"multi_ai","rounds":1})
	LogStore.register_player(1,"模型甲","llm","mock-model","openai")
	LogStore.register_player(3,"真人乙","human","","")
	LogStore.note_round_start(1)
	LogStore.note_item_use(1,3,false,1)
	LogStore.note_item_secondary(1,3,3,1)
	LogStore.note_shoot(1,3,"live",2,true,1)
	var call = {"actor":1,"round":1,"model":"mock-model","protocol":"openai","effort":"high","fast_mode":true,"attempts":[{"attempt":1,"request_messages":[{"role":"system","content":"sys"}],"http_status":200,"http_ok":true,"content":"{\"action\":\"shoot\"}","thinking":"THINK","raw":"{}","accepted":true,"validation_error":""}],"success":true}
	var cid = LogStore.add_llm_call(call)
	LogStore.mark_llm_outcome(cid, {"applied":true,"fallback_used":false,"fallback_reason":""})
	LogStore.note_item_use(3,2,false,1)
	LogStore.note_shoot(3,3,"blank",1,false,1)
	LogStore.note_round_end(1,3)
	LogStore.finish_match("测试结束")
	var m = LogStore.latest_match()
	check(m.rounds.size() == 1 and m.rounds[0].turns.size() == 2, "two turns recorded for different actors")
	var t1 = m.rounds[0].turns[0]
	check(t1.actions.size() == 2 and str(t1.actions[0].text).find("干扰器") != -1 and str(t1.actions[0].get("target_name","")) == "真人乙", "item + target recorded")
	check(t1.actions[1].type == "shoot" and t1.actions[1].target == 3 and t1.actions[1].damage == 2 and t1.actions[1].sawed, "shoot target/sawed damage recorded")
	check(m.llm_calls.size() == 1 and m.llm_calls[0].applied == true and m.llm_calls[0].attempts[0].thinking == "THINK", "LLM call outcome, input/output and thinking recorded")
	check(m.rounds[0].winner_name == "真人乙" and m.finished == true, "round winner and finish recorded")
	var human_turn = m.rounds[0].turns[1]
	check(human_turn.kind == "human" and human_turn.actions[0].item == "magnifier" and human_turn.actions[1].shell == "blank", "human action recorded without LLM")
	LogStore.clear_all()
	check(LogStore.matches.is_empty() and LogStore.current.is_empty(), "clear_all releases in-memory logs")
	print("==== LOG TESTS: %s ====" % ("OK" if failures == 0 else ("%d failures" % failures)))
	p.queue_free(); quit(1 if failures > 0 else 0)
