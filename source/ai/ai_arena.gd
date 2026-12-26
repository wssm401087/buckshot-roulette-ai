extends Control
## Buckshot Roulette AI 竞技场：主菜单、房间设置、LLM 配置与对局 UI。

const Rules = preload("res://ai/ai_rules.gd")
const GameEngine = preload("res://ai/ai_game.gd")
const BuiltinAI = preload("res://ai/ai_builtin.gd")
const LLMProvider = preload("res://ai/ai_provider.gd")
const LogStore = preload("res://ai/ai_log_store.gd")

const SETTINGS_PATH := "user://ai_arena_settings.json"
const MODE_HUMAN_AI := "human_vs_ai"
const MODE_AI_AI := "ai_vs_ai_single"
const MODE_MULTI := "multi_ai"
const MODE_META := [
	{"key": MODE_HUMAN_AI, "title": "单人 · 人机对战", "sub": "你 vs 1 名 AI", "desc": "原版 3D 双人桌：你亲自操作原版角色，1 名 AI 对手用内置机制或大语言模型控制原版角色。"},
	{"key": MODE_AI_AI, "title": "单人 · AI 对抗", "sub": "2 名 AI 自动对局，你观战", "desc": "原版 3D 双人桌：两名原版角色都由 AI 操控，使用原版模型、动画、镜头与界面，你观看对战。"},
	{"key": MODE_MULTI, "title": "多人 · AI 房", "sub": "2–4 人；房主可为人或 AI", "desc": "原版 3D 多人桌：2–4 名原版角色；房主可亲自操作、其余由 AI 控制，也可全部交给 AI 并观战。"}
]
const PRESETS := {
	"ollama": {"label": "Ollama 本地", "base_url": "http://127.0.0.1:11434/v1", "model": "qwen2.5:7b"},
	"lmstudio": {"label": "LM Studio 本地", "base_url": "http://127.0.0.1:1234/v1", "model": "local-model"},
	"openai": {"label": "OpenAI 官方", "base_url": "https://api.openai.com/v1", "model": "gpt-4o-mini"},
	"deepseek": {"label": "DeepSeek 官方", "base_url": "https://api.deepseek.com/v1", "model": "deepseek-chat"},
	"custom": {"label": "自定义 / 中转站（OpenAI 或 Anthropic）", "base_url": "", "model": ""}
}
const PRESET_ORDER := ["ollama", "lmstudio", "openai", "deepseek", "custom"]
const EFFORT_LEVELS := ["Off", "Minimal", "Low", "Medium", "High", "XHigh", "Max", "Ultra"]

var C_BG = Color(0.035, 0.048, 0.043)
var C_PANEL = Color(0.075, 0.100, 0.088)
var C_PANEL2 = Color(0.105, 0.139, 0.120)
var C_INPUT = Color(0.045, 0.065, 0.056)
var C_BORDER = Color(0.20, 0.27, 0.23)
var C_ACCENT = Color(0.84, 1.0, 0.32)
var C_ACCENT_DIM = Color(0.19, 0.25, 0.12)
var C_TEXT = Color(0.93, 0.95, 0.92)
var C_MUTED = Color(0.59, 0.66, 0.61)
var C_RED = Color(1.0, 0.37, 0.37)
var C_BLUE = Color(0.43, 0.68, 1.0)
var C_TEAL = Color(0.44, 0.86, 0.72)
var C_ORANGE = Color(1.0, 0.69, 0.36)
var PLAYER_COLORS = [Color(0.84, 1.0, 0.32), Color(1.0, 0.52, 0.45), Color(0.48, 0.75, 1.0), Color(0.90, 0.64, 1.0)]

var ui_theme: Theme
var game_font: SystemFont
var screen_root: Control
var settings: Dictionary = {}
var screen: String = "setup"
var engine = null
var provider: Node = null

var name_edits: Dictionary = {}
var provider_opts: Dictionary = {}
var config_overlay: Control = null
var custom_overlay: Control = null
var custom_controls: Dictionary = {}
var config_editing_seat: int = -1
var config_controls: Dictionary = {}
var log_overlay: Control = null
var log_body_v: VBoxContainer = null
var log_match_opt: OptionButton = null
var log_match_order: Array = []
var picker_overlay: Control = null
var rounds_spin: SpinBox
var loads_opt: OptionButton
var speed_slider: HSlider
var speed_value_label: Label
var mode_desc_label: Label

var game_token: int = 0
var active_drive_token: int = -1
var game_ui: Dictionary = {}
var game_speed: float = 1.0
var game_rounds: int = 3
var game_loads: int = 4
var current_thinking: String = ""
var _token_seq: int = 0
var _toast_seq: int = 0
var _last_player_cfgs: Array = []
var _last_options: Dictionary = {}


func _ready() -> void:
	TranslationServer.set_locale("ZHS")
	_install_text_input_keys()
	_ensure_mouse_cursor_visible()
	get_window().min_size = Vector2i(960, 540)
	provider = LLMProvider.new()
	provider.name = "LLMProvider"
	add_child(provider)
	_reset_online_identity()
	_load_settings()
	_build_theme()
	theme = ui_theme
	var bg := ColorRect.new()
	bg.color = C_BG
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bg)
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var top_glow := ColorRect.new()
	top_glow.color = Color(0.84, 1.0, 0.32, 0.04)
	top_glow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(top_glow)
	top_glow.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	top_glow.offset_bottom = 130
	screen_root = Control.new()
	add_child(screen_root)
	screen_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_ensure_window_visible.call_deferred()
	_show_setup()
	print("[AI Arena] 中文 AI 竞技场已就绪")
	_maybe_test_autostart.call_deferred()


func _process(_delta: float) -> void:
	# 原版多人 3D 场景在游玩时会用 Input.set_mouse_mode(HIDDEN) 隐藏系统鼠标，
	# 并把自定义准星设为全局光标；返回配置页后这些是全局状态，必须主动恢复。
	# 配置页始终强制显示系统箭头光标，避免“有时鼠标不见了”。
	if screen == "setup" and DisplayServer.get_name() != "headless":
		if Input.get_mouse_mode() != Input.MOUSE_MODE_VISIBLE:
			Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)


func _ensure_mouse_cursor_visible() -> void:
	if DisplayServer.get_name() == "headless":
		return
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	Input.set_custom_mouse_cursor(null, Input.CURSOR_ARROW, Vector2.ZERO)


func _maybe_test_autostart() -> void:
	# 本地自动化验证入口（普通启动不会触发）：在命令行 `--` 后传入 --ai-test=ai4 / ai2 / human2。
	var test_mode := ""
	for arg in OS.get_cmdline_user_args():
		if str(arg).begins_with("--ai-test="):
			test_mode = str(arg).substr(str(arg).find("=") + 1)
	if test_mode == "":
		return
	settings.speed = 0.25
	settings.rounds = 1
	if test_mode == "ai4":
		settings.mode_key = MODE_MULTI
		settings.multi_count = 4
		settings.multi_host_human = false
		settings.names = ["测试玩家甲🚀", "TestBot_Beta", "AI 丙·任意长名字", "丁"]
	elif test_mode == "ai2":
		settings.mode_key = MODE_AI_AI
		settings.names = ["内置阿尔法", "内置贝塔"]
	elif test_mode == "human2":
		settings.mode_key = MODE_HUMAN_AI
		settings.names = ["人类玩家", "AI 对手"]
	else:
		return
	for i in range(4):
		settings.configs[i] = _default_seat_cfg()
	_show_setup()
	await get_tree().process_frame
	await get_tree().process_frame
	_on_start_pressed()


func _reset_online_identity() -> void:
	# 从原版 3D 房返回配置页时恢复原版在线身份，避免影响"原版游戏"入口。
	GlobalVariables.mp_debugging = false
	GlobalVariables.ai_local_enabled = false
	GlobalVariables.skipping_intro = false
	GlobalVariables.timeouts_enabled = false
	GlobalVariables.debug_round_index_to_end_game_at = 2
	GlobalVariables.printing_packets = true
	GlobalVariables.mp_printing_to_console = true
	GlobalSteam.HOST_ID = 0
	GlobalSteam.LOBBY_ID = 0
	GlobalSteam.LOBBY_MEMBERS = []
	if Engine.has_singleton("Steam"):
		var steam_singleton = Engine.get_singleton("Steam")
		if steam_singleton != null:
			GlobalSteam.ONLINE = bool(steam_singleton.loggedOn())
			GlobalSteam.STEAM_ID = int(steam_singleton.getSteamID())
			GlobalSteam.STEAM_NAME = str(steam_singleton.getPersonaName())


func _install_text_input_keys() -> void:
	# 原版 project.godot 把 ui_text_* 内置动作序列化成了空事件列表，
	# 导致 LineEdit / TextEdit 只能输入字符，退格、Delete、方向键和全选全部失效。
	# 这里按 Godot 默认文本编辑键位补回，不影响游戏内其它按键。
	var specs: Array = [
		["ui_text_backspace", KEY_BACKSPACE, false, false],
		["ui_text_delete", KEY_DELETE, false, false],
		["ui_text_caret_left", KEY_LEFT, false, false],
		["ui_text_caret_right", KEY_RIGHT, false, false],
		["ui_text_caret_up", KEY_UP, false, false],
		["ui_text_caret_down", KEY_DOWN, false, false],
		["ui_text_caret_word_left", KEY_LEFT, true, false],
		["ui_text_caret_word_right", KEY_RIGHT, true, false],
		["ui_text_backspace_word", KEY_BACKSPACE, true, false],
		["ui_text_delete_word", KEY_DELETE, true, false],
		["ui_text_caret_line_start", KEY_HOME, false, false],
		["ui_text_caret_line_end", KEY_END, false, false],
		["ui_text_caret_document_start", KEY_HOME, true, false],
		["ui_text_caret_document_end", KEY_END, true, false],
		["ui_text_select_all", KEY_A, true, false],
		["ui_text_newline", KEY_ENTER, false, false],
		["ui_text_newline_blank", KEY_ENTER, false, true],
		["ui_text_submit", KEY_ENTER, false, false],
	]
	for spec in specs:
		var action := str(spec[0])
		if not InputMap.has_action(action):
			InputMap.add_action(action)
		var ev := InputEventKey.new()
		ev.keycode = int(spec[1])
		ev.physical_keycode = int(spec[1])
		ev.ctrl_pressed = bool(spec[2])
		ev.shift_pressed = bool(spec[3])
		var exists := false
		for old_ev in InputMap.action_get_events(action):
			if old_ev is InputEventKey and old_ev.keycode == ev.keycode and old_ev.ctrl_pressed == ev.ctrl_pressed and old_ev.shift_pressed == ev.shift_pressed and not old_ev.alt_pressed:
				exists = true
				break
		if not exists:
			InputMap.action_add_event(action, ev)


func _ensure_window_visible() -> void:
	# 如果原版存档把窗口放在屏幕外，或分辨率超过当前显示器，则收回屏幕内。
	if DisplayServer.get_name() == "headless":
		return
	var win := get_window()
	if win == null:
		return
	var usable := DisplayServer.screen_get_usable_rect(win.current_screen)
	if "--ai-fullscreen" in OS.get_cmdline_user_args():
		win.mode = Window.MODE_FULLSCREEN
		return
	var pos := win.position
	var sz := win.size
	var outside := pos.x < usable.position.x or pos.y < usable.position.y \
		or pos.x + sz.x > usable.position.x + usable.size.x \
		or pos.y + sz.y > usable.position.y + usable.size.y
	# 项目基准窗口只有 960x540，默认放大并居中到 1280x720；用户之后自行调整则尊重当前尺寸。
	if not outside and sz != Vector2i(960, 540) and sz.x > 0 and sz.y > 0:
		return
	win.mode = Window.MODE_WINDOWED
	var target_w := mini(1280, int(usable.size.x * 0.92))
	var target_h := mini(720, int(usable.size.y * 0.92))
	var target := Vector2i(target_w, target_h)
	win.size = target
	win.position = usable.position + (usable.size - target) / 2


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_F11:
		_toggle_fullscreen()
		get_viewport().set_input_as_handled()


func _toggle_fullscreen() -> void:
	if DisplayServer.get_name() == "headless":
		return
	var win := get_window()
	if win.mode == Window.MODE_FULLSCREEN or win.mode == Window.MODE_EXCLUSIVE_FULLSCREEN:
		var usable := DisplayServer.screen_get_usable_rect(win.current_screen)
		var target := Vector2i(mini(1280, int(usable.size.x * 0.92)), mini(720, int(usable.size.y * 0.92)))
		win.mode = Window.MODE_WINDOWED
		win.size = target
		win.position = usable.position + (usable.size - target) / 2
	else:
		win.mode = Window.MODE_FULLSCREEN


# ═══════════════════════════════════════════════════════════════════════
# 主题与基础控件
# ═══════════════════════════════════════════════════════════════════════

func _style(bg: Color, border: Color = Color(0, 0, 0, 0), radius: int = 8, border_width: int = 1, ml: int = 12, mt: int = 8, mr: int = 12, mb: int = 8) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = bg
	s.border_color = border
	s.border_width_left = border_width
	s.border_width_top = border_width
	s.border_width_right = border_width
	s.border_width_bottom = border_width
	s.corner_radius_top_left = radius
	s.corner_radius_top_right = radius
	s.corner_radius_bottom_left = radius
	s.corner_radius_bottom_right = radius
	s.content_margin_left = ml
	s.content_margin_top = mt
	s.content_margin_right = mr
	s.content_margin_bottom = mb
	return s


func _build_theme() -> void:
	ui_theme = Theme.new()
	game_font = SystemFont.new()
	game_font.font_names = PackedStringArray([
		"Microsoft YaHei UI", "Microsoft YaHei", "DengXian", "SimHei",
		"Noto Sans CJK SC", "Source Han Sans SC", "PingFang SC", "Arial Unicode MS", "sans-serif"
	])
	game_font.allow_system_fallback = true
	ui_theme.default_font = game_font
	ui_theme.default_font_size = 15
	for type_name in ["Label", "Button", "LineEdit", "OptionButton", "CheckBox", "SpinBox", "RichTextLabel", "TextEdit", "PopupMenu", "TooltipLabel"]:
		ui_theme.set_font("font", type_name, game_font)
	ui_theme.set_font_size("font_size", "Label", 15)
	ui_theme.set_font_size("font_size", "Button", 14)
	ui_theme.set_font_size("font_size", "LineEdit", 15)
	ui_theme.set_font_size("font_size", "OptionButton", 13)
	ui_theme.set_font_size("font_size", "RichTextLabel", 13)
	ui_theme.set_font_size("font_size", "TextEdit", 13)
	ui_theme.set_font_size("font_size", "PopupMenu", 13)
	ui_theme.set_color("font_color", "Label", C_TEXT)
	ui_theme.set_color("font_color", "Button", C_TEXT)
	ui_theme.set_color("font_hover_color", "Button", C_ACCENT)
	ui_theme.set_color("font_pressed_color", "Button", C_BG)
	ui_theme.set_color("font_focus_color", "Button", C_TEXT)
	ui_theme.set_color("font_disabled_color", "Button", Color(0.42, 0.48, 0.44))
	ui_theme.set_color("font_color", "LineEdit", C_TEXT)
	ui_theme.set_color("font_placeholder_color", "LineEdit", Color(0.47, 0.54, 0.49))
	ui_theme.set_color("caret_color", "LineEdit", C_ACCENT)
	ui_theme.set_color("font_color", "OptionButton", C_TEXT)
	ui_theme.set_color("font_hover_color", "OptionButton", C_ACCENT)
	ui_theme.set_color("font_pressed_color", "OptionButton", C_ACCENT)
	ui_theme.set_color("font_disabled_color", "OptionButton", Color(0.45, 0.5, 0.47))
	ui_theme.set_color("font_color", "CheckBox", C_TEXT)
	ui_theme.set_color("font_color", "SpinBox", C_TEXT)
	ui_theme.set_color("default_color", "RichTextLabel", C_TEXT)
	ui_theme.set_color("font_color", "TextEdit", C_TEXT)
	ui_theme.set_color("font_color", "PopupMenu", C_TEXT)
	ui_theme.set_color("font_hover_color", "PopupMenu", C_ACCENT)
	ui_theme.set_stylebox("normal", "Button", _style(C_PANEL2, C_BORDER, 7, 1, 12, 6, 12, 6))
	ui_theme.set_stylebox("hover", "Button", _style(Color(0.14, 0.19, 0.16), C_ACCENT, 7, 1, 12, 6, 12, 6))
	ui_theme.set_stylebox("pressed", "Button", _style(C_ACCENT, C_ACCENT, 7, 1, 12, 6, 12, 6))
	ui_theme.set_stylebox("disabled", "Button", _style(Color(0.07, 0.09, 0.08), Color(0.13, 0.17, 0.15), 7, 1, 12, 6, 12, 6))
	ui_theme.set_stylebox("focus", "Button", _style(Color(0, 0, 0, 0), C_ACCENT, 7, 1, 12, 6, 12, 6))
	ui_theme.set_stylebox("normal", "LineEdit", _style(C_INPUT, C_BORDER, 6, 1, 10, 6, 10, 6))
	ui_theme.set_stylebox("focus", "LineEdit", _style(C_INPUT, C_ACCENT, 6, 1, 10, 6, 10, 6))
	ui_theme.set_stylebox("read_only", "LineEdit", _style(Color(0.06, 0.075, 0.068), C_BORDER, 6, 1, 10, 6, 10, 6))
	ui_theme.set_stylebox("normal", "OptionButton", _style(C_PANEL2, C_BORDER, 6, 1, 10, 5, 8, 5))
	ui_theme.set_stylebox("hover", "OptionButton", _style(Color(0.14, 0.19, 0.16), C_ACCENT, 6, 1, 10, 5, 8, 5))
	ui_theme.set_stylebox("pressed", "OptionButton", _style(Color(0.14, 0.19, 0.16), C_ACCENT, 6, 1, 10, 5, 8, 5))
	ui_theme.set_stylebox("disabled", "OptionButton", _style(Color(0.07, 0.09, 0.08), Color(0.13, 0.17, 0.15), 6, 1, 10, 5, 8, 5))
	ui_theme.set_stylebox("focus", "OptionButton", _style(Color(0, 0, 0, 0), C_ACCENT, 6, 1, 10, 5, 8, 5))
	ui_theme.set_stylebox("normal", "TextEdit", _style(C_INPUT, C_BORDER, 6, 1, 10, 8, 10, 8))
	ui_theme.set_stylebox("focus", "TextEdit", _style(C_INPUT, C_ACCENT, 6, 1, 10, 8, 10, 8))
	ui_theme.set_stylebox("panel", "PanelContainer", _style(C_PANEL, C_BORDER, 9, 1, 14, 12, 14, 12))
	ui_theme.set_stylebox("panel", "PopupMenu", _style(C_PANEL, C_BORDER, 6, 1, 4, 4, 4, 4))
	ui_theme.set_stylebox("panel", "TooltipPanel", _style(Color(0.04, 0.06, 0.05), C_ACCENT, 5, 1, 8, 5, 8, 5))
	ui_theme.set_color("font_color", "TooltipLabel", C_TEXT)


func _label(text: String, size: int = 15, color: Color = Color(-1, -1, -1)) -> Label:
	var l := Label.new()
	l.text = text
	if color.r >= 0.0:
		l.add_theme_color_override("font_color", color)
	l.add_theme_font_size_override("font_size", size)
	return l


func _wrapped_label(text: String, size: int = 13, color: Color = Color(-1, -1, -1)) -> Label:
	var l := _label(text, size, color)
	l.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return l


func _button(text: String, callback: Callable = Callable(), accent: bool = false, height: int = 34) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(0, height)
	b.focus_mode = Control.FOCUS_NONE
	if accent:
		b.add_theme_stylebox_override("normal", _style(C_ACCENT, C_ACCENT, 7, 1, 12, 6, 12, 6))
		b.add_theme_stylebox_override("hover", _style(Color(0.92, 1.0, 0.55), C_ACCENT, 7, 1, 12, 6, 12, 6))
		b.add_theme_stylebox_override("pressed", _style(Color(0.70, 0.86, 0.25), C_ACCENT, 7, 1, 12, 6, 12, 6))
		b.add_theme_color_override("font_color", C_BG)
		b.add_theme_color_override("font_hover_color", C_BG)
		b.add_theme_color_override("font_pressed_color", C_BG)
		b.add_theme_font_size_override("font_size", 16)
	if callback.is_valid():
		b.pressed.connect(callback)
	return b


func _panel(bg: Color = C_PANEL, border: Color = C_BORDER, ml: int = 14, mt: int = 12, mr: int = 14, mb: int = 12) -> PanelContainer:
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", _style(bg, border, 9, 1, ml, mt, mr, mb))
	return p


func _vbox(sep: int = 8) -> VBoxContainer:
	var b := VBoxContainer.new()
	b.add_theme_constant_override("separation", sep)
	return b


func _hbox(sep: int = 8) -> HBoxContainer:
	var b := HBoxContainer.new()
	b.add_theme_constant_override("separation", sep)
	return b


func _expander() -> Control:
	var c := Control.new()
	c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return c


func _hsep() -> ColorRect:
	var c := ColorRect.new()
	c.color = C_BORDER
	c.custom_minimum_size = Vector2(0, 1)
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return c


func _short_name(n: String, limit_chars: int = 18) -> String:
	if n == "":
		return "（无名）"
	if n.length() <= limit_chars:
		return n
	return n.substr(0, limit_chars) + "…"


func _clear_screen() -> void:
	if config_overlay != null and is_instance_valid(config_overlay):
		config_overlay.queue_free()
	config_overlay = null
	if picker_overlay != null and is_instance_valid(picker_overlay):
		picker_overlay.queue_free()
	picker_overlay = null
	name_edits.clear()
	provider_opts.clear()
	for overlay_key in ["game_over_overlay", "toast"]:
		var overlay_node = game_ui.get(overlay_key)
		if overlay_node != null and is_instance_valid(overlay_node) and not overlay_node.is_queued_for_deletion():
			overlay_node.queue_free()
	game_ui.clear()
	for child in screen_root.get_children():
		child.queue_free()


# ═══════════════════════════════════════════════════════════════════════
# 设置持久化
# ═══════════════════════════════════════════════════════════════════════

func _default_seat_cfg() -> Dictionary:
	return {
		"mode": "builtin",
		"protocol": "openai",
		"preset": "ollama",
		"base_url": "http://127.0.0.1:11434/v1",
		"model": "qwen2.5:7b",
		"api_key": "",
		"temperature": 0.4,
		"timeout": 45,
		"max_tokens": 1024,
		"reasoning_effort": "off",
		"fast_mode": false,
		"extra_system": ""
	}


func _default_settings() -> Dictionary:
	return {
		"mode_key": MODE_HUMAN_AI,
		"multi_count": 4,
		"multi_host_human": true,
		"rounds": 3,
		"loads_per_round": 4,
		"speed": 1.0,
		"names": ["你", "AI 庄家", "AI 左席", "AI 右席"],
		"custom_rules": _default_custom_rules(),
		"configs": [_default_seat_cfg(), _default_seat_cfg(), _default_seat_cfg(), _default_seat_cfg()]
	}


func _default_custom_rules() -> Dictionary:
	return {
		"enabled": false,
		"starting_health": -1,
		"items": {
			"1": {"per_player": 2, "max_table": 32, "enabled": true},
			"2": {"per_player": 2, "max_table": 32, "enabled": true},
			"3": {"per_player": 1, "max_table": 1, "enabled": true},
			"4": {"per_player": 1, "max_table": 32, "enabled": true},
			"5": {"per_player": 8, "max_table": 32, "enabled": true},
			"6": {"per_player": 8, "max_table": 32, "enabled": true},
			"8": {"per_player": 4, "max_table": 32, "enabled": true},
			"9": {"per_player": 4, "max_table": 32, "enabled": true},
			"10": {"per_player": 1, "max_table": 2, "enabled": true}
		},
		"shells": [
			{"lives": -1, "blanks": -1, "items": -1},
			{"lives": -1, "blanks": -1, "items": -1},
			{"lives": -1, "blanks": -1, "items": -1},
			{"lives": -1, "blanks": -1, "items": -1}
		]
	}


func _normalize_custom_rules(src) -> Dictionary:
	var out := _default_custom_rules()
	if not (src is Dictionary):
		return out
	out.enabled = bool(src.get("enabled", false))
	out.starting_health = clampi(int(src.get("starting_health", -1)), -1, 10)
	var items = src.get("items", {})
	if items is Dictionary:
		for id_key in out["items"].keys():
			if items.get(id_key) is Dictionary:
				var s: Dictionary = items[id_key]
				out.items[id_key] = {
					"per_player": clampi(int(s.get("per_player", 0)), 0, 16),
					"max_table": clampi(int(s.get("max_table", 0)), 0, 64),
					"enabled": bool(s.get("enabled", true))
				}
	var shells = src.get("shells", [])
	if shells is Array:
		for i in range(mini(4, shells.size())):
			if shells[i] is Dictionary:
				var sh: Dictionary = shells[i]
				out.shells[i] = {
					"lives": clampi(int(sh.get("lives", -1)), -1, 9),
					"blanks": clampi(int(sh.get("blanks", -1)), -1, 9),
					"items": clampi(int(sh.get("items", -1)), -1, 8)
				}
	return out


func _load_settings() -> void:
	settings = _default_settings()
	if not FileAccess.file_exists(SETTINGS_PATH):
		return
	var f := FileAccess.open(SETTINGS_PATH, FileAccess.READ)
	if f == null:
		return
	var raw := f.get_as_text()
	f.close()
	var parsed = JSON.parse_string(raw)
	if not (parsed is Dictionary):
		return
	if str(parsed.get("mode_key", "")) in [MODE_HUMAN_AI, MODE_AI_AI, MODE_MULTI]:
		settings.mode_key = str(parsed["mode_key"])
	settings.multi_count = clampi(int(parsed.get("multi_count", 4)), 2, 4)
	settings.multi_host_human = bool(parsed.get("multi_host_human", true))
	settings.rounds = clampi(int(parsed.get("rounds", 3)), 1, 7)
	settings.loads_per_round = clampi(int(parsed.get("loads_per_round", 4)), 2, 4)
	settings.speed = clampf(float(parsed.get("speed", 1.0)), 0.25, 3.0)
	settings.custom_rules = _normalize_custom_rules(parsed.get("custom_rules", {}))
	if parsed.get("names") is Array:
		for i in range(mini(4, parsed["names"].size())):
			settings.names[i] = str(parsed["names"][i])
	if parsed.get("configs") is Array:
		for i in range(mini(4, parsed["configs"].size())):
			if not (parsed["configs"][i] is Dictionary):
				continue
			var src: Dictionary = parsed["configs"][i]
			var c := _default_seat_cfg()
			c.mode = "llm" if str(src.get("mode", "builtin")) == "llm" else "builtin"
			c.protocol = "anthropic" if str(src.get("protocol", "openai")) == "anthropic" else "openai"
			if str(src.get("base_url", "")).strip_edges().rstrip("/").ends_with("/messages"):
				c.protocol = "anthropic"
			c.preset = str(src.get("preset", "ollama"))
			if not PRESETS.has(c.preset):
				c.preset = "custom"
			c.base_url = str(src.get("base_url", c.base_url))
			c.model = str(src.get("model", c.model))
			c.api_key = str(src.get("api_key", ""))
			c.temperature = clampf(float(src.get("temperature", 0.4)), 0.0, 2.0)
			c.timeout = clampi(int(src.get("timeout", 45)), 5, 300)
			c.max_tokens = clampi(int(src.get("max_tokens", 1024)), 64, 16384)
			var effort_loaded := str(src.get("reasoning_effort", "off")).to_lower()
			c.reasoning_effort = effort_loaded if effort_loaded in ["off", "minimal", "low", "medium", "high", "xhigh", "max", "ultra"] else "off"
			c.fast_mode = bool(src.get("fast_mode", false))
			c.extra_system = str(src.get("extra_system", ""))
			settings.configs[i] = c


func _capture_setup_fields() -> void:
	if screen != "setup":
		return
	for seat_key in name_edits.keys():
		var edit: LineEdit = name_edits[seat_key]
		if is_instance_valid(edit):
			settings.names[int(seat_key)] = edit.text
	for seat_key in provider_opts.keys():
		var opt: OptionButton = provider_opts[seat_key]
		if is_instance_valid(opt):
			settings.configs[int(seat_key)].mode = "llm" if opt.selected == 1 else "builtin"


func _save_settings() -> void:
	_capture_setup_fields()
	var f := FileAccess.open(SETTINGS_PATH, FileAccess.WRITE)
	if f == null:
		return
	f.store_string(JSON.stringify(settings, "\t"))
	f.close()


# ═══════════════════════════════════════════════════════════════════════
# 主菜单 / 房间设置
# ═══════════════════════════════════════════════════════════════════════

func _show_setup() -> void:
	game_token += 1
	active_drive_token = -1
	current_thinking = ""
	if provider != null:
		provider.cancel_all()
	if not LogStore.current.is_empty():
		LogStore.finish_match("已返回配置页")
	screen = "setup"
	engine = null
	_ensure_mouse_cursor_visible.call_deferred()
	_clear_screen()
	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 16)
	margin.add_theme_constant_override("margin_right", 16)
	margin.add_theme_constant_override("margin_top", 10)
	margin.add_theme_constant_override("margin_bottom", 12)
	screen_root.add_child(margin)
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var main_v := _vbox(8)
	margin.add_child(main_v)

	# 顶栏
	var header := _hbox(10)
	main_v.add_child(header)
	var title_box := _vbox(0)
	header.add_child(title_box)
	var title := _label("BUCKSHOT ROULETTE  //  AI 竞技场", 23, C_ACCENT)
	title_box.add_child(title)
	title_box.add_child(_label("中文离线版 · 人机对战 / AI 对抗 / 多人 AI 房", 12, C_MUTED))
	header.add_child(_expander())
	var log_btn := _button("日志", _on_log_button_pressed, false, 30)
	log_btn.tooltip_text = "查看本次运行的对局日志（仅内存保存，不写本地文件，退出程序自动清空）"
	header.add_child(log_btn)
	var classic_btn := _button("原版游戏", _open_classic, false, 30)
	classic_btn.tooltip_text = "进入原始游戏菜单（多人联机仍为原版在线联机，不经过 AI 房）"
	header.add_child(classic_btn)
	var quit_btn := _button("退出", _on_quit_pressed, false, 30)
	header.add_child(quit_btn)
	main_v.add_child(_hsep())

	var body := _hbox(10)
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	main_v.add_child(body)

	# 左侧：模式与赛制
	var left_panel := _panel(C_PANEL, C_BORDER, 12, 10, 12, 10)
	left_panel.custom_minimum_size = Vector2(286, 0)
	body.add_child(left_panel)
	var left_v := _vbox(6)
	left_panel.add_child(left_v)
	var left_scroll := ScrollContainer.new()
	left_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	left_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	left_scroll.follow_focus = false
	left_v.add_child(left_scroll)
	var options_v := _vbox(6)
	options_v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left_scroll.add_child(options_v)
	options_v.add_child(_label("选择对局模式", 14, C_ACCENT))
	for meta in MODE_META:
		var selected: bool = str(meta.key) == str(settings.mode_key)
		var mb := _button(str(meta.title) + "\n" + str(meta.sub), _on_mode_selected.bind(str(meta.key)), false, 45)
		mb.alignment = HORIZONTAL_ALIGNMENT_LEFT
		mb.add_theme_font_size_override("font_size", 13)
		if selected:
			mb.add_theme_stylebox_override("normal", _style(C_ACCENT_DIM, C_ACCENT, 7, 1, 10, 4, 10, 4))
			mb.add_theme_stylebox_override("hover", _style(Color(0.24, 0.31, 0.15), C_ACCENT, 7, 1, 10, 4, 10, 4))
			mb.add_theme_color_override("font_color", C_ACCENT)
		else:
			mb.add_theme_stylebox_override("normal", _style(Color(0.075, 0.10, 0.088), C_BORDER, 7, 1, 10, 4, 10, 4))
		options_v.add_child(mb)
	options_v.add_child(_hsep())
	options_v.add_child(_label("赛事设置", 14, C_ACCENT))

	var multi_locked := str(settings.mode_key) != MODE_MULTI
	var row_count := _hbox(6)
	options_v.add_child(row_count)
	row_count.add_child(_fixed_label("参赛人数", 84))
	var count_opt := OptionButton.new()
	count_opt.add_item("2 人"); count_opt.add_item("3 人"); count_opt.add_item("4 人")
	count_opt.selected = clampi(int(settings.multi_count) - 2, 0, 2)
	count_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	count_opt.disabled = multi_locked
	count_opt.item_selected.connect(_on_multi_count_changed)
	row_count.add_child(count_opt)
	var row_host := _hbox(6)
	options_v.add_child(row_host)
	row_host.add_child(_fixed_label("房主席位", 84))
	var host_opt := OptionButton.new()
	host_opt.add_item("房主是人类（其余 AI）"); host_opt.add_item("全 AI 房（你观战）")
	host_opt.selected = 0 if bool(settings.multi_host_human) else 1
	host_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	host_opt.disabled = multi_locked
	host_opt.item_selected.connect(_on_multi_host_changed)
	row_host.add_child(host_opt)

	var row_rounds := _hbox(6)
	options_v.add_child(row_rounds)
	row_rounds.add_child(_fixed_label("对局轮数", 84))
	rounds_spin = SpinBox.new()
	rounds_spin.min_value = 1; rounds_spin.max_value = 7; rounds_spin.step = 1
	rounds_spin.value = int(settings.rounds)
	rounds_spin.suffix = " 轮"
	rounds_spin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rounds_spin.value_changed.connect(_on_rounds_changed)
	row_rounds.add_child(rounds_spin)

	var row_loads := _hbox(6)
	options_v.add_child(row_loads)
	row_loads.add_child(_fixed_label("每轮装填", 84))
	loads_opt = OptionButton.new()
	for n in [2, 3, 4]:
		loads_opt.add_item("%d 匣后循环" % n)
	loads_opt.selected = clampi(int(settings.loads_per_round) - 2, 0, 2)
	loads_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	loads_opt.item_selected.connect(_on_loads_changed)
	row_loads.add_child(loads_opt)

	var row_speed := _hbox(6)
	options_v.add_child(row_speed)
	row_speed.add_child(_fixed_label("行动节奏", 84))
	speed_slider = HSlider.new()
	speed_slider.min_value = 0.25; speed_slider.max_value = 3.0; speed_slider.step = 0.05
	speed_slider.value = float(settings.speed)
	speed_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	speed_slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	speed_slider.value_changed.connect(_on_speed_changed)
	row_speed.add_child(speed_slider)
	speed_value_label = _label("%.2fx" % float(settings.speed), 12, C_ACCENT)
	speed_value_label.custom_minimum_size = Vector2(42, 0)
	row_speed.add_child(speed_value_label)

	mode_desc_label = _wrapped_label("", 12, C_MUTED)
	options_v.add_child(mode_desc_label)
	for meta in MODE_META:
		if str(meta.key) == str(settings.mode_key):
			mode_desc_label.text = str(meta.desc)
			break
	var rule_hint := _wrapped_label("2 人：3–4 生命、2–4 道具；3 人：4–5 生命、3–5 道具；4 人：3–5 生命、3–4 道具。轮胜最多者夺冠，同轮胜比总伤害。", 11, C_MUTED)
	options_v.add_child(rule_hint)
	left_v.add_child(_hsep())
	var custom_btn := _button("自定义道具 / 子弹" + ("（已开启）" if bool(settings.get("custom_rules", {}).get("enabled", false)) else ""), _on_custom_rules_pressed, false, 34)
	custom_btn.tooltip_text = "像原版自定义对局一样设置起始生命、每种道具的每人/场上上限与启用状态，以及每匣的实弹/空包弹/道具数量。"
	left_v.add_child(custom_btn)
	var start_btn := _button("开始对局  ▶", _on_start_pressed, true, 46)
	left_v.add_child(start_btn)

	# 右侧：席位与说明
	var right_v := _vbox(7)
	right_v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right_v.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_child(right_v)
	var right_header := _hbox(8)
	right_v.add_child(right_header)
	right_header.add_child(_label("参战席位", 15, C_ACCENT))
	right_header.add_child(_expander())
	right_header.add_child(_label("名字不限长度、语言与符号（仅做显示与提示词文本）", 12, C_MUTED))
	var seat_panel := _panel(C_PANEL, C_BORDER, 10, 9, 10, 9)
	seat_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	right_v.add_child(seat_panel)
	var seat_scroll := ScrollContainer.new()
	seat_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	seat_scroll.follow_focus = false
	seat_panel.add_child(seat_scroll)
	var seat_box := _vbox(7)
	seat_box.name = "SeatBox"
	seat_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	seat_scroll.add_child(seat_box)
	_rebuild_seat_rows(seat_box)
	var note_panel := _panel(Color(0.06, 0.085, 0.072), C_BORDER, 11, 7, 11, 7)
	right_v.add_child(note_panel)
	var note := _wrapped_label("• 对局开始后进入原版多人 3D 场景：原版角色与武器模型、第一/第三人称动作、镜头、粒子与界面；AI 通过原版交互和同步机制操控自己的 3D 角色。\n• 每个 AI 席位可选「内置机制」或「大语言模型 API」：OpenAI 兼容 /chat/completions 或 Anthropic Messages /v1/messages（中转站/Claude）。程序把完整规则、当前战局、自身可见信息与合法动作以 JSON 交给 AI。\n• HTTP 由 Godot 原生客户端发出，本机接口无 CORS 限制；API Key 只保存在本机 user:// 设置文件中。", 12, C_MUTED)
	note_panel.add_child(note)


func _fixed_label(text: String, width: int) -> Label:
	var l := _label(text, 13, C_MUTED)
	l.custom_minimum_size = Vector2(width, 0)
	return l


func _get_roster() -> Array:
	var roster: Array = []
	var mk := str(settings.mode_key)
	if mk == MODE_HUMAN_AI:
		roster.append({"seat": 0, "kind": "human", "slot": "1 号位 · 人类玩家"})
		roster.append({"seat": 1, "kind": "ai", "slot": "2 号位 · AI 对手"})
	elif mk == MODE_AI_AI:
		roster.append({"seat": 0, "kind": "ai", "slot": "1 号位 · AI 选手"})
		roster.append({"seat": 1, "kind": "ai", "slot": "2 号位 · AI 选手"})
	else:
		var n := clampi(int(settings.multi_count), 2, 4)
		for i in range(n):
			if i == 0 and bool(settings.multi_host_human):
				roster.append({"seat": 0, "kind": "human", "slot": "1 号位 · 房主（人类）"})
			elif i == 0:
				roster.append({"seat": 0, "kind": "ai", "slot": "1 号位 · 房主 AI"})
			else:
				roster.append({"seat": i, "kind": "ai", "slot": "%d 号位 · AI 玩家" % (i + 1)})
	return roster


func _rebuild_seat_rows(seat_box: VBoxContainer) -> void:
	for c in seat_box.get_children():
		c.queue_free()
	var roster := _get_roster()
	for info in roster:
		var seat := int(info.seat)
		var kind := str(info.kind)
		var p := _panel(Color(0.062, 0.088, 0.075), C_BORDER, 10, 7, 10, 7)
		p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		seat_box.add_child(p)
		var row := _hbox(8)
		p.add_child(row)
		var seat_l := _label(str(info.slot), 13, C_ACCENT if seat == 0 else C_TEXT)
		seat_l.custom_minimum_size = Vector2(140, 0)
		seat_l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(seat_l)
		var edit := LineEdit.new()
		edit.max_length = 0
		edit.text = str(settings.names[seat])
		edit.placeholder_text = "输入任意名字（不限字数与字符）"
		edit.tooltip_text = "名字没有最大长度限制，支持任意中英文、符号与 Emoji；空名字也可以开始。"
		edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		edit.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		edit.custom_minimum_size = Vector2(120, 36)
		edit.text_changed.connect(_on_name_changed.bind(seat))
		row.add_child(edit)
		name_edits[seat] = edit
		if kind == "human":
			var hl := _label("由你操作", 12, C_ACCENT)
			hl.custom_minimum_size = Vector2(90, 0)
			hl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
			hl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			row.add_child(hl)
		else:
			var ai_box := _vbox(2)
			ai_box.custom_minimum_size = Vector2(212, 0)
			row.add_child(ai_box)
			var opt := OptionButton.new()
			opt.add_item("内置机制（本地策略）")
			opt.add_item("大语言模型 API")
			opt.selected = 1 if str(settings.configs[seat].mode) == "llm" else 0
			opt.custom_minimum_size = Vector2(212, 30)
			opt.item_selected.connect(_on_provider_mode_changed.bind(seat))
			ai_box.add_child(opt)
			provider_opts[seat] = opt
			var sub := _hbox(4)
			ai_box.add_child(sub)
			var cfg: Dictionary = settings.configs[seat]
			var summary := "内置策略 · 确定弹膛推理" if str(cfg.mode) != "llm" else ("LLM · " + _short_name(str(cfg.model), 18))
			var sum_l := _label(summary, 11, C_MUTED)
			sum_l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			sum_l.clip_text = true
			sum_l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
			sum_l.tooltip_text = summary + ("\n" + str(cfg.base_url) if str(cfg.mode) == "llm" else "")
			sum_l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			sub.add_child(sum_l)
			var cfg_btn := _button("配置", _on_config_pressed.bind(seat), false, 24)
			cfg_btn.add_theme_font_size_override("font_size", 11)
			cfg_btn.custom_minimum_size = Vector2(46, 24)
			sub.add_child(cfg_btn)


func _on_name_changed(_new_text: String, seat: int) -> void:
	if screen == "setup" and seat >= 0 and seat < 4:
		var edit: LineEdit = name_edits.get(seat)
		if edit != null:
			settings.names[seat] = edit.text


func _on_provider_mode_changed(index: int, seat: int) -> void:
	settings.configs[seat].mode = "llm" if index == 1 else "builtin"
	_save_settings()
	_show_setup()


func _on_mode_selected(mode_key: String) -> void:
	_capture_setup_fields()
	settings.mode_key = mode_key
	_save_settings()
	_show_setup()


func _on_multi_count_changed(index: int) -> void:
	_capture_setup_fields()
	settings.multi_count = index + 2
	_save_settings()
	_show_setup()


func _on_multi_host_changed(index: int) -> void:
	_capture_setup_fields()
	settings.multi_host_human = index == 0
	_save_settings()
	_show_setup()


func _on_rounds_changed(value: float) -> void:
	settings.rounds = clampi(int(value), 1, 7)
	_save_settings()


func _on_loads_changed(index: int) -> void:
	settings.loads_per_round = index + 2
	_save_settings()


func _on_speed_changed(value: float) -> void:
	settings.speed = clampf(value, 0.25, 3.0)
	if speed_value_label != null and is_instance_valid(speed_value_label):
		speed_value_label.text = "%.2fx" % float(settings.speed)
	_save_settings()


func _on_quit_pressed() -> void:
	LogStore.clear_all()
	get_tree().quit()


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		LogStore.clear_all()


func _log_mode_text(mode: String) -> String:
	match mode:
		"human_vs_ai":
			return "单人 · 人机对战"
		"ai_vs_ai_single":
			return "单人 · AI 对抗观战"
		"multi_ai":
			return "多人 · AI 房"
		_:
			return mode


func _log_role_text(entry: Dictionary) -> String:
	var kind := str(entry.get("kind", "unknown"))
	var model := str(entry.get("model", ""))
	var protocol := str(entry.get("protocol", ""))
	if kind == "human":
		return "真人玩家"
	if kind == "llm":
		var t := "AI 模型 · " + (model if model != "" else "未记录模型名")
		if protocol != "":
			t += " · " + ("Anthropic Messages" if protocol == "anthropic" else "OpenAI 兼容")
		return t
	if kind == "builtin":
		return "系统 AI（内置策略）"
	return "未知席位"


func _log_make_text_view(text: String, height: int = 150) -> TextEdit:
	var te := TextEdit.new()
	te.text = text
	te.editable = false
	te.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	te.scroll_fit_content_height = false
	te.custom_minimum_size = Vector2(0, height)
	te.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	te.add_theme_font_size_override("font_size", 12)
	te.add_theme_color_override("font_color", C_TEXT)
	return te


func _log_make_toggle_text(title: String, text: String, height: int = 150) -> VBoxContainer:
	var box := _vbox(3)
	box.add_child(_label(title, 11, C_MUTED))
	box.add_child(_log_make_text_view(text, height))
	box.visible = false
	return box


func _log_toggle_on(on: bool, btn: Button, box: Control, base_text: String) -> void:
	box.visible = on
	btn.text = ("▾ " if on else "▸ ") + base_text


func _log_add_toggle(parent: VBoxContainer, base_text: String, title: String, text: String, height: int = 150) -> void:
	var box := _log_make_toggle_text(title, text, height)
	var btn := _button("▸ " + base_text, Callable(), false, 26)
	btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
	btn.add_theme_font_size_override("font_size", 11)
	btn.toggle_mode = true
	btn.toggled.connect(_log_toggle_on.bind(btn, box, base_text))
	parent.add_child(btn)
	parent.add_child(box)


func _log_find_call(match_data: Dictionary, call_id: int) -> Dictionary:
	for c in match_data.get("llm_calls", []):
		if int(c.get("id", -1)) == call_id:
			return c
	return {}


func _log_append_llm_call(parent: VBoxContainer, call: Dictionary, match_data: Dictionary) -> void:
	var block := _panel(Color(0.07, 0.11, 0.10), Color(0.22, 0.36, 0.30), 10, 8, 10, 8)
	parent.add_child(block)
	var v := _vbox(4)
	block.add_child(v)
	var ok := bool(call.get("success", false))
	var applied := bool(call.get("applied", false))
	var fallback := bool(call.get("fallback_used", false))
	var outcome := "模型调用成功" if ok else "模型调用失败"
	if applied:
		outcome += " · 动作已执行"
	elif fallback:
		outcome += " · 已切换到系统内置逻辑（回退）"
	elif str(call.get("fallback_reason", "")) != "":
		outcome += " · " + str(call.get("fallback_reason", ""))
	var head_color: Color = C_TEAL if ok and applied else (C_ORANGE if ok else C_RED)
	v.add_child(_wrapped_label("模型调用 · " + outcome, 13, head_color))
	var model_line := "模型：%s ｜ 协议：%s ｜ Effort：%s ｜ ⚡ 1.5x：%s ｜ 温度：%.2f ｜ max_tokens：%d" % [
		str(call.get("model", "")), "Anthropic Messages" if str(call.get("protocol", "")) == "anthropic" else "OpenAI 兼容",
		str(call.get("effort", "off")), "ON" if bool(call.get("fast_mode", false)) else "OFF",
		float(call.get("temperature", 0.0)), int(call.get("max_tokens", 0))
	]
	v.add_child(_wrapped_label(model_line, 11, C_MUTED))
	if str(call.get("endpoint", "")) != "":
		v.add_child(_wrapped_label("请求地址：" + str(call.get("endpoint", "")), 11, C_MUTED))
	if str(call.get("fallback_reason", "")) != "":
		v.add_child(_wrapped_label("回退说明：" + str(call.get("fallback_reason", "")), 11, C_ORANGE))
	var attempts: Array = call.get("attempts", [])
	for ai in range(attempts.size()):
		var a: Dictionary = attempts[ai]
		var http_status := int(a.get("http_status", 0))
		var status_text := ("HTTP %d" % http_status) if http_status > 0 else "无 HTTP 响应（网络失败 / 超时）"
		var result_text := ""
		if bool(a.get("accepted", false)):
			result_text = "响应有效，动作已通过合法校验"
		elif bool(a.get("http_ok", false)):
			result_text = "收到响应：" + str(a.get("validation_error", "动作校验未通过"))
		else:
			result_text = "请求失败：" + str(a.get("error", "未知错误"))
		var att_color: Color = C_TEAL if bool(a.get("accepted", false)) else C_RED
		v.add_child(_wrapped_label("第 %d 次请求 ｜ %s ｜ %s" % [int(a.get("attempt", ai + 1)), status_text, result_text], 12, att_color))
		var input_text := ""
		for msg in a.get("request_messages", []):
			if not (msg is Dictionary):
				continue
			var role := str(msg.get("role", "user"))
			var role_zh := "系统提示词" if role == "system" else ("模型上次回复" if role == "assistant" else "用户消息")
			input_text += "【%s】\n%s\n\n" % [role_zh, str(msg.get("content", ""))]
		if input_text == "":
			input_text = "（未记录到请求内容）"
		_log_add_toggle(v, "查看模型输入内容", "模型输入（实际发送的消息）", input_text, 170)
		var content_text := str(a.get("content", ""))
		if content_text.strip_edges() == "":
			content_text = "（没有返回正文）" + (("\n错误：" + str(a.get("error", ""))) if str(a.get("error", "")) != "" else "")
		_log_add_toggle(v, "查看模型输出内容", "模型返回正文", content_text, 110)
		var thinking_text := str(a.get("thinking", ""))
		if thinking_text.strip_edges() != "":
			_log_add_toggle(v, "查看模型思考内容", "模型思考内容（thinking / reasoning）", thinking_text, 150)
		else:
			v.add_child(_wrapped_label("思考内容：该响应没有返回思考内容（模型未启用思考，或中转站未透传 reasoning / thinking 字段）。", 11, C_MUTED))
		var raw_text := str(a.get("raw", ""))
		if raw_text.strip_edges() != "" and raw_text != content_text:
			_log_add_toggle(v, "查看原始响应 JSON", "原始响应内容", raw_text, 140)


func _log_build_turn(parent: VBoxContainer, turn: Dictionary, match_data: Dictionary) -> void:
	var card := _panel(Color(0.055, 0.075, 0.065), C_BORDER, 12, 9, 12, 9)
	parent.add_child(card)
	var v := _vbox(5)
	card.add_child(v)
	var actor := int(turn.get("actor", -1))
	var title_row := _hbox(8)
	v.add_child(title_row)
	title_row.add_child(_label("行动 #%d · %s（座位 %d）" % [int(turn.get("index", 0)), str(turn.get("actor_name", "")), actor], 14, C_TEXT))
	title_row.add_child(_expander())
	title_row.add_child(_label(_log_role_text(turn), 11, C_MUTED))
	var actions: Array = turn.get("actions", [])
	var item_count := 0
	var shot_count := 0
	for a in actions:
		if str(a.get("type", "")) == "item":
			item_count += 1
		elif str(a.get("type", "")) == "shoot":
			shot_count += 1
	v.add_child(_wrapped_label("本回合：使用 / 夺取道具 %d 次 ｜ 开枪 %d 次" % [item_count, shot_count], 11, C_ACCENT))
	if actions.is_empty():
		v.add_child(_wrapped_label("本回合没有记录到道具或开枪动作（可能被干扰器跳过、回合中断，或仅进行了思考/模型失败回退）。", 12, C_MUTED))
	else:
		for a in actions:
			v.add_child(_wrapped_label("• " + str(a.get("text", "")), 12, C_TEXT))
			if str(a.get("detail", "")) != "":
				v.add_child(_wrapped_label("    ↳ " + str(a.get("detail", "")), 11, C_MUTED))
	for cid in turn.get("llm_call_ids", []):
		var call := _log_find_call(match_data, int(cid))
		if not call.is_empty():
			_log_append_llm_call(v, call, match_data)
	if str(turn.get("kind", "")) == "builtin":
		v.add_child(_wrapped_label("系统 AI 使用本地内置策略决策，没有调用外部大模型。", 11, C_MUTED))
	elif str(turn.get("kind", "")) == "human":
		v.add_child(_wrapped_label("真人玩家亲自操作，没有调用外部大模型。", 11, C_MUTED))


func _populate_log_body(match_data: Dictionary) -> void:
	if log_body_v == null or not is_instance_valid(log_body_v):
		return
	for ch in log_body_v.get_children():
		log_body_v.remove_child(ch)
		ch.queue_free()
	if match_data.is_empty():
		log_body_v.add_child(_wrapped_label("还没有对局日志。开始一局并结束一轮后，这里会显示每位玩家的行动与模型调用详情。", 14, C_MUTED))
		return
	var state_text := "已结束 · " + str(match_data.get("ended_at", "")) if bool(match_data.get("finished", false)) else "进行中 / 未正常结算"
	var info := "开始时间：%s ｜ 状态：%s ｜ 模式：%s ｜ 设置轮数：%d" % [
		str(match_data.get("started_at", "")), state_text, _log_mode_text(str(match_data.get("mode", ""))), int(match_data.get("rounds_total", 0))
	]
	log_body_v.add_child(_wrapped_label(info, 12, C_MUTED))
	log_body_v.add_child(_wrapped_label("本面板只展示当前进程内存里的日志：不写入本地文件，退出程序后自动清空。", 11, C_MUTED))
	var participants: Dictionary = match_data.get("participants", {})
	var socks: Array = participants.keys()
	socks.sort_custom(func(a, b): return int(a) < int(b))
	var ppl_text := ""
	for sock in socks:
		var pe: Dictionary = participants[sock]
		if ppl_text != "":
			ppl_text += "\n"
		ppl_text += "• %s（座位 %s）— %s" % [str(pe.get("name", "")), str(sock), _log_role_text(pe)]
	log_body_v.add_child(_wrapped_label("参战阵容：\n" + ppl_text if ppl_text != "" else "参战阵容：尚未记录到席位信息", 12, C_TEXT))
	log_body_v.add_child(_hsep())
	var rounds: Array = match_data.get("rounds", [])
	if rounds.is_empty():
		log_body_v.add_child(_wrapped_label("本局还没有记录到已开始的回合。", 12, C_MUTED))
		return
	for r in rounds:
		var winner_socket := int(r.get("winner_socket", -1))
		var round_title := "━━ 第 %d 轮" % int(r.get("number", 0))
		round_title += (" · 本轮胜者：%s（座位 %d）" % [str(r.get("winner_name", "")), winner_socket]) if winner_socket >= 0 else " · 进行中 / 尚未结算"
		round_title += " ━━"
		log_body_v.add_child(_wrapped_label(round_title, 15, C_ACCENT))
		var turns: Array = r.get("turns", [])
		if turns.is_empty():
			log_body_v.add_child(_wrapped_label("本轮暂无行动记录。", 12, C_MUTED))
		for turn in turns:
			_log_build_turn(log_body_v, turn, match_data)
		log_body_v.add_child(_wrapped_label("", 4, C_MUTED))


func _on_log_match_selected(idx: int) -> void:
	if idx < 0 or idx >= log_match_order.size():
		return
	_populate_log_body(LogStore.matches[int(log_match_order[idx])])


func _on_log_button_pressed() -> void:
	if log_overlay != null and is_instance_valid(log_overlay):
		log_overlay.queue_free()
	log_overlay = ColorRect.new()
	(log_overlay as ColorRect).color = Color(0.0, 0.0, 0.0, 0.84)
	(log_overlay as ColorRect).mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(log_overlay)
	log_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var center := CenterContainer.new()
	log_overlay.add_child(center)
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var panel := _panel(C_PANEL, C_ACCENT, 18, 14, 18, 14)
	panel.custom_minimum_size = Vector2(860, 506)
	center.add_child(panel)
	var v := _vbox(6)
	panel.add_child(v)
	var top := _hbox(8)
	v.add_child(top)
	top.add_child(_label("对局日志", 20, C_ACCENT))
	top.add_child(_label("仅本次运行 · 内存保存", 11, C_MUTED))
	top.add_child(_expander())
	log_match_opt = OptionButton.new()
	log_match_order = []
	var match_count := LogStore.matches.size()
	for i in range(match_count - 1, -1, -1):
		var m: Dictionary = LogStore.matches[i]
		var tag := "第 %d 局 · %s · %s" % [match_count - i if match_count > 0 else i + 1, str(m.get("started_at", "")), "已结束" if bool(m.get("finished", false)) else "进行中"]
		log_match_opt.add_item(tag)
		log_match_order.append(i)
	if log_match_order.is_empty():
		log_match_opt.add_item("暂无对局")
		log_match_opt.disabled = true
	log_match_opt.custom_minimum_size = Vector2(280, 0)
	log_match_opt.item_selected.connect(_on_log_match_selected)
	top.add_child(log_match_opt)
	var close_btn := _button("关闭", Callable(), false, 30)
	close_btn.pressed.connect(func():
		if log_overlay != null and is_instance_valid(log_overlay):
			log_overlay.queue_free()
		log_overlay = null
	)
	top.add_child(close_btn)
	v.add_child(_hsep())
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.follow_focus = false
	v.add_child(scroll)
	log_body_v = _vbox(10)
	log_body_v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(log_body_v)
	if log_match_order.is_empty():
		_populate_log_body({})
	else:
		log_match_opt.select(0)
		_populate_log_body(LogStore.matches[int(log_match_order[0])])


func _open_classic() -> void:
	game_token += 1
	active_drive_token = -1
	if provider != null:
		provider.cancel_all()
	_reset_online_identity()
	get_tree().change_scene_to_file("res://scenes/menu.tscn")


# ═══════════════════════════════════════════════════════════════════════
# AI / LLM 配置对话框
# ═══════════════════════════════════════════════════════════════════════

const CUSTOM_ITEM_ROWS := [
	[1, "手锯", "handsaw"], [2, "放大镜", "magnifier"], [3, "干扰器", "jammer"],
	[4, "香烟", "cigarettes"], [5, "啤酒", "beer"], [6, "燃烧手机", "burner_phone"],
	[8, "肾上腺素", "adrenaline"], [9, "逆变器", "inverter"], [10, "指示器遥控器", "remote"]
]


func _close_custom_overlay() -> void:
	if custom_overlay != null and is_instance_valid(custom_overlay):
		custom_overlay.queue_free()
	custom_overlay = null
	custom_controls = {}


func _on_custom_rules_pressed() -> void:
	_capture_setup_fields()
	_close_custom_overlay()
	var rules := _normalize_custom_rules(settings.get("custom_rules", {}))
	custom_controls = {}
	custom_overlay = ColorRect.new()
	(custom_overlay as ColorRect).color = Color(0.0, 0.0, 0.0, 0.82)
	(custom_overlay as ColorRect).mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(custom_overlay)
	custom_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var center := CenterContainer.new()
	custom_overlay.add_child(center)
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var panel := _panel(C_PANEL, C_ACCENT, 18, 14, 18, 14)
	panel.custom_minimum_size = Vector2(780, 506)
	center.add_child(panel)
	var v := _vbox(6)
	panel.add_child(v)
	v.add_child(_label("自定义道具与子弹 · 原版规则", 19, C_ACCENT))
	v.add_child(_wrapped_label("关闭时全部使用原版随机规则；开启后以下设置应用到所有轮次与 4 次循环装填。数量填 -1 表示随机。", 11, C_MUTED))
	v.add_child(_hsep())
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.follow_focus = false
	v.add_child(scroll)
	var fields := _vbox(7)
	fields.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(fields)
	var enable_chk := CheckBox.new()
	enable_chk.text = "启用自定义规则（关闭则使用原版随机：生命、子弹、道具全部默认）"
	enable_chk.button_pressed = bool(rules.enabled)
	fields.add_child(enable_chk)
	custom_controls["enabled"] = enable_chk
	var health_row := _hbox(8)
	fields.add_child(health_row)
	health_row.add_child(_fixed_label("起始生命", 88))
	var health_spin := SpinBox.new()
	health_spin.min_value = -1; health_spin.max_value = 10; health_spin.step = 1
	health_spin.value = int(rules.starting_health)
	health_spin.suffix = "（-1 = 随机）"
	health_spin.custom_minimum_size = Vector2(150, 0)
	health_spin.tooltip_text = "每名玩家本轮起始生命值；-1 表示使用原版随机范围（2 人 3–4，3 人 4–5，4 人 3–5）。"
	health_row.add_child(health_spin)
	custom_controls["starting_health"] = health_spin
	fields.add_child(_hsep())
	fields.add_child(_label("道具设置（取消勾选 = 本局不生成该道具）", 13, C_ACCENT))
	var item_controls: Dictionary = {}
	for meta in CUSTOM_ITEM_ROWS:
		var item_id := int(meta[0])
		var id_key := str(item_id)
		var ic: Dictionary = rules.items[id_key]
		var row := _hbox(6)
		fields.add_child(row)
		var chk := CheckBox.new()
		chk.text = "%s  %s" % [str(meta[1]), str(meta[2])]
		chk.button_pressed = bool(ic.enabled)
		chk.custom_minimum_size = Vector2(230, 0)
		chk.add_theme_font_size_override("font_size", 12)
		row.add_child(chk)
		row.add_child(_label("每人上限", 11, C_MUTED))
		var per_spin := SpinBox.new()
		per_spin.min_value = 0; per_spin.max_value = 16; per_spin.step = 1
		per_spin.value = int(ic.per_player)
		per_spin.custom_minimum_size = Vector2(76, 0)
		row.add_child(per_spin)
		row.add_child(_label("场上上限", 11, C_MUTED))
		var table_spin := SpinBox.new()
		table_spin.min_value = 0; table_spin.max_value = 64; table_spin.step = 1
		table_spin.value = int(ic.max_table)
		table_spin.custom_minimum_size = Vector2(76, 0)
		row.add_child(table_spin)
		row.add_child(_expander())
		item_controls[id_key] = {"enabled": chk, "per_player": per_spin, "max_table": table_spin}
	custom_controls["items"] = item_controls
	fields.add_child(_hsep())
	fields.add_child(_label("弹匣设置（4 个装填循环；-1 = 随机）", 13, C_ACCENT))
	var shell_controls: Array = []
	for i in range(4):
		var sh: Dictionary = rules.shells[i]
		var srow := _hbox(6)
		fields.add_child(srow)
		srow.add_child(_fixed_label("装填 %d" % (i + 1), 68))
		var sdict := {}
		for pair in [["lives", "实弹", 9], ["blanks", "空包弹", 9], ["items", "道具数", 8]]:
			var key := str(pair[0])
			srow.add_child(_label(str(pair[1]), 11, C_MUTED))
			var spin := SpinBox.new()
			spin.min_value = -1; spin.max_value = int(pair[2]); spin.step = 1
			spin.value = int(sh[key])
			spin.custom_minimum_size = Vector2(74, 0)
			spin.tooltip_text = "-1 表示随机；实弹与空包弹不能同时为 0"
			srow.add_child(spin)
			sdict[key] = spin
		srow.add_child(_expander())
		shell_controls.append(sdict)
	custom_controls["shells"] = shell_controls
	var status := _wrapped_label("", 11, C_RED)
	status.custom_minimum_size = Vector2(0, 20)
	v.add_child(status)
	custom_controls["status"] = status
	var buttons := _hbox(8)
	v.add_child(buttons)
	buttons.add_child(_expander())
	var cancel_btn := _button("取消", _close_custom_overlay, false, 34)
	buttons.add_child(cancel_btn)
	var save_btn := _button("保存", _on_custom_rules_save, true, 34)
	save_btn.custom_minimum_size = Vector2(92, 34)
	buttons.add_child(save_btn)


func _on_custom_rules_save() -> void:
	var enabled_chk: CheckBox = custom_controls.get("enabled")
	var health_spin: SpinBox = custom_controls.get("starting_health")
	var status: Label = custom_controls.get("status")
	var health := int(health_spin.value) if health_spin != null else -1
	if enabled_chk != null and enabled_chk.button_pressed and health == 0:
		if status != null:
			status.text = "起始生命不能为 0；填 -1 使用原版随机，或 1–10 的固定值。"
		return
	var item_map: Dictionary = {}
	var item_controls: Dictionary = custom_controls.get("items", {})
	for id_key in item_controls.keys():
		var ic: Dictionary = item_controls[id_key]
		item_map[id_key] = {
			"per_player": int(ic.per_player.value),
			"max_table": int(ic.max_table.value),
			"enabled": bool(ic.enabled.button_pressed)
		}
	var shells: Array = []
	var shell_controls: Array = custom_controls.get("shells", [])
	for i in range(shell_controls.size()):
		var sd: Dictionary = shell_controls[i]
		var lives := int(sd.lives.value)
		var blanks := int(sd.blanks.value)
		var items := int(sd.items.value)
		if enabled_chk != null and enabled_chk.button_pressed and lives >= 0 and blanks >= 0 and lives + blanks == 0:
			if status != null:
				status.text = "装填 %d 的实弹和空包弹不能同时为 0（至少填 1）；-1 表示随机。" % (i + 1)
			return
		shells.append({"lives": lives, "blanks": blanks, "items": items})
	settings.custom_rules = {
		"enabled": bool(enabled_chk.button_pressed) if enabled_chk != null else false,
		"starting_health": health,
		"items": item_map,
		"shells": shells
	}
	_close_custom_overlay()
	_save_settings()
	_show_setup()


func _apply_custom_rules_to_cust(cust: Dictionary) -> void:
	var rules := _normalize_custom_rules(settings.get("custom_rules", {}))
	if not bool(rules.enabled):
		return
	for r in cust.round_property_array:
		if not (r is Dictionary):
			continue
		r["starting_health"] = int(rules.starting_health)
		var ips = r.get("item_properties", [])
		if ips is Array:
			for ip in ips:
				if ip is Dictionary and rules.items.has(str(int(ip.get("item_id", 0)))):
					var ic: Dictionary = rules.items[str(int(ip.get("item_id", 0)))]
					ip["max_per_player"] = int(ic.per_player)
					ip["max_on_table"] = int(ic.max_table)
					ip["is_ingame"] = bool(ic.enabled)
		var sp = r.get("shell_load_properties", [])
		if not (sp is Array):
			sp = []
		while sp.size() < 4:
			var extra := {"sequence_index": sp.size(), "number_of_blanks": -1, "number_of_lives": -1, "number_of_items": -1}
			sp.append(extra)
		for i in range(4):
			if not (sp[i] is Dictionary):
				sp[i] = {"sequence_index": i}
			sp[i]["sequence_index"] = i
			sp[i]["number_of_lives"] = int(rules.shells[i].lives)
			sp[i]["number_of_blanks"] = int(rules.shells[i].blanks)
			sp[i]["number_of_items"] = int(rules.shells[i].items)
		r["shell_load_properties"] = sp


func _on_config_pressed(seat: int) -> void:
	_capture_setup_fields()
	if config_overlay != null and is_instance_valid(config_overlay):
		config_overlay.queue_free()
	config_editing_seat = seat
	config_controls = {}
	var cfg: Dictionary = settings.configs[seat]
	config_overlay = ColorRect.new()
	config_overlay.color = Color(0.0, 0.0, 0.0, 0.76)
	config_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(config_overlay)
	config_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var center := CenterContainer.new()
	config_overlay.add_child(center)
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var panel := _panel(C_PANEL, C_ACCENT, 18, 14, 18, 14)
	# 固定弹窗高度并把字段放进 ScrollContainer，窗口较矮时整个设置页仍可上下滚动。
	panel.custom_minimum_size = Vector2(680, 506)
	center.add_child(panel)
	var v := _vbox(8)
	panel.add_child(v)
	v.add_child(_label("AI 设置 · %d 号位「%s」" % [seat + 1, _short_name(str(settings.names[seat]), 24)], 18, C_ACCENT))
	var mode_row := _hbox(8)
	v.add_child(mode_row)
	mode_row.add_child(_fixed_label("AI 来源", 88))
	var mode_opt := OptionButton.new()
	mode_opt.add_item("内置机制（本地策略，无需联网）")
	mode_opt.add_item("大语言模型 API（OpenAI / Anthropic 兼容）")
	mode_opt.selected = 1 if str(cfg.mode) == "llm" else 0
	mode_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mode_opt.item_selected.connect(_on_dialog_mode_changed)
	mode_row.add_child(mode_opt)
	config_controls["mode"] = mode_opt
	v.add_child(_hsep())
	var fields_scroll := ScrollContainer.new()
	fields_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	fields_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	fields_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	fields_scroll.follow_focus = false
	v.add_child(fields_scroll)
	config_controls["fields_scroll"] = fields_scroll
	var fields := _vbox(6)
	fields.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	fields_scroll.add_child(fields)
	config_controls["fields"] = fields

	var preset_row := _hbox(8)
	fields.add_child(preset_row)
	preset_row.add_child(_fixed_label("接口预设", 88))
	var preset_opt := OptionButton.new()
	for key in PRESET_ORDER:
		preset_opt.add_item(str(PRESETS[key].label))
	preset_opt.selected = maxi(0, PRESET_ORDER.find(str(cfg.preset)))
	preset_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	preset_opt.item_selected.connect(_on_preset_selected)
	preset_row.add_child(preset_opt)
	config_controls["preset"] = preset_opt

	var proto_row := _hbox(8)
	fields.add_child(proto_row)
	proto_row.add_child(_fixed_label("接口协议", 88))
	var proto_opt := OptionButton.new()
	proto_opt.add_item("OpenAI 兼容 · /chat/completions")
	proto_opt.add_item("Anthropic Messages · /v1/messages（中转站/Claude）")
	proto_opt.selected = 1 if str(cfg.get("protocol", "openai")) == "anthropic" else 0
	proto_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	proto_opt.item_selected.connect(_on_protocol_selected)
	proto_row.add_child(proto_opt)
	config_controls["protocol"] = proto_opt

	var url_row := _hbox(8)
	fields.add_child(url_row)
	url_row.add_child(_fixed_label("API 地址", 88))
	var url_edit := LineEdit.new()
	url_edit.text = str(cfg.base_url)
	url_edit.placeholder_text = "中转站/接口根地址，或完整 .../chat/completions、.../v1/messages"
	url_edit.max_length = 0
	url_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	url_edit.tooltip_text = "OpenAI 协议：填到 /v1 或完整 /chat/completions；Anthropic 协议：填到 /v1 或完整 /v1/messages；只填中转站根地址时程序按协议自动补全。"
	url_edit.text_changed.connect(_on_model_url_edited)
	url_row.add_child(url_edit)
	config_controls["base_url"] = url_edit

	var model_row := _hbox(8)
	fields.add_child(model_row)
	model_row.add_child(_fixed_label("模型名称", 88))
	var model_edit := LineEdit.new()
	model_edit.text = str(cfg.model)
	model_edit.placeholder_text = "例如 qwen2.5:7b / gpt-4o-mini / deepseek-chat / claude-sonnet-4-5"
	model_edit.max_length = 0
	model_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	model_row.add_child(model_edit)
	config_controls["model"] = model_edit
	var fetch_btn := _button("拉取模型", _on_fetch_models_pressed, false, 32)
	fetch_btn.add_theme_font_size_override("font_size", 12)
	fetch_btn.custom_minimum_size = Vector2(86, 32)
	fetch_btn.tooltip_text = "从当前 API 地址拉取模型列表（GET /v1/models）；也可以直接手动填写模型名称。"
	model_row.add_child(fetch_btn)
	config_controls["fetch_models"] = fetch_btn

	var pick_row := _hbox(8)
	pick_row.visible = false
	fields.add_child(pick_row)
	pick_row.add_child(_fixed_label("选择模型", 88))
	var pick_opt := OptionButton.new()
	pick_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pick_opt.item_selected.connect(_on_model_selected)
	pick_row.add_child(pick_opt)
	config_controls["model_pick_row"] = pick_row
	config_controls["model_pick"] = pick_opt

	var key_row := _hbox(8)
	fields.add_child(key_row)
	key_row.add_child(_fixed_label("API Key", 88))
	var key_edit := LineEdit.new()
	key_edit.text = str(cfg.api_key)
	key_edit.placeholder_text = "本地 Ollama / LM Studio 可留空"
	key_edit.max_length = 0
	key_edit.secret = true
	key_edit.secret_character = "●"
	key_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	key_row.add_child(key_edit)
	config_controls["api_key"] = key_edit
	var reveal := CheckBox.new()
	reveal.text = "显示"
	reveal.toggled.connect(func(on: bool): key_edit.secret = not on)
	key_row.add_child(reveal)

	var params_row := _hbox(8)
	fields.add_child(params_row)
	params_row.add_child(_fixed_label("采样 / 超时", 88))
	params_row.add_child(_label("温度", 12, C_MUTED))
	var temp_spin := SpinBox.new()
	temp_spin.min_value = 0.0; temp_spin.max_value = 2.0; temp_spin.step = 0.1
	temp_spin.value = float(cfg.temperature)
	temp_spin.custom_minimum_size = Vector2(84, 0)
	params_row.add_child(temp_spin)
	config_controls["temperature"] = temp_spin
	params_row.add_child(_label("超时", 12, C_MUTED))
	var timeout_spin := SpinBox.new()
	timeout_spin.min_value = 5; timeout_spin.max_value = 300; timeout_spin.step = 1
	timeout_spin.value = int(cfg.timeout)
	timeout_spin.suffix = " 秒"
	timeout_spin.custom_minimum_size = Vector2(112, 0)
	params_row.add_child(timeout_spin)
	config_controls["timeout"] = timeout_spin
	params_row.add_child(_label("输出", 12, C_MUTED))
	var tokens_spin := SpinBox.new()
	tokens_spin.min_value = 64; tokens_spin.max_value = 32768; tokens_spin.step = 64
	tokens_spin.value = int(cfg.get("max_tokens", 1024))
	tokens_spin.suffix = " tok"
	tokens_spin.custom_minimum_size = Vector2(106, 0)
	tokens_spin.tooltip_text = "Anthropic Messages 请求的 max_tokens（必填）；OpenAI 协议不发送该字段。"
	params_row.add_child(tokens_spin)
	config_controls["max_tokens"] = tokens_spin
	params_row.add_child(_expander())

	# 推理强度控制（实际显示英文等级）与 ⚡ 1.5x 加速开关。
	var effort_row := _hbox(8)
	fields.add_child(effort_row)
	effort_row.add_child(_fixed_label("Effort", 88))
	var effort_slider := HSlider.new()
	effort_slider.min_value = 0; effort_slider.max_value = EFFORT_LEVELS.size() - 1; effort_slider.step = 1
	var effort_loaded := str(cfg.get("reasoning_effort", "off")).to_lower()
	var effort_index := 0
	for i in range(EFFORT_LEVELS.size()):
		if EFFORT_LEVELS[i].to_lower() == effort_loaded:
			effort_index = i
			break
	effort_slider.value = effort_index
	effort_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	effort_slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	effort_slider.tooltip_text = "Reasoning effort: Off < Minimal < Low < Medium < High < XHigh < Max < Ultra"
	effort_row.add_child(effort_slider)
	var effort_value := _label(EFFORT_LEVELS[effort_index], 13, C_ACCENT)
	effort_value.custom_minimum_size = Vector2(68, 0)
	effort_value.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	effort_row.add_child(effort_value)
	effort_slider.value_changed.connect(_on_effort_slider_changed.bind(effort_value))
	config_controls["effort"] = effort_slider
	config_controls["effort_label"] = effort_value
	var fast_btn := _button("⚡ 1.5x", Callable(), false, 30)
	fast_btn.toggle_mode = true
	fast_btn.button_pressed = bool(cfg.get("fast_mode", false))
	fast_btn.add_theme_font_size_override("font_size", 12)
	fast_btn.custom_minimum_size = Vector2(108, 30)
	fast_btn.tooltip_text = "1.5x speed mode. When ON, sends speed=1.5 to supported APIs/relays."
	fast_btn.toggled.connect(_on_fast_mode_toggled.bind(fast_btn))
	_on_fast_mode_toggled(fast_btn.button_pressed, fast_btn)
	effort_row.add_child(fast_btn)
	config_controls["fast_mode"] = fast_btn

	var extra_l := _label("追加系统提示（可选，仅对该席位生效）", 12, C_MUTED)
	fields.add_child(extra_l)
	var extra_edit := TextEdit.new()
	extra_edit.text = str(cfg.extra_system)
	extra_edit.placeholder_text = "例如：你性格嚣张，喜欢在必胜时嘲讽对手。规则与战局仍以程序输入为准。"
	extra_edit.custom_minimum_size = Vector2(0, 66)
	extra_edit.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	extra_edit.scroll_fit_content_height = false
	fields.add_child(extra_edit)
	config_controls["extra_system"] = extra_edit

	var status := _wrapped_label("选择「大语言模型 API」后填写接口信息；点击「测试连接」会发送一次最小对话请求。", 12, C_MUTED)
	status.custom_minimum_size = Vector2(0, 34)
	fields.add_child(status)
	config_controls["status"] = status

	var sync_check := CheckBox.new()
	sync_check.text = "保存时把这份 AI 配置同步到所有其他席位"
	sync_check.button_pressed = false
	v.add_child(sync_check)
	config_controls["sync"] = sync_check

	var buttons := _hbox(8)
	v.add_child(buttons)
	var test_btn := _button("测试连接", _on_config_test, false, 34)
	buttons.add_child(test_btn)
	config_controls["test"] = test_btn
	buttons.add_child(_expander())
	var cancel_btn := _button("取消", _on_config_cancel, false, 34)
	buttons.add_child(cancel_btn)
	var save_btn := _button("保存", _on_config_save, true, 34)
	save_btn.custom_minimum_size = Vector2(92, 34)
	buttons.add_child(save_btn)

	_apply_dialog_mode_state()


func _on_dialog_mode_changed(_index: int) -> void:
	_apply_dialog_mode_state()


func _on_protocol_selected(_index: int) -> void:
	_invalidate_model_picker()
	_apply_dialog_mode_state()


func _on_effort_slider_changed(value: float, value_label: Label) -> void:
	var idx := clampi(int(round(value)), 0, EFFORT_LEVELS.size() - 1)
	if value_label != null and is_instance_valid(value_label):
		value_label.text = EFFORT_LEVELS[idx]


func _on_fast_mode_toggled(enabled: bool, btn: Button) -> void:
	if btn != null and is_instance_valid(btn):
		btn.text = "⚡ 1.5x ON" if enabled else "⚡ 1.5x OFF"


func _invalidate_model_picker() -> void:
	var pick_row: Control = config_controls.get("model_pick_row")
	if pick_row != null and is_instance_valid(pick_row):
		pick_row.visible = false
	var pick_opt: OptionButton = config_controls.get("model_pick")
	if pick_opt != null and is_instance_valid(pick_opt):
		pick_opt.clear()


func _on_model_url_edited(_new_text: String) -> void:
	_invalidate_model_picker()


func _on_model_selected(index: int) -> void:
	var pick_opt: OptionButton = config_controls.get("model_pick")
	var model_edit: LineEdit = config_controls.get("model")
	if pick_opt == null or model_edit == null or index < 0:
		return
	var model_id := str(pick_opt.get_item_metadata(index))
	if model_id != "":
		model_edit.text = model_id


func _on_fetch_models_pressed() -> void:
	var cfg := _dialog_cfg_from_controls()
	var status: Label = config_controls.get("status")
	var fetch_btn: Button = config_controls.get("fetch_models")
	if cfg.mode != "llm":
		return
	if str(cfg.base_url).strip_edges() == "":
		if status != null:
			status.add_theme_color_override("font_color", C_RED)
			status.text = "请先填写 API 地址，再拉取模型列表；也可以直接手动填写模型名称。"
		return
	if fetch_btn != null:
		fetch_btn.disabled = true
	var proto_preview: String = provider.build_models_endpoint(str(cfg.base_url), str(cfg.get("protocol", "openai")))
	if status != null:
		status.add_theme_color_override("font_color", C_MUTED)
		status.text = "正在拉取模型列表：GET %s …" % proto_preview
	var res: Dictionary = await provider.fetch_models(cfg)
	if status == null or not is_instance_valid(status):
		return
	if fetch_btn != null and is_instance_valid(fetch_btn) and cfg.mode == "llm":
		fetch_btn.disabled = false
	if not bool(res.get("ok", false)):
		status.add_theme_color_override("font_color", C_RED)
		status.text = "拉取失败：%s" % str(res.get("error", "未知错误"))
		return
	var models: Array = res.get("models", [])
	var pick_row: Control = config_controls.get("model_pick_row")
	var pick_opt: OptionButton = config_controls.get("model_pick")
	var model_edit: LineEdit = config_controls.get("model")
	if pick_row == null or pick_opt == null or model_edit == null:
		return
	pick_opt.clear()
	var current_model := model_edit.text.strip_edges()
	var selected_idx := 0
	var matched := false
	for i in range(models.size()):
		var m: Dictionary = models[i]
		var mid := str(m.get("id", ""))
		var disp := str(m.get("display", ""))
		var label := mid if (disp == "" or disp == mid) else "%s  —  %s" % [mid, disp]
		pick_opt.add_item(label)
		pick_opt.set_item_metadata(i, mid)
		if mid == current_model:
			selected_idx = i
			matched = true
	if current_model == "" or not matched:
		# 当前模型名不在列表里时默认选第一项并填入，用户仍可自由手动改写。
		selected_idx = 0
		pick_opt.select(0)
		model_edit.text = str(pick_opt.get_item_metadata(0))
	else:
		pick_opt.select(selected_idx)
	pick_row.visible = true
	status.add_theme_color_override("font_color", C_ACCENT)
	status.text = "已从接口拉取 %d 个模型。可在「选择模型」切换，也可直接在模型名称框手动输入。" % models.size()


func _apply_dialog_mode_state() -> void:
	var mode_opt: OptionButton = config_controls.get("mode")
	if mode_opt == null:
		return
	var is_llm := mode_opt.selected == 1
	var fields: VBoxContainer = config_controls.get("fields")
	if fields != null:
		fields.modulate = Color(1, 1, 1, 1.0 if is_llm else 0.45)
		for child in fields.get_children():
			_set_disable_recursive(child, not is_llm)
	var test_btn: Button = config_controls.get("test")
	if test_btn != null:
		test_btn.disabled = not is_llm
	var status: Label = config_controls.get("status")
	if status != null:
		if not is_llm:
			status.text = "内置机制使用本地概率推理与道具策略，不发送任何网络请求。"
		else:
			var proto_opt: OptionButton = config_controls.get("protocol")
			var is_anth := proto_opt != null and proto_opt.selected == 1
			status.text = "Anthropic Messages：POST /v1/messages，x-api-key + anthropic-version（同时带 Bearer 兼容中转站）；本机无 CORS 限制。" if is_anth else "OpenAI 兼容：POST /chat/completions；本机接口无 CORS 限制。可点击「测试连接」。"


func _set_disable_recursive(node: Node, disabled_state: bool) -> void:
	if node is LineEdit or node is TextEdit:
		node.set("editable", not disabled_state)
		(node as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE if disabled_state else Control.MOUSE_FILTER_STOP
	elif node is OptionButton or node is SpinBox or node is CheckBox or node is Button or node is HSlider:
		node.set("disabled", disabled_state)
	for child in node.get_children():
		_set_disable_recursive(child, disabled_state)


func _on_preset_selected(index: int) -> void:
	if index < 0 or index >= PRESET_ORDER.size():
		return
	var key: String = PRESET_ORDER[index]
	config_controls["preset"].selected = index
	_invalidate_model_picker()
	if key != "custom":
		var url_edit: LineEdit = config_controls.get("base_url")
		var model_edit: LineEdit = config_controls.get("model")
		if url_edit != null:
			url_edit.text = str(PRESETS[key].base_url)
		if model_edit != null:
			model_edit.text = str(PRESETS[key].model)


func _dialog_cfg_from_controls() -> Dictionary:
	var mode_opt: OptionButton = config_controls.get("mode")
	var preset_opt: OptionButton = config_controls.get("preset")
	var url_edit: LineEdit = config_controls.get("base_url")
	var model_edit: LineEdit = config_controls.get("model")
	var key_edit: LineEdit = config_controls.get("api_key")
	var temp_spin: SpinBox = config_controls.get("temperature")
	var timeout_spin: SpinBox = config_controls.get("timeout")
	var tokens_spin: SpinBox = config_controls.get("max_tokens")
	var effort_slider: HSlider = config_controls.get("effort")
	var fast_btn: Button = config_controls.get("fast_mode")
	var proto_opt: OptionButton = config_controls.get("protocol")
	var extra_edit: TextEdit = config_controls.get("extra_system")
	var preset_key: String = PRESET_ORDER[clampi(preset_opt.selected, 0, PRESET_ORDER.size() - 1)] if preset_opt != null else "custom"
	return {
		"mode": "llm" if mode_opt != null and mode_opt.selected == 1 else "builtin",
		"protocol": "anthropic" if proto_opt != null and proto_opt.selected == 1 else "openai",
		"preset": preset_key,
		"base_url": url_edit.text if url_edit != null else "",
		"model": model_edit.text if model_edit != null else "",
		"api_key": key_edit.text if key_edit != null else "",
		"temperature": float(temp_spin.value) if temp_spin != null else 0.4,
		"timeout": int(timeout_spin.value) if timeout_spin != null else 45,
		"max_tokens": int(tokens_spin.value) if tokens_spin != null else 1024,
		"reasoning_effort": EFFORT_LEVELS[clampi(int(round(effort_slider.value)), 0, EFFORT_LEVELS.size() - 1)].to_lower() if effort_slider != null else "off",
		"fast_mode": bool(fast_btn.button_pressed) if fast_btn != null else false,
		"extra_system": extra_edit.text if extra_edit != null else ""
	}


func _on_config_save() -> void:
	if config_editing_seat < 0:
		return
	var cfg := _dialog_cfg_from_controls()
	if cfg.mode == "llm":
		if str(cfg.base_url).strip_edges() == "" or str(cfg.model).strip_edges() == "":
			var status: Label = config_controls.get("status")
			if status != null:
				status.add_theme_color_override("font_color", C_RED)
				status.text = "LLM 模式至少需要填写 API 地址与模型名称。"
			return
	settings.configs[config_editing_seat] = cfg
	if config_editing_seat == 0 and str(settings.mode_key) == MODE_MULTI and not bool(settings.multi_host_human):
		pass
	var sync_check: CheckBox = config_controls.get("sync")
	if sync_check != null and sync_check.button_pressed:
		for i in range(4):
			settings.configs[i] = cfg.duplicate(true)
	if config_overlay != null and is_instance_valid(config_overlay):
		config_overlay.queue_free()
	config_overlay = null
	config_controls = {}
	_save_settings()
	_show_setup()


func _on_config_cancel() -> void:
	config_editing_seat = -1
	config_controls = {}
	if config_overlay != null and is_instance_valid(config_overlay):
		config_overlay.queue_free()
	config_overlay = null


func _on_config_test() -> void:
	var cfg := _dialog_cfg_from_controls()
	var status: Label = config_controls.get("status")
	var test_btn: Button = config_controls.get("test")
	if cfg.mode != "llm":
		return
	if str(cfg.base_url).strip_edges() == "" or str(cfg.model).strip_edges() == "":
		if status != null:
			status.add_theme_color_override("font_color", C_RED)
			status.text = "请先填写 API 地址与模型名称。"
		return
	if test_btn != null:
		test_btn.disabled = true
	if status != null:
		status.add_theme_color_override("font_color", C_MUTED)
		status.text = "正在连接 %s …" % provider.build_endpoint(str(cfg.base_url), str(cfg.get("protocol", "openai")))
	var res: Dictionary = await provider.test_connection(cfg)
	if status == null or not is_instance_valid(status):
		return
	if test_btn != null and is_instance_valid(test_btn) and cfg.mode == "llm":
		test_btn.disabled = false
	if bool(res.get("ok", false)):
		status.add_theme_color_override("font_color", C_ACCENT)
		status.text = "连接成功，模型回复：%s" % str(res.get("message", ""))
	else:
		status.add_theme_color_override("font_color", C_RED)
		status.text = "连接失败：%s" % str(res.get("error", "未知错误"))


# ═══════════════════════════════════════════════════════════════════════
# 开始对局
# ═══════════════════════════════════════════════════════════════════════

func _on_start_pressed() -> void:
	_capture_setup_fields()
	_save_settings()
	var player_cfgs := _build_player_configs()
	var mk := str(settings.mode_key)
	var opts := {
		"rounds": clampi(int(settings.rounds), 1, 7),
		"loads_per_round": clampi(int(settings.loads_per_round), 2, 4),
		"pool_mode": "multi" if mk == MODE_MULTI else "single",
		"speed": clampf(float(settings.speed), 0.25, 3.0)
	}
	_last_player_cfgs = player_cfgs
	_last_options = opts
	_launch_match(player_cfgs, opts)


func _build_player_configs() -> Array:
	var roster := _get_roster()
	var out: Array = []
	for info in roster:
		var seat := int(info.seat)
		var kind := str(info.kind)
		var cfg := _default_seat_cfg()
		var engine_kind := kind
		if kind == "ai":
			var sc: Dictionary = settings.configs[seat]
			var mode := "llm" if str(sc.get("mode", "builtin")) == "llm" else "builtin"
			cfg = sc.duplicate(true)
			cfg["mode"] = mode
			engine_kind = mode
		out.append({
			"name": str(settings.names[seat]),
			"kind": engine_kind,
			"provider": cfg
		})
	return out


func _launch_match(player_cfgs: Array, opts: Dictionary) -> void:
	game_token += 1
	active_drive_token = -1
	if provider != null:
		provider.cancel_all()
	if picker_overlay != null and is_instance_valid(picker_overlay):
		picker_overlay.queue_free()
	picker_overlay = null
	var count := player_cfgs.size()
	var sockets: Array = [1, 3] if count == 2 else range(count)
	var entries: Array = []
	for i in range(count):
		var cfg: Dictionary = player_cfgs[i]
		var kind := str(cfg.get("kind", "builtin"))
		entries.append({
			"socket": int(sockets[i]),
			"user_id": 1234 if i == 0 else 100 + i,
			"name": str(cfg.get("name", "")),
			"cpu": kind != "human",
			"kind": kind,
			"provider": cfg.get("provider", {})
		})
	var rounds_n := clampi(int(opts.get("rounds", 3)), 1, 7)
	LogStore.begin_match({"mode": str(settings.mode_key), "rounds": rounds_n})
	GlobalVariables.ai_room_config = {
		"players": entries,
		"rounds": rounds_n,
		"speed": clampf(float(opts.get("speed", 1.0)), 0.25, 3.0)
	}
	# 使用原版多人调试房的本地管线：不访问 Steam 网络，全部由本进程原版场景执行。
	var skip_intro := false
	for cli_arg in OS.get_cmdline_user_args():
		if str(cli_arg).begins_with("--ai-test="):
			skip_intro = true
	if "--ai-play-intro" in OS.get_cmdline_user_args():
		skip_intro = false
	GlobalVariables.mp_debugging = true
	GlobalVariables.ai_local_enabled = true
	GlobalVariables.skipping_intro = skip_intro
	GlobalVariables.timeouts_enabled = false
	GlobalVariables.printing_packets = false
	GlobalVariables.mp_printing_to_console = false
	GlobalVariables.debug_round_index_to_end_game_at = rounds_n - 1
	var cust: Dictionary = GlobalVariables.debug_match_customization.duplicate(true)
	cust["number_of_rounds"] = rounds_n
	cust["skipping_intro"] = skip_intro
	var rp: Array = cust.get("round_property_array", [])
	while rp.size() < rounds_n:
		var extra: Dictionary = rp[rp.size() - 1].duplicate(true)
		extra["round_index"] = rp.size()
		rp.append(extra)
	if rp.size() > rounds_n:
		rp.resize(rounds_n)
	cust["round_property_array"] = rp
	_apply_custom_rules_to_cust(cust)
	GlobalVariables.active_match_customization_dictionary = cust
	# 原版调试多人模式以 1234 作为本机主机 id；其余席位为本地 AI/模拟玩家。
	GlobalSteam.STEAM_ID = 1234
	GlobalSteam.HOST_ID = 1234
	GlobalSteam.ONLINE = true
	GlobalSteam.STEAM_NAME = str(entries[0].get("name", ""))
	GlobalSteam.LOBBY_ID = 0
	print("[AI Setup] 进入原版 3D 场景：", count, " 人，", rounds_n, " 轮")
	get_tree().change_scene_to_file("res://multiplayer/scenes/mp_main.tscn")


# ═══════════════════════════════════════════════════════════════════════
# 对局界面构建
# ═══════════════════════════════════════════════════════════════════════

func _build_game_ui() -> void:
	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 12)
	margin.add_theme_constant_override("margin_right", 12)
	margin.add_theme_constant_override("margin_top", 8)
	margin.add_theme_constant_override("margin_bottom", 10)
	screen_root.add_child(margin)
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var root_v := _vbox(6)
	margin.add_child(root_v)

	var header := _hbox(8)
	root_v.add_child(header)
	header.add_child(_label("BUCKSHOT ROULETTE  //  AI 竞技场", 17, C_ACCENT))
	game_ui["header_status"] = _label("", 13, C_MUTED)
	game_ui["header_status"].size_flags_horizontal = Control.SIZE_EXPAND_FILL
	game_ui["header_status"].horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	game_ui["header_status"].clip_text = true
	header.add_child(game_ui["header_status"])
	var back_btn := _button("返回设置", _on_game_back_pressed, false, 28)
	back_btn.add_theme_font_size_override("font_size", 12)
	header.add_child(back_btn)
	root_v.add_child(_hsep())

	var body := _hbox(9)
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root_v.add_child(body)

	# 左侧：玩家卡片 + 枪膛 + 操作区
	var left := _vbox(7)
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left.size_flags_vertical = Control.SIZE_EXPAND_FILL
	left.size_flags_stretch_ratio = 1.0
	body.add_child(left)
	var cards_box := _hbox(6)
	cards_box.custom_minimum_size = Vector2(0, 120)
	left.add_child(cards_box)
	game_ui["cards_box"] = cards_box

	var chamber_panel := _panel(Color(0.065, 0.09, 0.077), C_BORDER, 11, 7, 11, 7)
	left.add_child(chamber_panel)
	var chamber_v := _vbox(4)
	chamber_panel.add_child(chamber_v)
	var ch_top := _hbox(8)
	chamber_v.add_child(ch_top)
	game_ui["round_big"] = _label("第 1 / 1 轮", 16, C_ACCENT)
	ch_top.add_child(game_ui["round_big"])
	game_ui["load_info"] = _label("", 12, C_MUTED)
	ch_top.add_child(game_ui["load_info"])
	ch_top.add_child(_expander())
	game_ui["direction_label"] = _label("", 12, C_MUTED)
	ch_top.add_child(game_ui["direction_label"])
	var ch_mid := _hbox(10)
	chamber_v.add_child(ch_mid)
	game_ui["shells_count"] = _label("弹膛剩余：0 发", 21, C_TEXT)
	ch_mid.add_child(game_ui["shells_count"])
	game_ui["live_count"] = _label("实弹 0", 16, C_RED)
	ch_mid.add_child(game_ui["live_count"])
	game_ui["blank_count"] = _label("空包弹 0", 16, C_BLUE)
	ch_mid.add_child(game_ui["blank_count"])
	ch_mid.add_child(_expander())
	game_ui["saw_label"] = _label("枪管：正常", 12, C_MUTED)
	ch_mid.add_child(game_ui["saw_label"])
	game_ui["last_action"] = _wrapped_label("", 13, C_TEXT)
	game_ui["last_action"].custom_minimum_size = Vector2(0, 20)
	chamber_v.add_child(game_ui["last_action"])
	game_ui["private_info"] = _wrapped_label("", 12, C_TEAL)
	game_ui["private_info"].custom_minimum_size = Vector2(0, 18)
	chamber_v.add_child(game_ui["private_info"])
	game_ui["thinking_label"] = _wrapped_label("", 12, C_ORANGE)
	game_ui["thinking_label"].custom_minimum_size = Vector2(0, 18)
	chamber_v.add_child(game_ui["thinking_label"])

	var action_panel := _panel(Color(0.065, 0.09, 0.077), C_BORDER, 11, 7, 11, 7)
	action_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	left.add_child(action_panel)
	var action_v := _vbox(4)
	action_panel.add_child(action_v)
	var action_title := _label("你的行动", 13, C_ACCENT)
	game_ui["action_title"] = action_title
	action_v.add_child(action_title)
	var human_controls := _vbox(4)
	human_controls.size_flags_vertical = Control.SIZE_EXPAND_FILL
	action_v.add_child(human_controls)
	game_ui["human_controls"] = human_controls

	# 右侧：战局记录
	var log_panel := _panel(C_PANEL, C_BORDER, 10, 8, 10, 8)
	log_panel.custom_minimum_size = Vector2(318, 0)
	log_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_child(log_panel)
	var log_v := _vbox(5)
	log_panel.add_child(log_v)
	var log_title_row := _hbox(6)
	log_v.add_child(log_title_row)
	log_title_row.add_child(_label("战局记录 / AI 发言", 14, C_ACCENT))
	log_title_row.add_child(_expander())
	log_title_row.add_child(_label("仅公开信息", 11, C_MUTED))
	var log_view := RichTextLabel.new()
	log_view.bbcode_enabled = false
	log_view.scroll_active = true
	log_view.scroll_following = true
	log_view.selection_enabled = true
	log_view.size_flags_vertical = Control.SIZE_EXPAND_FILL
	log_view.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	log_view.add_theme_color_override("default_color", C_TEXT)
	log_v.add_child(log_view)
	game_ui["log_view"] = log_view
	log_v.add_child(_label("每个 AI 只收到自己的私有情报；记录栏显示公开结果。", 11, C_MUTED))

	var toast := _label("", 13, C_ORANGE)
	toast.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
	toast.position.y = 510
	toast.visible = false
	toast.mouse_filter = Control.MOUSE_FILTER_IGNORE
	toast.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.9))
	toast.add_theme_constant_override("shadow_offset_y", 2)
	add_child(toast)
	game_ui["toast"] = toast


func _refresh_game() -> void:
	if engine == null or game_ui.is_empty() or screen != "game":
		return
	if not is_instance_valid(game_ui.get("cards_box")):
		return
	# 顶栏
	var active_name: String = engine.get_display_name(engine.current_pid)
	var hdr := "第 %d/%d 轮 · 第 %d/%d 次装填 · 轮到「%s」" % [engine.round_index + 1, engine.rounds_total, engine.load_index, engine.loads_per_round, _short_name(active_name, 18)]
	game_ui["header_status"].text = hdr
	game_ui["header_status"].tooltip_text = "当前行动玩家：" + active_name
	# 玩家卡片
	var cards_box: HBoxContainer = game_ui["cards_box"]
	for c in cards_box.get_children():
		c.queue_free()
	var n: int = engine.players.size()
	for i in range(n):
		var p: Dictionary = engine.players[i]
		var active: bool = (i == int(engine.current_pid)) and not engine.round_over and not engine.match_over
		var dead := not bool(p.alive)
		var border_col: Color = C_ACCENT if active else C_BORDER
		var bg_col: Color = Color(0.105, 0.145, 0.105) if active else Color(0.062, 0.086, 0.075)
		var card := _panel(bg_col, border_col, 7, 6, 7, 6)
		card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		card.custom_minimum_size = Vector2(0, 116)
		cards_box.add_child(card)
		var cv := _vbox(2)
		card.add_child(cv)
		var top := _hbox(4)
		cv.add_child(top)
		var pname := str(p.name)
		var shown := _short_name(pname, 12)
		var name_l := _label(shown, 13, PLAYER_COLORS[i % PLAYER_COLORS.size()] if not dead else C_MUTED)
		name_l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		name_l.clip_text = true
		name_l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		name_l.tooltip_text = (pname if pname != "" else "（无名）") + "\n完整名字（无长度限制）"
		top.add_child(name_l)
		var kind_txt := "你" if str(p.kind) == "human" else ("内置" if str(p.kind) == "builtin" else "LLM")
		var kind_l := _label(kind_txt, 10, C_ACCENT if str(p.kind) != "builtin" else C_MUTED)
		top.add_child(kind_l)
		var hp_col: Color = C_RED if int(p.hp) <= 2 else C_TEXT
		var hp_l := _label("生命 %d/%d" % [int(p.hp), int(p.max_hp)], 14, hp_col if not dead else C_MUTED)
		cv.add_child(hp_l)
		var stats_l := _label("轮胜 %d · 伤害 %d" % [int(engine.round_wins[i]), int(engine.damage_dealt[i])], 11, C_MUTED)
		cv.add_child(stats_l)
		var status_txt: String = "等待"
		var status_col: Color = C_MUTED
		if dead:
			status_txt = "已淘汰"
		elif engine.round_over and int(engine.round_winner_id) == i:
			status_txt = "本轮胜者"
			status_col = C_ACCENT
		elif active:
			status_txt = "▶ 行动中"
			status_col = C_ACCENT
		elif int(p.skip_turns) > 0:
			status_txt = "跳过 ×%d" % int(p.skip_turns)
			status_col = C_ORANGE
		var st_l := _label(status_txt, 11, status_col)
		cv.add_child(st_l)
		var counts: Dictionary = {}
		var order_items: Array = []
		for it in p.items:
			if not counts.has(it):
				counts[it] = 0
				order_items.append(it)
			counts[it] = int(counts[it]) + 1
		var item_parts: Array = []
		for it in order_items:
			item_parts.append("%s×%d" % [Rules.item_zh(str(it)), int(counts[it])])
		var item_text := "无道具" if item_parts.is_empty() else "、".join(item_parts)
		var items_l := _label("道具：" + item_text, 10, C_MUTED)
		items_l.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY
		items_l.max_lines_visible = 2
		items_l.clip_text = true
		items_l.tooltip_text = "道具：" + item_text
		cv.add_child(items_l)
	# 枪膛信息
	game_ui["round_big"].text = "第 %d / %d 轮" % [engine.round_index + 1, engine.rounds_total]
	game_ui["load_info"].text = "第 %d/%d 次装填" % [engine.load_index, engine.loads_per_round]
	game_ui["shells_count"].text = "弹膛剩余：%d 发" % engine.shells.size()
	game_ui["live_count"].text = "实弹 %d" % engine.remaining_live
	game_ui["blank_count"].text = "空包弹 %d" % engine.remaining_blank
	var dir_zh := "顺时针 CW" if engine.turn_direction == 1 else "逆时针 CCW"
	game_ui["direction_label"].text = "回合方向：" + dir_zh
	if engine.sawed:
		game_ui["saw_label"].text = "枪管：已锯短（下一发实弹伤害 2）"
		game_ui["saw_label"].add_theme_color_override("font_color", C_ORANGE)
	else:
		game_ui["saw_label"].text = "枪管：正常"
		game_ui["saw_label"].add_theme_color_override("font_color", C_MUTED)
	var last_text: String = engine.last_action_summary
	if last_text == "":
		last_text = "等待行动…"
	if engine.match_over:
		if engine.match_winner_id >= 0:
			last_text = "比赛结束：%s 夺冠！" % engine.get_display_name(engine.match_winner_id)
		else:
			last_text = "比赛结束：并列第一，平局。"
	game_ui["last_action"].text = "最近事件：" + last_text
	# 私有信息与思考状态
	var human_pid := _first_human_pid()
	var priv_text := ""
	if human_pid == -1:
		priv_text = "观战模式：全部由 AI 行动，程序自动推进。"
	elif engine.match_over or engine.round_over:
		priv_text = "本轮/本场已结束。"
	elif not bool(engine.players[human_pid].alive):
		priv_text = "你已淘汰，正在观战。"
	else:
		var pname_h: String = engine.get_display_name(human_pid)
		priv_text = "你的私有情报（仅你可见）："
		var eff: Array = engine.private_effective_array(human_pid)
		var parts: Array = []
		for i in range(eff.size()):
			if str(eff[i]) != "unknown":
				parts.append("第%d发=%s" % [i + 1, Rules.shell_zh(str(eff[i]))])
		if parts.is_empty():
			priv_text += "当前没有已知或可推断的弹膛信息。"
		else:
			priv_text += "、".join(parts)
		if int(engine.players[human_pid].skip_turns) > 0:
			priv_text += "  ｜ 你将被跳过 %d 个行动回合。" % int(engine.players[human_pid].skip_turns)
	game_ui["private_info"].text = priv_text
	game_ui["thinking_label"].text = current_thinking
	# 行动区
	_refresh_human_controls()
	# 日志
	_refresh_log()


func _first_human_pid() -> int:
	if engine == null:
		return -1
	for p in engine.players:
		if str(p.kind) == "human":
			return int(p.id)
	return -1


func _refresh_human_controls() -> void:
	var box: VBoxContainer = game_ui.get("human_controls")
	if box == null or not is_instance_valid(box):
		return
	for c in box.get_children():
		c.queue_free()
	var human_pid := _first_human_pid()
	var action_title: Label = game_ui.get("action_title")
	if action_title != null and is_instance_valid(action_title):
		if human_pid == -1:
			action_title.text = "观战"
		elif engine.match_over or engine.round_over:
			action_title.text = "行动"
		elif not bool(engine.players[human_pid].alive):
			action_title.text = "观战"
		elif engine.current_pid != human_pid:
			action_title.text = "等待行动"
		else:
			action_title.text = "你的行动"
	if engine.match_over or engine.round_over:
		var t := "比赛已结束。" if engine.match_over else "本轮结束，即将进入下一轮…"
		box.add_child(_wrapped_label(t, 13, C_ACCENT))
		return
	if human_pid == -1:
		box.add_child(_wrapped_label("全 AI 自动对战中。你可以查看每个 AI 的发言与公开战况；私有弹膛信息不会显示在观战界面。", 13, C_MUTED))
		return
	if not bool(engine.players[human_pid].alive):
		box.add_child(_wrapped_label("你已淘汰，当前为观战状态。", 13, C_MUTED))
		return
	if engine.current_pid != human_pid:
		box.add_child(_wrapped_label("等待「%s」行动……" % engine.get_display_name(engine.current_pid), 13, C_MUTED))
		return
	if int(engine.players[human_pid].skip_turns) > 0:
		box.add_child(_wrapped_label("你被跳过本回合，程序将自动推进到下一位玩家。", 13, C_ORANGE))
		return
	var legal: Array = engine.legal_actions_for(human_pid)
	# 射击行
	var shoot_flow := HFlowContainer.new()
	shoot_flow.add_theme_constant_override("h_separation", 5)
	shoot_flow.add_theme_constant_override("v_separation", 4)
	box.add_child(shoot_flow)
	var shoot_title := _label("射击", 12, C_MUTED)
	shoot_title.custom_minimum_size = Vector2(38, 26)
	shoot_title.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	shoot_flow.add_child(shoot_title)
	for a in legal:
		if str(a.get("action", "")) != "shoot":
			continue
		var tid := int(a.get("target_id", -1))
		var tname: String = "自己" if tid == human_pid else engine.get_display_name(tid)
		var txt := "朝自己开枪" if tid == human_pid else "朝 %s 开枪" % _short_name(tname, 10)
		var sb := _button(txt, _on_human_action_pressed.bind(a), tid != human_pid, 29)
		sb.add_theme_font_size_override("font_size", 12)
		sb.tooltip_text = "对「%s」使用当前弹膛中的子弹%s。" % [tname, "（枪管已锯短，实弹伤害 2）" if engine.sawed else ""]
		shoot_flow.add_child(sb)
	# 道具行
	var item_flow := HFlowContainer.new()
	item_flow.add_theme_constant_override("h_separation", 5)
	item_flow.add_theme_constant_override("v_separation", 4)
	box.add_child(item_flow)
	var item_title := _label("道具", 12, C_MUTED)
	item_title.custom_minimum_size = Vector2(38, 26)
	item_title.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	item_flow.add_child(item_title)
	var counts: Dictionary = {}
	var order_items: Array = []
	for it in engine.players[human_pid].items:
		if not counts.has(it):
			counts[it] = 0
			order_items.append(it)
		counts[it] = int(counts[it]) + 1
	var any_item_btn := false
	for it in order_items:
		var item_actions: Array = []
		for a in legal:
			if str(a.get("action", "")) == "use_item" and str(a.get("item", "")) == str(it):
				item_actions.append(a)
		var ib := _button("%s ×%d" % [Rules.item_zh(str(it)), int(counts[it])], _on_item_button_pressed.bind(str(it)), false, 29)
		ib.add_theme_font_size_override("font_size", 12)
		ib.disabled = item_actions.is_empty()
		ib.tooltip_text = Rules.item_desc(str(it))
		item_flow.add_child(ib)
		any_item_btn = true
	if not any_item_btn:
		var none_l := _label("无道具", 12, C_MUTED)
		item_flow.add_child(none_l)
	if not any_item_btn:
		box.add_child(_wrapped_label("先选择射击目标，或先使用恢复/信息道具。道具用完前不必急着开枪。", 11, C_MUTED))


func _refresh_log() -> void:
	var rtl: RichTextLabel = game_ui.get("log_view")
	if rtl == null or not is_instance_valid(rtl):
		return
	rtl.clear()
	var entries: Array = engine.log_entries
	var start := maxi(0, entries.size() - 260)
	for i in range(start, entries.size()):
		var e: Dictionary = entries[i]
		var kind := str(e.get("kind", "info"))
		var col: Color = C_TEXT
		match kind:
			"round":
				col = C_ACCENT
			"load":
				col = C_BLUE
			"item":
				col = C_TEAL
			"shot_live":
				col = C_RED
			"shot_blank":
				col = C_BLUE
			"death":
				col = C_ORANGE
			"skip":
				col = C_MUTED
			"warn":
				col = C_ORANGE
			"match":
				col = C_ACCENT
			"say":
				var say_pid := int(e.get("pid", -1))
				col = PLAYER_COLORS[posmod(say_pid, PLAYER_COLORS.size())] if say_pid >= 0 else C_TEXT
				rtl.push_color(col)
				rtl.add_text("【%s】“%s”" % [engine.get_display_name(say_pid) if say_pid >= 0 else "AI", str(e.get("text", ""))])
				rtl.pop()
				rtl.add_text("\n")
				continue
			_:
				col = C_TEXT
		rtl.push_color(col)
		rtl.add_text(str(e.get("text", "")))
		rtl.pop()
		rtl.add_text("\n")


func _set_thinking_text(text: String) -> void:
	current_thinking = text
	if game_ui.is_empty():
		return
	var l: Label = game_ui.get("thinking_label")
	if l != null and is_instance_valid(l):
		l.text = text


func _show_toast(text: String) -> void:
	_toast_seq += 1
	var seq := _toast_seq
	if game_ui.is_empty():
		return
	var toast: Label = game_ui.get("toast")
	if toast == null or not is_instance_valid(toast):
		return
	toast.text = text
	toast.visible = true
	toast.reset_size()
	toast.position.x = maxf(8.0, (size.x - toast.size.x) * 0.5)
	toast.position.y = maxf(8.0, size.y - 34.0)
	await get_tree().create_timer(2.8).timeout
	if seq == _toast_seq and is_instance_valid(toast):
		toast.visible = false


# ═══════════════════════════════════════════════════════════════════════
# 人类操作
# ═══════════════════════════════════════════════════════════════════════

func _on_human_action_pressed(action: Dictionary) -> void:
	if screen != "game" or engine == null:
		return
	var human_pid := _first_human_pid()
	if human_pid == -1:
		return
	var res: Dictionary = engine.submit_action(human_pid, action)
	if not bool(res.get("ok", false)):
		_show_toast("无法执行：" + str(res.get("error", "未知错误")))
		return
	current_thinking = ""
	_refresh_game()
	_schedule_drive(game_token)


func _on_item_button_pressed(item: String) -> void:
	if screen != "game" or engine == null:
		return
	var human_pid := _first_human_pid()
	if human_pid == -1:
		return
	var legal: Array = engine.legal_actions_for(human_pid)
	var choices: Array = []
	for a in legal:
		if str(a.get("action", "")) == "use_item" and str(a.get("item", "")) == item:
			choices.append(a)
	if choices.is_empty():
		_show_toast("现在无法使用「%s」。" % Rules.item_zh(item))
		return
	if choices.size() == 1:
		_on_human_action_pressed(choices[0])
	else:
		_open_action_picker(item, choices)


func _action_label(action: Dictionary) -> String:
	if str(action.get("action", "")) == "shoot":
		var tid := int(action.get("target_id", -1))
		var human_pid := _first_human_pid()
		if tid == human_pid:
			return "朝自己开枪"
		return "朝「%s」开枪" % _short_name(engine.get_display_name(tid), 16)
	var item := str(action.get("item", ""))
	var base := "使用「%s」" % Rules.item_zh(item)
	if item == "jammer" or item == "handcuffs":
		return "对「%s」%s" % [_short_name(engine.get_display_name(int(action.get("target_id", -1))), 16), base]
	if item == "adrenaline":
		var victim_name := _short_name(engine.get_display_name(int(action.get("target_id", -1))), 14)
		var stolen := str(action.get("steal_item", ""))
		var txt := "夺取「%s」的「%s」并立即使用" % [victim_name, Rules.item_zh(stolen)]
		if action.has("inner_target_id"):
			txt += "（目标：「%s」）" % _short_name(engine.get_display_name(int(action.inner_target_id)), 12)
		return txt
	return base


func _open_action_picker(item: String, choices: Array) -> void:
	if picker_overlay != null and is_instance_valid(picker_overlay):
		picker_overlay.queue_free()
	picker_overlay = ColorRect.new()
	picker_overlay.color = Color(0.0, 0.0, 0.0, 0.72)
	picker_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(picker_overlay)
	picker_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var center := CenterContainer.new()
	picker_overlay.add_child(center)
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var panel := _panel(C_PANEL, C_ACCENT, 16, 12, 16, 12)
	panel.custom_minimum_size = Vector2(520, 0)
	center.add_child(panel)
	var v := _vbox(7)
	panel.add_child(v)
	v.add_child(_label("选择「%s」的目标 / 用法" % Rules.item_zh(item), 16, C_ACCENT))
	v.add_child(_wrapped_label(Rules.item_desc(item), 12, C_MUTED))
	v.add_child(_hsep())
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.follow_focus = false
	scroll.custom_minimum_size = Vector2(0, minf(300.0, 38.0 * choices.size() + 8.0))
	v.add_child(scroll)
	var list := _vbox(5)
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(list)
	for a in choices:
		var b := _button(_action_label(a), _on_picker_choice.bind(a), false, 34)
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.add_theme_font_size_override("font_size", 13)
		list.add_child(b)
	var foot := _hbox(8)
	v.add_child(foot)
	foot.add_child(_expander())
	foot.add_child(_button("取消", _close_picker, false, 32))


func _close_picker() -> void:
	if picker_overlay != null and is_instance_valid(picker_overlay):
		picker_overlay.queue_free()
	picker_overlay = null


func _on_picker_choice(action: Dictionary) -> void:
	_close_picker()
	_on_human_action_pressed(action)


# ═══════════════════════════════════════════════════════════════════════
# AI 回合驱动与 LLM 调用
# ═══════════════════════════════════════════════════════════════════════

func _schedule_drive(token: int) -> void:
	if token != game_token or screen != "game" or engine == null:
		return
	if active_drive_token == token:
		return
	_drive_game(token)


func _drive_game(token: int) -> void:
	active_drive_token = token
	while true:
		if token != game_token or screen != "game" or engine == null:
			break
		if engine.match_over:
			_refresh_game()
			_show_game_over()
			break
		if engine.round_over:
			_refresh_game()
			await _sleep(maxf(0.65, 1.05 * game_speed))
			if token != game_token or screen != "game":
				break
			engine.next_round()
			_refresh_game()
			await _sleep(0.35 * game_speed)
			continue
		var pid: int = int(engine.current_pid)
		if pid < 0 or pid >= engine.players.size():
			break
		var p: Dictionary = engine.players[pid]
		if int(p.skip_turns) > 0:
			_refresh_game()
			await _sleep(0.55 * game_speed)
			if token != game_token or screen != "game":
				break
			engine.apply_skip(pid)
			_refresh_game()
			await _sleep(0.22 * game_speed)
			continue
		if str(p.kind) == "human":
			_refresh_game()
			break
		_refresh_game()
		var kind_label := "内置机制" if str(p.kind) == "builtin" else "LLM API"
		_set_thinking_text("AI 思考中：「%s」（%s）…" % [_short_name(str(p.name)), kind_label])
		await _sleep(0.25 * game_speed)
		if token != game_token or screen != "game":
			break
		var decision: Dictionary = await _get_ai_decision(pid, token)
		if token != game_token or screen != "game":
			break
		if decision.is_empty():
			decision = BuiltinAI.choose(engine.get_view_for(pid))
		var res: Dictionary = engine.submit_action(pid, decision)
		if not bool(res.get("ok", false)):
			engine.add_system_log("%s 的 AI 输出无效（%s），回退到内置策略。" % [engine.get_display_name(pid), str(res.get("error", "未知错误"))], "warn")
			var fallback: Dictionary = BuiltinAI.choose(engine.get_view_for(pid))
			res = engine.submit_action(pid, fallback)
			if not bool(res.get("ok", false)):
				engine.force_skip_current(pid)
		_set_thinking_text("")
		_refresh_game()
		await _sleep(0.58 * game_speed)
	if active_drive_token == token:
		active_drive_token = -1
	if token == game_token and screen == "game" and engine != null and engine.match_over:
		_refresh_game()
		_show_game_over()


func _sleep(seconds: float) -> void:
	await get_tree().create_timer(maxf(0.04, seconds)).timeout


func _get_ai_decision(pid: int, token: int) -> Dictionary:
	if engine == null or pid < 0 or pid >= engine.players.size():
		return {}
	var p: Dictionary = engine.players[pid]
	var view: Dictionary = engine.get_view_for(pid)
	if str(p.kind) == "builtin":
		return BuiltinAI.choose(view)
	var cfg: Dictionary = p.provider
	if cfg.is_empty():
		cfg = _default_seat_cfg()
		cfg["mode"] = "llm"
	var result: Dictionary = await provider.decide(cfg, view)
	if token != game_token:
		return {}
	if bool(result.get("ok", false)):
		return result.action
	var err_text := str(result.get("error", "未知 LLM 错误"))
	engine.add_system_log("%s 的 LLM 调用失败：%s；本回合回退到内置策略。" % [engine.get_display_name(pid), err_text], "warn")
	return BuiltinAI.choose(view)


func _on_game_back_pressed() -> void:
	game_token += 1
	active_drive_token = -1
	if provider != null:
		provider.cancel_all()
	_close_picker()
	_show_setup()


# ═══════════════════════════════════════════════════════════════════════
# 结算面板
# ═══════════════════════════════════════════════════════════════════════

func _show_game_over() -> void:
	if engine == null or not engine.match_over:
		return
	var existing = game_ui.get("game_over_overlay")
	if existing != null and is_instance_valid(existing):
		return
	var overlay := ColorRect.new()
	overlay.color = Color(0.0, 0.0, 0.0, 0.80)
	overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(overlay)
	overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	game_ui["game_over_overlay"] = overlay
	var center := CenterContainer.new()
	overlay.add_child(center)
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var panel := _panel(C_PANEL, C_ACCENT, 20, 16, 20, 16)
	panel.custom_minimum_size = Vector2(640, 0)
	center.add_child(panel)
	var v := _vbox(8)
	panel.add_child(v)
	v.add_child(_label("比 赛 结 束", 25, C_ACCENT))
	var win_text := ""
	if engine.match_winner_id >= 0:
		win_text = "冠军：%s" % engine.get_display_name(engine.match_winner_id)
	else:
		win_text = "并列第一 · 平局"
	var win_l := _wrapped_label(win_text, 19, C_TEXT)
	win_l.tooltip_text = win_text
	v.add_child(win_l)
	v.add_child(_wrapped_label("排名依据：轮胜数 → 累计造成伤害。", 12, C_MUTED))
	v.add_child(_hsep())
	var board: Array = engine.get_scoreboard()
	board.sort_custom(func(a, b):
		if int(a.round_wins) != int(b.round_wins):
			return int(a.round_wins) > int(b.round_wins)
		return int(a.damage) > int(b.damage)
	)
	for idx in range(board.size()):
		var row_data: Dictionary = board[idx]
		var row_panel := _panel(Color(0.065, 0.09, 0.077), C_BORDER, 10, 6, 10, 6)
		v.add_child(row_panel)
		var h := _hbox(8)
		row_panel.add_child(h)
		h.add_child(_label("#%d" % (idx + 1), 14, C_ACCENT if idx == 0 else C_MUTED))
		var nm := _wrapped_label(engine.get_display_name(int(row_data.id)), 14, PLAYER_COLORS[posmod(int(row_data.id), PLAYER_COLORS.size())])
		nm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		nm.custom_minimum_size = Vector2(180, 0)
		h.add_child(nm)
		h.add_child(_label(Rules.kind_zh(str(row_data.kind)), 12, C_MUTED))
		h.add_child(_label("轮胜 %d" % int(row_data.round_wins), 13, C_ACCENT))
		h.add_child(_label("伤害 %d" % int(row_data.damage), 13, C_TEXT))
		h.add_child(_label("击杀 %d" % int(row_data.kills), 13, C_TEXT))
	v.add_child(_wrapped_label("每个 AI 的完整发言与战局记录已保留在右侧日志中；返回设置后可调整玩家名字、AI 来源、接口与节奏。", 12, C_MUTED))
	var buttons := _hbox(10)
	v.add_child(buttons)
	buttons.add_child(_expander())
	buttons.add_child(_button("返回设置", _on_game_over_back, false, 38))
	buttons.add_child(_button("同设置再来一局", _on_rematch_pressed, true, 38))
	overlay.move_to_front()


func _on_game_over_back() -> void:
	_on_game_back_pressed()


func _on_rematch_pressed() -> void:
	if _last_player_cfgs.is_empty() or _last_options.is_empty():
		_on_game_back_pressed()
		return
	# 清掉旧结算遮罩与 toast：_launch_match 会清空 screen_root，但遮罩挂在根节点上，需要手动释放。
	for key in ["game_over_overlay"]:
		var n = game_ui.get(key)
		if n != null and is_instance_valid(n):
			n.queue_free()
	var toast = game_ui.get("toast")
	if toast != null and is_instance_valid(toast):
		toast.queue_free()
	_launch_match(_last_player_cfgs, _last_options)
