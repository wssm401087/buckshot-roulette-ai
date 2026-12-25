extends Node
## 双协议大语言模型客户端：
## - OpenAI 兼容 Chat Completions：/chat/completions
## - Anthropic Messages（含中转站 / Claude）：/v1/messages
## 两者都使用 Godot 原生 HTTPRequest，不经过浏览器，本机地址无 CORS 限制。

const Rules = preload("res://ai/ai_rules.gd")
const LogStore = preload("res://ai/ai_log_store.gd")
const ANTHROPIC_VERSION := "2023-06-01"
const EFFORT_BUDGETS := {
	"minimal": 1024, "low": 2048, "medium": 4096, "high": 8192,
	"xhigh": 12288, "max": 16384, "ultra": 24576
}
var _requests: Array = []


func cancel_all() -> void:
	for req in _requests:
		if is_instance_valid(req):
			req.cancel_request()
	_requests.clear()


func _is_anthropic(config: Dictionary) -> bool:
	var proto := str(config.get("protocol", "")).strip_edges().to_lower()
	if proto in ["anthropic", "claude", "messages", "v1/messages"]:
		return true
	var base := str(config.get("base_url", "")).strip_edges().rstrip("/")
	if base.ends_with("/messages"):
		return true
	return false


func build_endpoint(base_url: String, protocol: String = "openai") -> String:
	var s := base_url.strip_edges().rstrip("/")
	if s == "":
		return ""
	var is_anthropic := protocol.to_lower() in ["anthropic", "claude", "messages", "v1/messages"] or s.ends_with("/messages")
	if is_anthropic:
		if s.ends_with("/messages"):
			return s
		if s.ends_with("/v1"):
			return s + "/messages"
		# 中转站常见形式：https://host.com 或 https://host.com/api/anthropic
		return s + "/v1/messages"
	if s.ends_with("/chat/completions"):
		return s
	if s.ends_with("/v1") or s.ends_with("/v1beta/openai") or s.ends_with("/openai"):
		return s + "/chat/completions"
	return s + "/v1/chat/completions"


func _post_json(url: String, headers: PackedStringArray, body: Dictionary, timeout_value: int) -> Dictionary:
	var req := HTTPRequest.new()
	req.timeout = clampi(timeout_value, 5, 300)
	req.accept_gzip = true
	add_child(req)
	_requests.append(req)
	var payload_bytes := JSON.stringify(body).to_utf8_buffer()
	var err := req.request_raw(url, headers, HTTPClient.METHOD_POST, payload_bytes)
	if err != OK:
		_requests.erase(req)
		req.queue_free()
		return {"ok": false, "error": "无法发起 HTTP 请求（错误码 %d）" % err, "code": 0, "transport": false}
	var result: Array = await req.request_completed
	_requests.erase(req)
	if is_instance_valid(req):
		req.queue_free()
	var result_code := int(result[0])
	var status := int(result[1])
	if result_code != HTTPRequest.RESULT_SUCCESS:
		return {"ok": false, "error": _result_zh(result_code), "code": status, "transport": false, "result_code": result_code}
	var raw_body := ""
	if result.size() >= 4 and result[3] is PackedByteArray:
		raw_body = (result[3] as PackedByteArray).get_string_from_utf8()
	return {"ok": true, "status": status, "raw": raw_body, "transport": true}


func _get_json(url: String, headers: PackedStringArray, timeout_value: int) -> Dictionary:
	var req := HTTPRequest.new()
	req.timeout = clampi(timeout_value, 5, 300)
	req.accept_gzip = true
	add_child(req)
	_requests.append(req)
	var err := req.request_raw(url, headers, HTTPClient.METHOD_GET, PackedByteArray())
	if err != OK:
		_requests.erase(req)
		req.queue_free()
		return {"ok": false, "error": "无法发起 HTTP 请求（错误码 %d）" % err, "code": 0, "transport": false}
	var result: Array = await req.request_completed
	_requests.erase(req)
	if is_instance_valid(req):
		req.queue_free()
	var result_code := int(result[0])
	var status := int(result[1])
	if result_code != HTTPRequest.RESULT_SUCCESS:
		return {"ok": false, "error": _result_zh(result_code), "code": status, "transport": false, "result_code": result_code}
	var raw_body := ""
	if result.size() >= 4 and result[3] is PackedByteArray:
		raw_body = (result[3] as PackedByteArray).get_string_from_utf8()
	return {"ok": true, "status": status, "raw": raw_body, "transport": true}


func build_models_endpoint(base_url: String, protocol: String = "openai") -> String:
	var s := base_url.strip_edges().rstrip("/")
	if s == "":
		return ""
	var is_anth := protocol.to_lower() in ["anthropic", "claude", "messages", "v1/messages"] or s.ends_with("/messages") or s.ends_with("/v1/messages")
	if is_anth:
		if s.ends_with("/models"):
			return s
		if s.ends_with("/messages"):
			s = s.substr(0, s.length() - "/messages".length()).rstrip("/")
		if s.ends_with("/v1"):
			return s + "/models"
		if s.ends_with("/v1beta/openai") or s.ends_with("/openai"):
			s = s.substr(0, s.length() - "/openai".length()).rstrip("/")
		return s + "/v1/models"
	if s.ends_with("/models"):
		return s
	if s.ends_with("/chat/completions"):
		s = s.substr(0, s.length() - "/chat/completions".length()).rstrip("/")
	if s.ends_with("/v1") or s.ends_with("/v1beta/openai") or s.ends_with("/openai"):
		return s + "/models"
	return s + "/v1/models"


func fetch_models(config: Dictionary) -> Dictionary:
	var base_url := str(config.get("base_url", "")).strip_edges()
	if base_url == "":
		return {"ok": false, "error": "API 地址为空，无法拉取模型列表", "code": 0}
	var protocol := "anthropic" if _is_anthropic(config) else "openai"
	var url := build_models_endpoint(base_url, protocol)
	var api_key := str(config.get("api_key", "")).strip_edges()
	var headers := PackedStringArray([
		"Accept: application/json",
		"Cache-Control: no-cache"
	])
	if protocol == "anthropic":
		headers.append("anthropic-version: " + ANTHROPIC_VERSION)
		if api_key != "":
			headers.append("x-api-key: " + api_key)
			headers.append("Authorization: Bearer " + api_key)
	elif api_key != "":
		headers.append("Authorization: Bearer " + api_key)
	var resp := await _get_json(url, headers, int(config.get("timeout", 45)))
	if not bool(resp.get("ok", false)):
		return {"ok": false, "error": str(resp.get("error", "拉取模型列表失败")), "code": int(resp.get("code", 0))}
	var status := int(resp.get("status", 0))
	var raw_body := str(resp.get("raw", ""))
	var parsed = JSON.parse_string(raw_body)
	if status < 200 or status >= 300:
		var err_msg := "未知接口错误"
		if parsed is Dictionary:
			err_msg = _extract_error(parsed)
		return {"ok": false, "error": "HTTP %d：%s（接口可能不支持 /models，可手动填写模型名称）" % [status, err_msg], "code": status, "raw": raw_body.substr(0, 800)}
	var raw_items: Array = []
	if parsed is Dictionary:
		if parsed.get("data") is Array:
			raw_items = parsed["data"]
		elif parsed.get("models") is Array:
			raw_items = parsed["models"]
	elif parsed is Array:
		raw_items = parsed
	else:
		return {"ok": false, "error": "模型列表响应不是 JSON，可手动填写模型名称", "code": status, "raw": raw_body.substr(0, 400)}
	var models: Array = []
	var seen: Dictionary = {}
	for item in raw_items:
		var mid := ""
		var display := ""
		if item is String:
			mid = str(item)
		elif item is Dictionary:
			mid = str(item.get("id", item.get("name", item.get("model", ""))))
			display = str(item.get("display_name", item.get("displayName", item.get("name", ""))))
		if mid == "" or seen.has(mid):
			continue
		seen[mid] = true
		models.append({"id": mid, "display": display})
	if models.is_empty():
		return {"ok": false, "error": "接口返回了空的模型列表，可手动填写模型名称", "code": status}
	models.sort_custom(func(a, b): return str(a.id).naturalnocasecmp_to(str(b.id)) < 0)
	return {"ok": true, "models": models, "count": models.size(), "url": url, "code": status}


func chat(config: Dictionary, messages: Array) -> Dictionary:
	if _is_anthropic(config):
		return await _chat_anthropic(config, messages)
	return await _chat_openai(config, messages)


func _chat_openai(config: Dictionary, messages: Array) -> Dictionary:
	var base_url := str(config.get("base_url", "")).strip_edges()
	var model := str(config.get("model", "")).strip_edges()
	if base_url == "":
		return {"ok": false, "error": "API 地址为空", "code": 0}
	if model == "":
		return {"ok": false, "error": "模型名称为空", "code": 0}
	var url := build_endpoint(base_url, "openai")
	var headers := PackedStringArray([
		"Content-Type: application/json",
		"Accept: application/json",
		"Cache-Control: no-cache"
	])
	var api_key := str(config.get("api_key", "")).strip_edges()
	if api_key != "":
		headers.append("Authorization: Bearer " + api_key)
	var temperature := clampf(float(config.get("temperature", 0.4)), 0.0, 2.0)
	var body := {
		"model": model,
		"messages": messages,
		"temperature": temperature,
		"stream": false
	}
	var effort := str(config.get("reasoning_effort", "off")).strip_edges().to_lower()
	if effort in ["minimal", "low", "medium", "high", "xhigh", "max", "ultra"]:
		body["reasoning_effort"] = effort
	if bool(config.get("fast_mode", false)):
		body["speed"] = 1.5
	var resp := await _post_json(url, headers, body, int(config.get("timeout", 45)))
	if not bool(resp.get("ok", false)):
		resp["code"] = int(resp.get("code", resp.get("status", 0)))
		resp["status"] = resp["code"]
		return resp
	var status := int(resp.get("status", 0))
	var raw_body := str(resp.get("raw", ""))
	var parsed = JSON.parse_string(raw_body)
	if not (parsed is Dictionary):
		return {"ok": false, "error": "HTTP %d：响应不是 JSON" % status, "code": status, "raw": raw_body}
	if status < 200 or status >= 300:
		return {"ok": false, "error": "HTTP %d：%s" % [status, _extract_error(parsed)], "code": status, "raw": raw_body, "thinking": _extract_openai_thinking(parsed)}
	var choices = parsed.get("choices", [])
	if not (choices is Array) or choices.is_empty():
		if parsed.has("error"):
			return {"ok": false, "error": "接口返回错误：" + _extract_error(parsed), "code": status, "raw": raw_body}
		return {"ok": false, "error": "响应中没有 choices", "code": status, "raw": raw_body}
	var message = choices[0].get("message", {})
	var content = message.get("content", "")
	var content_text := ""
	if content is String:
		content_text = str(content)
	elif content is Array:
		for part in content:
			if part is Dictionary and str(part.get("type", "")) in ["text", "output_text"]:
				content_text += str(part.get("text", ""))
	elif content != null:
		content_text = str(content)
	var thinking_text := _extract_openai_thinking(parsed)
	if content_text.strip_edges() == "":
		return {"ok": false, "error": "模型返回了空内容", "code": status, "raw": raw_body, "thinking": thinking_text}
	return {"ok": true, "content": content_text, "thinking": thinking_text, "code": status, "raw": raw_body}


func _extract_openai_thinking(parsed: Dictionary) -> String:
	var msg: Dictionary = {}
	if parsed.get("choices") is Array and not parsed.choices.is_empty():
		var first = parsed.choices[0]
		if first is Dictionary:
			var m = first.get("message", {})
			if m is Dictionary:
				msg = m
	for source in [msg, parsed]:
		if not (source is Dictionary):
			continue
		for key in ["reasoning_content", "reasoning", "thinking"]:
			if not source.has(key):
				continue
			var val = source[key]
			if val is String and str(val).strip_edges() != "":
				return str(val)
			if val is Dictionary:
				for sub in ["summary", "text", "content", "thinking"]:
					if val.get(sub) is String and str(val[sub]).strip_edges() != "":
						return str(val[sub])
			if val is Array:
				var joined := ""
				for part in val:
					if part is String:
						joined += part
					elif part is Dictionary:
						joined += str(part.get("text", part.get("thinking", part.get("summary", ""))))
				if joined.strip_edges() != "":
					return joined
	if msg.get("content") is Array:
		var t := ""
		for part in msg["content"]:
			if part is Dictionary and str(part.get("type", "")) in ["thinking", "reasoning", "reasoning_text", "summary_text"]:
				t += str(part.get("thinking", part.get("text", "")))
		if t.strip_edges() != "":
			return t
	return ""


func _chat_anthropic(config: Dictionary, messages: Array) -> Dictionary:
	var base_url := str(config.get("base_url", "")).strip_edges()
	var model := str(config.get("model", "")).strip_edges()
	if base_url == "":
		return {"ok": false, "error": "API 地址为空", "code": 0}
	if model == "":
		return {"ok": false, "error": "模型名称为空", "code": 0}
	var url := build_endpoint(base_url, "anthropic")
	var api_key := str(config.get("api_key", "")).strip_edges()
	var headers := PackedStringArray([
		"Content-Type: application/json",
		"Accept: application/json",
		"Cache-Control: no-cache",
		"anthropic-version: " + ANTHROPIC_VERSION
	])
	if api_key != "":
		headers.append("x-api-key: " + api_key)
		# 很多中转站也接受/要求 OpenAI 风格的 Bearer，同时附带以提高兼容性。
		headers.append("Authorization: Bearer " + api_key)
	# Anthropic Messages 的 system 是顶层字段，messages 只放 user / assistant。
	var system_parts: Array = []
	var anth_messages: Array = []
	for m in messages:
		if not (m is Dictionary):
			continue
		var role := str(m.get("role", "user"))
		var content := str(m.get("content", ""))
		if role == "system":
			if content != "":
				system_parts.append(content)
		elif role == "assistant":
			anth_messages.append({"role": "assistant", "content": content})
		else:
			anth_messages.append({"role": "user", "content": content})
	if anth_messages.is_empty():
		anth_messages.append({"role": "user", "content": "请继续。"})
	var max_tokens := clampi(int(config.get("max_tokens", 1024)), 64, 32768)
	var temperature := clampf(float(config.get("temperature", 0.4)), 0.0, 1.0)
	var body := {
		"model": model,
		"max_tokens": max_tokens,
		"messages": anth_messages,
		"temperature": temperature,
		"stream": false
	}
	if not system_parts.is_empty():
		body["system"] = "\n\n".join(system_parts)
	var effort := str(config.get("reasoning_effort", "off")).strip_edges().to_lower()
	if EFFORT_BUDGETS.has(effort):
		var budget := int(EFFORT_BUDGETS[effort])
		if budget >= max_tokens:
			max_tokens = mini(budget + 1024, 32768)
			body["max_tokens"] = max_tokens
		body["thinking"] = {"type": "enabled", "budget_tokens": budget}
		# Anthropic 扩展思考要求 temperature=1。
		body["temperature"] = 1.0
	if bool(config.get("fast_mode", false)):
		body["speed"] = 1.5
	var resp := await _post_json(url, headers, body, int(config.get("timeout", 45)))
	if not bool(resp.get("ok", false)):
		resp["code"] = int(resp.get("code", resp.get("status", 0)))
		resp["status"] = resp["code"]
		return resp
	var status := int(resp.get("status", 0))
	var raw_body := str(resp.get("raw", ""))
	var parsed = JSON.parse_string(raw_body)
	if not (parsed is Dictionary):
		return {"ok": false, "error": "HTTP %d：响应不是 JSON" % status, "code": status, "raw": raw_body}
	if status < 200 or status >= 300:
		return {"ok": false, "error": "HTTP %d：%s" % [status, _extract_error(parsed)], "code": status, "raw": raw_body, "thinking": _extract_anthropic_thinking(parsed)}
	var content_text := _extract_anthropic_content(parsed)
	var thinking_text := _extract_anthropic_thinking(parsed)
	# 少数中转站即使 /v1/messages 也返回 OpenAI choices 格式，做兼容回退。
	if content_text.strip_edges() == "" and parsed.get("choices") is Array and not parsed.choices.is_empty():
		var msg = parsed.choices[0].get("message", {})
		var c = msg.get("content", "")
		if c is String:
			content_text = str(c)
		elif c is Array:
			for part in c:
				if part is Dictionary:
					content_text += str(part.get("text", ""))
	if content_text.strip_edges() == "":
		if parsed.has("error"):
			return {"ok": false, "error": "接口返回错误：" + _extract_error(parsed), "code": status, "raw": raw_body, "thinking": thinking_text}
		return {"ok": false, "error": "Messages 响应中没有可用的 text 内容", "code": status, "raw": raw_body, "thinking": thinking_text}
	return {"ok": true, "content": content_text, "thinking": thinking_text, "code": status, "raw": raw_body}


func _extract_anthropic_thinking(parsed: Dictionary) -> String:
	var content = parsed.get("content", null)
	if not (content is Array):
		return ""
	var out := ""
	for block in content:
		if block is Dictionary and str(block.get("type", "")) in ["thinking", "redacted_thinking"]:
			if out != "":
				out += "\n\n"
			var t = block.get("thinking", "")
			if t is String and str(t) != "":
				out += str(t)
			elif block.has("data"):
				out += "[redacted thinking block]"
	return out


func _extract_anthropic_content(parsed: Dictionary) -> String:
	var content = parsed.get("content", null)
	if content is String:
		return str(content)
	if content is Array:
		var text := ""
		for block in content:
			if block is Dictionary:
				var block_type := str(block.get("type", ""))
				if block_type in ["text", "output_text", ""]:
					var t = block.get("text", "")
					if t is Dictionary:
						t = t.get("value", "")
					if t != null:
						text += str(t)
			elif block is String:
				text += str(block)
		return text
	# 极少数中转站把文本放在顶层 text / completion 字段。
	var top_text = parsed.get("text", parsed.get("completion", null))
	if top_text is String:
		return str(top_text)
	return ""


func _extract_error(parsed: Dictionary) -> String:
	var e = parsed.get("error", null)
	if e is Dictionary:
		for k in ["message", "msg", "detail", "type", "code"]:
			if e.has(k) and e[k] != null and str(e[k]) != "":
				return str(e[k])
		return JSON.stringify(e)
	if e is String and str(e) != "":
		return str(e)
	for k in ["message", "msg", "detail", "error_msg"]:
		if parsed.has(k) and parsed[k] != null and str(parsed[k]) != "":
			return str(parsed[k])
	return "未知接口错误"


func _result_zh(code: int) -> String:
	match code:
		HTTPRequest.RESULT_SUCCESS:
			return "成功"
		HTTPRequest.RESULT_CANT_CONNECT:
			return "连接失败（请检查地址、端口与本地服务是否启动）"
		HTTPRequest.RESULT_CANT_RESOLVE:
			return "域名解析失败"
		HTTPRequest.RESULT_CONNECTION_ERROR:
			return "连接错误"
		HTTPRequest.RESULT_TLS_HANDSHAKE_ERROR:
			return "TLS 握手失败"
		HTTPRequest.RESULT_NO_RESPONSE:
			return "服务器没有响应"
		HTTPRequest.RESULT_BODY_SIZE_LIMIT_EXCEEDED:
			return "响应体过大"
		HTTPRequest.RESULT_REQUEST_FAILED:
			return "请求失败"
		HTTPRequest.RESULT_DOWNLOAD_FILE_CANT_OPEN:
			return "无法写入响应文件"
		HTTPRequest.RESULT_REDIRECT_LIMIT_REACHED:
			return "重定向次数过多"
		HTTPRequest.RESULT_TIMEOUT:
			return "请求超时"
		_:
			return "HTTP 请求失败（结果码 %d）" % code


func extract_json_object(text: String) -> Dictionary:
	var s := text.strip_edges()
	var start := s.find("{")
	if start == -1:
		return {}
	var depth := 0
	var in_string := false
	var escaped := false
	for i in range(start, s.length()):
		var ch := s.substr(i, 1)
		if in_string:
			if escaped:
				escaped = false
			elif ch == "\\":
				escaped = true
			elif ch == "\"":
				in_string = false
		else:
			if ch == "\"":
				in_string = true
			elif ch == "{":
				depth += 1
			elif ch == "}":
				depth -= 1
				if depth == 0:
					var part := s.substr(start, i - start + 1)
					var json_parser := JSON.new()
					if json_parser.parse(part) == OK and json_parser.data is Dictionary:
						return json_parser.data
					return {}
	return {}


func match_legal_action(parsed: Variant, legal: Array) -> Dictionary:
	var obj: Dictionary = {}
	if parsed is Dictionary:
		obj = parsed
		if obj.get("action") is Dictionary:
			obj = obj["action"]
	var action_name := str(obj.get("action", ""))
	var item := str(obj.get("item", ""))
	var target_id := -999
	var inner_id := -999
	var steal := str(obj.get("steal_item", ""))
	if obj.has("target_id") and obj["target_id"] != null and str(obj["target_id"]) != "":
		if not _is_int_like(obj["target_id"]):
			return {}
		target_id = int(obj["target_id"])
	if obj.has("inner_target_id") and obj["inner_target_id"] != null and str(obj["inner_target_id"]) != "":
		if not _is_int_like(obj["inner_target_id"]):
			return {}
		inner_id = int(obj["inner_target_id"])
	var got := "%s|%s|%d|%s|%d" % [action_name, item, target_id, steal, inner_id]
	for a in legal:
		var want := "%s|%s|%d|%s|%d" % [
			str(a.get("action", "")), str(a.get("item", "")),
			int(a.get("target_id", -999)), str(a.get("steal_item", "")),
			int(a.get("inner_target_id", -999))
		]
		if got == want:
			var out: Dictionary = a.duplicate()
			if obj.has("say"):
				out["say"] = Rules.sanitize_say(obj["say"])
			return out
	return {}


func _is_int_like(v: Variant) -> bool:
	if v is int or v is float:
		return true
	var s := str(v)
	if s == "":
		return false
	for i in range(s.length()):
		var c := s.substr(i, 1)
		if c < "0" or c > "9":
			if i == 0 and c == "-" and s.length() > 1:
				continue
			return false
	return true


func decide(config: Dictionary, view: Dictionary) -> Dictionary:
	var legal: Array = view.get("legal_actions", [])
	if legal.is_empty():
		return {"ok": false, "error": "当前没有合法动作"}
	var system_prompt := Rules.build_system_prompt(view)
	var extra_prompt := str(config.get("extra_system", "")).strip_edges()
	if extra_prompt != "":
		system_prompt += "\n\n【玩家自定义补充设定】\n" + extra_prompt
	var user_prompt := Rules.build_user_prompt(view)
	var messages: Array = [
		{"role": "system", "content": system_prompt},
		{"role": "user", "content": user_prompt}
	]
	var entry := {
		"time": Time.get_datetime_string_from_system(false, true),
		"round": int(view.get("round", {}).get("current_round", 1)),
		"actor": int(view.get("self", {}).get("id", -1)),
		"actor_name": str(view.get("self", {}).get("name", "")),
		"model": str(config.get("model", "")),
		"protocol": "anthropic" if _is_anthropic(config) else "openai",
		"endpoint": build_endpoint(str(config.get("base_url", "")), "anthropic" if _is_anthropic(config) else "openai"),
		"effort": str(config.get("reasoning_effort", "off")),
		"fast_mode": bool(config.get("fast_mode", false)),
		"temperature": float(config.get("temperature", 0.4)),
		"max_tokens": int(config.get("max_tokens", 1024)),
		"attempts": [],
		"success": false,
		"final_error": "",
		"applied": false,
		"fallback_used": false,
		"fallback_reason": ""
	}
	var last_error := "未知错误"
	for attempt in range(2):
		var input_snapshot: Array = messages.duplicate(true)
		var resp := await chat(config, messages)
		var rec := {
			"attempt": attempt + 1,
			"time": Time.get_datetime_string_from_system(false, true),
			"request_messages": input_snapshot,
			"http_status": int(resp.get("code", resp.get("status", 0))),
			"http_ok": bool(resp.get("ok", false)),
			"content": str(resp.get("content", "")),
			"thinking": str(resp.get("thinking", "")),
			"raw": str(resp.get("raw", "")),
			"error": str(resp.get("error", "")),
			"accepted": false,
			"validation_error": ""
		}
		if not bool(resp.get("ok", false)):
			entry.attempts.append(rec)
			entry.success = false
			entry.final_error = str(resp.get("error", "API 请求失败"))
			LogStore.add_llm_call(entry)
			return {"ok": false, "error": str(resp.get("error", "API 请求失败")), "attempts": attempt + 1, "llm_call_id": int(entry.get("id", 0)), "http_status": int(rec.http_status)}
		var content := str(resp.get("content", ""))
		var parsed := extract_json_object(content)
		var action := {}
		if parsed.is_empty():
			last_error = "模型输出不是可解析的 JSON 对象"
		else:
			action = match_legal_action(parsed, legal)
			if not action.is_empty():
				rec.accepted = true
				entry.attempts.append(rec)
				entry.success = true
				entry.final_error = ""
				LogStore.add_llm_call(entry)
				return {"ok": true, "action": action, "attempts": attempt + 1, "raw_content": content, "thinking": str(resp.get("thinking", "")), "llm_call_id": int(entry.get("id", 0)), "http_status": int(rec.http_status)}
			last_error = "模型给出的动作不在 legal_actions 中"
		rec.validation_error = last_error
		entry.attempts.append(rec)
		if attempt == 0:
			messages.append({"role": "assistant", "content": content.substr(0, 2000)})
			messages.append({"role": "user", "content": Rules.build_repair_prompt(last_error)})
	entry.success = false
	entry.final_error = last_error + "（已重试 1 次）"
	LogStore.add_llm_call(entry)
	return {"ok": false, "error": last_error + "（已重试 1 次）", "attempts": 2, "llm_call_id": int(entry.get("id", 0))}


func test_connection(config: Dictionary) -> Dictionary:
	var messages: Array = [
		{"role": "system", "content": "你是一个连接测试助手。"},
		{"role": "user", "content": "请只回复：OK"}
	]
	var resp := await chat(config, messages)
	if not bool(resp.get("ok", false)):
		return {"ok": false, "error": str(resp.get("error", "连接失败"))}
	return {"ok": true, "message": str(resp.get("content", "")).substr(0, 80)}
