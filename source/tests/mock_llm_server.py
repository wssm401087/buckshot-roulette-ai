import json, os, sys, threading, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

LOG_PATH = os.path.join(os.path.dirname(os.path.abspath(__file__)), "mock_llm_requests.json")
REQUESTS = []
COUNTS = {}
LOCK = threading.Lock()


def save_log():
    with open(LOG_PATH, "w", encoding="utf-8") as f:
        json.dump(REQUESTS, f, ensure_ascii=False, indent=2)


def extract_view(messages):
    for msg in messages:
        if msg.get("role") != "user":
            continue
        c = msg.get("content", "")
        if "legal_actions" not in c:
            continue
        start = c.find("{")
        if start == -1:
            continue
        try:
            obj, _ = json.JSONDecoder().raw_decode(c[start:])
            if isinstance(obj, dict) and "legal_actions" in obj:
                return obj
        except Exception:
            pass
    return None


def choose_action(messages):
    view = extract_view(messages)
    if not view:
        return {"action": "shoot", "target_id": 1, "say": "测试动作"}
    legal = view.get("legal_actions", [])
    if not legal:
        return {"action": "shoot", "target_id": 1}
    # 优先使用一个道具以测试多种动作，否则取第一个合法动作。
    act = legal[0]
    for a in legal:
        if a.get("action") == "use_item":
            act = a
            break
    out = dict(act)
    out["say"] = "来自模拟 LLM 的动作"
    return out


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, fmt, *args):
        return

    def _send(self, status, obj):
        data = json.dumps(obj, ensure_ascii=False).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_OPTIONS(self):
        with LOCK:
            REQUESTS.append({"method": "OPTIONS", "path": self.path, "headers": dict(self.headers), "body": None})
            save_log()
        self._send(204, {})

    def do_GET(self):
        headers_lower = {k.lower(): v for k, v in self.headers.items()}
        with LOCK:
            REQUESTS.append({"method": "GET", "path": self.path, "headers": headers_lower, "body": None})
            save_log()
        if self.path.startswith("/unauth/"):
            self._send(401, {"error": {"message": "mock unauthorized"}})
            return
        if self.path.startswith("/anthunauth/"):
            self._send(401, {"type": "error", "error": {"type": "authentication_error", "message": "mock anthropic unauthorized"}})
            return
        if self.path.startswith("/empty/"):
            self._send(200, {"object": "list", "data": []})
            return
        if self.path.startswith("/anth"):
            self._send(200, {
                "data": [
                    {"id": "claude-sonnet-4-5", "display_name": "Claude Sonnet 4.5", "type": "model"},
                    {"id": "claude-haiku-4-5", "display_name": "Claude Haiku 4.5", "type": "model"},
                    {"id": "claude-opus-4-1", "display_name": "Claude Opus 4.1", "type": "model"},
                ],
                "has_more": False,
            })
            return
        self._send(200, {
            "object": "list",
            "data": [
                {"id": "gpt-4o-mini", "object": "model"},
                {"id": "deepseek-chat", "object": "model"},
                {"id": "qwen2.5:7b", "object": "model"},
            ],
        })

    def _handle_anthropic(self, body, count):
        if self.path.startswith("/anthunauth/"):
            self._send(401, {"type": "error", "error": {"type": "authentication_error", "message": "mock anthropic unauthorized"}})
            return
        msgs = body.get("messages", [])
        is_test = any("请只回复：OK" in str(m.get("content", "")) for m in msgs)
        if is_test:
            text = "OK"
        elif self.path.startswith("/anthretry/") and count == 1:
            text = "这次故意不输出 JSON"
        else:
            action = choose_action(msgs)
            text = json.dumps(action, ensure_ascii=False)
            if self.path.startswith("/anthfenced/"):
                text = "```json\n" + text + "\n```"
        blocks = [{"type": "text", "text": text}]
        if self.path.startswith("/anththinking/"):
            blocks = [{"type": "thinking", "thinking": "internal reasoning only"}, {"type": "text", "text": text}]
        self._send(200, {
            "id": "msg_mock", "type": "message", "role": "assistant",
            "model": body.get("model", "claude-mock"),
            "content": blocks,
            "stop_reason": "end_turn", "stop_sequence": None,
            "usage": {"input_tokens": 12, "output_tokens": 20},
        })

    def do_POST(self):
        n = int(self.headers.get("Content-Length", "0"))
        raw = self.rfile.read(n).decode("utf-8", "replace")
        try:
            body = json.loads(raw)
        except Exception:
            body = {"_raw": raw}
        headers_lower = {k.lower(): v for k, v in self.headers.items()}
        with LOCK:
            REQUESTS.append({"method": "POST", "path": self.path, "headers": headers_lower, "body": body})
            save_log()
            COUNTS[self.path] = COUNTS.get(self.path, 0) + 1
            count = COUNTS[self.path]
        if self.path.endswith("/messages"):
            return self._handle_anthropic(body, count)
        if self.path.startswith("/unauth/"):
            self._send(401, {"error": {"message": "mock unauthorized"}})
            return
        if self.path.startswith("/servererror/"):
            self._send(500, {"error": {"message": "mock server error"}})
            return
        messages = body.get("messages", [])
        is_test = any("连接测试助手" in str(m.get("content", "")) for m in messages)
        if is_test:
            content = "OK"
        elif self.path.startswith("/retry/") and count == 1:
            content = "我先想一想，不给你 JSON。"
        elif self.path.startswith("/badjson/"):
            content = "```json\n{not valid}\n```"
        elif self.path.startswith("/nullcontent/"):
            self._send(200, {"choices": [{"message": {"role": "assistant", "content": None}}]})
            return
        elif self.path.startswith("/slow/"):
            time.sleep(3.5)
            action = choose_action(messages)
            content = json.dumps(action, ensure_ascii=False)
        else:
            action = choose_action(messages)
            content = json.dumps(action, ensure_ascii=False)
            if self.path.startswith("/fenced/"):
                content = "```json\n" + content + "\n```"
        self._send(200, {
            "id": "mock-chatcmpl",
            "object": "chat.completion",
            "model": body.get("model", "mock-model"),
            "choices": [{"index": 0, "message": {"role": "assistant", "content": content}, "finish_reason": "stop"}],
            "usage": {"prompt_tokens": 10, "completion_tokens": 10, "total_tokens": 20},
        })


def main():
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 18765
    with open(LOG_PATH, "w", encoding="utf-8") as f:
        json.dump([], f)
    server = ThreadingHTTPServer(("127.0.0.1", port), Handler)
    print(f"MOCK_LLM_READY {port}", flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        save_log()


if __name__ == "__main__":
    main()
