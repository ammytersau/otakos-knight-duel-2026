class_name Menus
extends CanvasLayer
## All menu screens, built from Godot controls so mouse, keyboard and
## controller (focus navigation) all work. Emits signals; Game does the work.

signal start_ai(training: bool)
signal start_local
signal connect_server(player_name: String, address: String)
signal create_lobby
signal join_lobby(code: String)
signal challenge(member_id: int)
signal respond(from_id: int, accept: bool)
signal leave_lobby
signal disconnect_server
signal direct_host(port: int)
signal direct_join(address: String)
signal cancel_connect
signal quit_game

enum Screen { NONE, MAIN, ONLINE, LOBBY, DIRECT, WAITING }

const DEFAULT_SERVER := "127.0.0.1:24680"
const DEFAULT_PORT := 24690

var first_to := 3
var tempo := DuelSim.DEFAULT_TEMPO   ## pace in percent (100 = original speed, higher = slower)
var screen: Screen = Screen.NONE

var _root: Control
var _screens := {}
var _first_to_labels: Array[Label] = []
var _tempo_labels: Array[Label] = []
var _status_labels := {}

# Online widgets.
var _name_edit: LineEdit
var _server_edit: LineEdit
var _connect_btn: Button
var _lobby_actions: Control
var _code_edit: LineEdit
# Lobby widgets.
var _lobby_code: Label
var _lobby_info: Label
var _members: ItemList
var _challenge_btn: Button
var _incoming_box: Control
var _incoming_label: Label
var _incoming_from := -1
# Direct widgets.
var _port_edit: LineEdit
var _addr_edit: LineEdit
# Waiting widgets.
var _wait_label: Label
var _my_id := -1


func _ready() -> void:
	layer = 20
	_root = Control.new()
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_root)
	var dim := ColorRect.new()
	dim.color = Color(0.04, 0.04, 0.06, 0.82)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.add_child(dim)
	_build_main()
	_build_online()
	_build_lobby()
	_build_direct()
	_build_waiting()
	show_screen(Screen.MAIN)


func show_screen(s: Screen) -> void:
	screen = s
	_root.visible = s != Screen.NONE
	for k: Screen in _screens:
		_screens[k].visible = k == s
	if s == Screen.NONE:
		return
	_refresh_first_to()
	var first := _first_focusable(_screens[s])
	if first != null:
		first.grab_focus.call_deferred()


func set_status(s: Screen, text: String, is_error: bool = false) -> void:
	if _status_labels.has(s):
		var l: Label = _status_labels[s]
		l.text = text
		l.add_theme_color_override("font_color", Color(1, 0.5, 0.4) if is_error else Color(0.75, 0.8, 0.85))


func set_waiting(text: String) -> void:
	_wait_label.text = text


## Online screen: show lobby buttons once the server connection is up.
func set_connected(is_connected: bool) -> void:
	_lobby_actions.visible = is_connected
	_connect_btn.text = "Disconnect" if is_connected else "Connect"
	if is_connected:
		_code_edit.grab_focus.call_deferred()


func set_lobby(msg: Dictionary, my_id: int) -> void:
	_my_id = my_id
	_lobby_code.text = str(msg.get("code", "------"))
	var members: Array = msg.get("members", [])
	_lobby_info.text = "%d/%d people   %d/%d duels running" % [
		members.size(), int(msg.get("max_members", 10)), int(msg.get("duels", 0)), int(msg.get("max_duels", 5))]
	var selected_id := -1
	var sel := _members.get_selected_items()
	if sel.size() > 0:
		selected_id = int(_members.get_item_metadata(sel[0]))
	_members.clear()
	for m: Dictionary in members:
		var id := int(m.get("id", -1))
		var label := "%s%s   [%s]" % [str(m.get("name", "?")), " (you)" if id == my_id else "", str(m.get("status", ""))]
		var idx := _members.add_item(label)
		_members.set_item_metadata(idx, id)
		if id == my_id or str(m.get("status", "")) != "idle":
			_members.set_item_disabled(idx, true)
		if id == selected_id:
			_members.select(idx)


func set_incoming(msg: Dictionary) -> void:
	if msg.is_empty():
		_incoming_from = -1
		_incoming_box.visible = false
		return
	_incoming_from = int(msg.get("from", -1))
	_incoming_label.text = "%s challenges you (first to %d, pace %d%%)" % [str(msg.get("name", "?")),
		int(msg.get("first_to", 3)), int(msg.get("tempo", DuelSim.DEFAULT_TEMPO))]
	_incoming_box.visible = true
	var accept := _first_focusable(_incoming_box)
	if accept != null:
		accept.grab_focus.call_deferred()


func player_name() -> String:
	return _name_edit.text.strip_edges()


# ----------------------------------------------------------------------------
# Builders
# ----------------------------------------------------------------------------

func _panel(s: Screen, title: String) -> VBoxContainer:
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.add_child(center)
	var panel := PanelContainer.new()
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.1, 0.1, 0.13, 0.97)
	style.border_color = Color(0.6, 0.52, 0.3)
	style.set_border_width_all(2)
	style.set_corner_radius_all(6)
	style.set_content_margin_all(18)
	panel.add_theme_stylebox_override("panel", style)
	center.add_child(panel)
	var box := VBoxContainer.new()
	box.custom_minimum_size = Vector2(440, 0)
	box.add_theme_constant_override("separation", 8)
	panel.add_child(box)
	var t := Label.new()
	t.text = title
	t.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	t.add_theme_font_size_override("font_size", 28)
	t.add_theme_color_override("font_color", Color(1, 0.9, 0.6))
	box.add_child(t)
	_screens[s] = center
	return box


func _button(parent: Control, text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(0, 34)
	b.pressed.connect(cb)
	parent.add_child(b)
	return b


func _label(parent: Control, text: String, size: int = 14, color: Color = Color(0.8, 0.8, 0.85)) -> Label:
	var l := Label.new()
	l.text = text
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	parent.add_child(l)
	return l


func _edit(parent: Control, label: String, value: String, placeholder: String) -> LineEdit:
	var row := HBoxContainer.new()
	parent.add_child(row)
	var l := Label.new()
	l.text = label
	l.custom_minimum_size = Vector2(110, 0)
	row.add_child(l)
	var e := LineEdit.new()
	e.text = value
	e.placeholder_text = placeholder
	e.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(e)
	return e


func _status(parent: Control, s: Screen) -> void:
	_status_labels[s] = _label(parent, "", 13)


## Match settings: the "first to" selector [-10] [-1]  N  [+1] [+10] and the
## pace selector [-10]  140%  [+10]. Online, the challenger's (or the direct
## host's) settings are used for the duel.
func _match_settings(parent: Control) -> void:
	_first_to_labels.append(_stepper(parent, "FIRST TO", "round wins needed", [-10, -1, 1, 10], _change_first_to))
	_tempo_labels.append(_stepper(parent, "PACE", "100% = original speed, higher = slower", [-10, 10], _change_tempo))


## One row: caption, then +/- buttons around a value label (returned).
func _stepper(parent: Control, caption: String, hint: String, deltas: Array, on_change: Callable) -> Label:
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 6)
	row.tooltip_text = hint
	parent.add_child(row)
	var cap := Label.new()
	cap.text = caption
	cap.custom_minimum_size = Vector2(90, 0)
	cap.tooltip_text = hint
	cap.mouse_filter = Control.MOUSE_FILTER_PASS
	row.add_child(cap)
	var n := Label.new()
	n.custom_minimum_size = Vector2(80, 0)
	n.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	n.add_theme_font_size_override("font_size", 26)
	for d: int in deltas:
		if d > 0 and n.get_parent() == null:
			row.add_child(n)
		var b := Button.new()
		b.text = ("+%d" if d > 0 else "%d") % d
		b.custom_minimum_size = Vector2(52, 34)
		b.pressed.connect(on_change.bind(d))
		row.add_child(b)
	return n


func _change_first_to(delta: int) -> void:
	first_to = clampi(first_to + delta, 1, DuelSim.MAX_FIRST_TO)
	_refresh_first_to()


func _change_tempo(delta: int) -> void:
	tempo = clampi(tempo + delta, DuelSim.MIN_TEMPO, DuelSim.MAX_TEMPO)
	_refresh_first_to()


func _refresh_first_to() -> void:
	for l in _first_to_labels:
		l.text = str(first_to)
	for l in _tempo_labels:
		l.text = "%d%%" % tempo


func _build_main() -> void:
	var box := _panel(Screen.MAIN, "OTAKOS KNIGHT DUEL")
	_label(box, "Three-guard tile duels", 13, Color(0.6, 0.6, 0.65))
	_match_settings(box)
	_button(box, "Versus AI", func() -> void: start_ai.emit(false))
	_button(box, "Training (AI only defends)", func() -> void: start_ai.emit(true))
	_button(box, "Local Versus (P1 keyboard, P2 controller)", func() -> void: start_local.emit())
	_button(box, "Online Lobby", func() -> void: show_screen(Screen.ONLINE))
	_button(box, "Direct IP", func() -> void: show_screen(Screen.DIRECT))
	_button(box, "Quit", func() -> void: quit_game.emit())


func _build_online() -> void:
	var box := _panel(Screen.ONLINE, "ONLINE LOBBY")
	_name_edit = _edit(box, "Your name", "Knight", "Knight")
	_name_edit.max_length = 16
	_server_edit = _edit(box, "Server", DEFAULT_SERVER, "host:port")
	_connect_btn = _button(box, "Connect", func() -> void:
		if _lobby_actions.visible:
			disconnect_server.emit()
		else:
			connect_server.emit(player_name(), _server_edit.text.strip_edges()))
	var actions := VBoxContainer.new()
	actions.add_theme_constant_override("separation", 8)
	box.add_child(actions)
	_lobby_actions = actions
	_match_settings(actions)
	_button(actions, "Create a lobby", func() -> void: create_lobby.emit())
	var row := HBoxContainer.new()
	actions.add_child(row)
	_code_edit = LineEdit.new()
	_code_edit.placeholder_text = "6-character code"
	_code_edit.max_length = 6
	_code_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_code_edit.text_submitted.connect(func(t: String) -> void: join_lobby.emit(t))
	row.add_child(_code_edit)
	_button(row, "Join", func() -> void: join_lobby.emit(_code_edit.text))
	actions.visible = false
	_status(box, Screen.ONLINE)
	_button(box, "Back", func() -> void:
		disconnect_server.emit()
		show_screen(Screen.MAIN))


func _build_lobby() -> void:
	var box := _panel(Screen.LOBBY, "LOBBY")
	_lobby_code = _label(box, "------", 40, Color.WHITE)
	_label(box, "Share this code. Up to 10 people, up to 5 duels at once.", 12, Color(0.6, 0.6, 0.65))
	_lobby_info = _label(box, "", 13)
	_members = ItemList.new()
	_members.custom_minimum_size = Vector2(0, 170)
	_members.item_activated.connect(func(_i: int) -> void: _challenge_selected())
	box.add_child(_members)
	_match_settings(box)
	_challenge_btn = _button(box, "Challenge selected player", func() -> void: _challenge_selected())
	var inc := VBoxContainer.new()
	box.add_child(inc)
	_incoming_box = inc
	_incoming_label = _label(inc, "", 15, Color(1, 0.85, 0.4))
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	inc.add_child(row)
	_button(row, "Accept", func() -> void:
		if _incoming_from >= 0:
			respond.emit(_incoming_from, true)
		set_incoming({}))
	_button(row, "Decline", func() -> void:
		if _incoming_from >= 0:
			respond.emit(_incoming_from, false)
		set_incoming({}))
	inc.visible = false
	_status(box, Screen.LOBBY)
	_button(box, "Leave lobby", func() -> void: leave_lobby.emit())


func _challenge_selected() -> void:
	var sel := _members.get_selected_items()
	if sel.is_empty():
		set_status(Screen.LOBBY, "Select an idle player first.", true)
		return
	var id := int(_members.get_item_metadata(sel[0]))
	if id == _my_id:
		set_status(Screen.LOBBY, "You can't challenge yourself.", true)
		return
	challenge.emit(id)


func _build_direct() -> void:
	var box := _panel(Screen.DIRECT, "DIRECT IP")
	_label(box, "Host on a UDP port (forward it on your router for internet play), or join a host's address.", 12, Color(0.6, 0.6, 0.65))
	_match_settings(box)
	_port_edit = _edit(box, "Host port", str(DEFAULT_PORT), "24690")
	_button(box, "Host", func() -> void: direct_host.emit(int(_port_edit.text)))
	_addr_edit = _edit(box, "Join address", "127.0.0.1:%d" % DEFAULT_PORT, "ip:port")
	_button(box, "Join", func() -> void: direct_join.emit(_addr_edit.text.strip_edges()))
	_status(box, Screen.DIRECT)
	_button(box, "Back", func() -> void: show_screen(Screen.MAIN))


func _build_waiting() -> void:
	var box := _panel(Screen.WAITING, "CONNECTING")
	_wait_label = _label(box, "", 15)
	_button(box, "Cancel", func() -> void: cancel_connect.emit())


func _first_focusable(node: Node) -> Control:
	for c in node.get_children():
		if c is Control and (c as Control).visible:
			if (c is Button or c is LineEdit or c is ItemList) and (c as Control).focus_mode != Control.FOCUS_NONE:
				return c
			var inner := _first_focusable(c)
			if inner != null:
				return inner
	return null
