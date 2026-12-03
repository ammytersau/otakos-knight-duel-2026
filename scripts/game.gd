class_name Game
extends Node2D
## Presentation and match controller.
##
## The rules live in DuelSim (deterministic, frame based). This node picks the
## mode (vs AI, local versus, online), feeds inputs to the sim at a fixed
## 60 Hz, draws the arena and shows menus.

const TILE := 64
const POPUP_OFFSET := Vector2(0, -78)

enum Mode { NONE, AI, LOCAL, ONLINE }

var sim: DuelSim
var views: Array[FighterView] = []
var hud: Hud
var menus: Menus
var lobby: LobbyClient
var mode: Mode = Mode.NONE
var training := false
var viewer := 0                 ## index of the local player (whose view the HUD uses)
var using_pad := false          ## last input came from a gamepad (switches help text)
var manual := false             ## tests / showcase drive the sim themselves
var ai_enabled := true
var ai: DuelAI
var p1_input := LocalInput.new(LocalInput.Device.ANY)
var p2_input := LocalInput.new(LocalInput.Device.PAD, 0)
var duel: OnlineDuel
var session: RollbackSession
var names: Array[String] = ["You", "Rival"]
var colors: Array[Color] = [Color(0.2, 0.38, 0.72), Color(0.62, 0.14, 0.14)]
var fx: Fx
var camera: Camera2D
var shake_enabled := true       ## screen shake on impacts (showcase turns it off)
var force_relay := false        ## debug / tests: skip hole punching
var input_override: Callable    ## tests: replaces the local controls online

var _shown_events := {}
var _prev_phase := -1
var _in_lobby := false
var _back_screen: Menus.Screen = Menus.Screen.MAIN
var _ended_reason := ""
var _player_name := "Knight"
var _shake := 0.0
var _popups: Array[Array] = [[], []]   # live FloatTexts per knight (for stacking)


static func cell_to_world(c: Vector2i) -> Vector2:
	return Vector2(c) * TILE + Vector2(TILE, TILE) * 0.5


func _ready() -> void:
	Engine.physics_ticks_per_second = 60
	_setup_input()
	# The camera only exists to shake the arena; it sits at the origin, so
	# world coordinates are screen coordinates.
	camera = Camera2D.new()
	camera.anchor_mode = Camera2D.ANCHOR_MODE_FIXED_TOP_LEFT
	add_child(camera)
	camera.make_current()
	for i in 2:
		var v := FighterView.new()
		v.z_index = 10
		add_child(v)
		views.append(v)
	views[0].rival = views[1]
	views[1].rival = views[0]
	fx = Fx.new()
	fx.z_index = 30
	add_child(fx)
	_new_sim(3)
	# The HUD lives on its own canvas layer so screen shake leaves it still.
	var hud_layer := CanvasLayer.new()
	add_child(hud_layer)
	hud = Hud.new()
	hud.game = self
	hud_layer.add_child(hud)
	lobby = LobbyClient.new()
	add_child(lobby)
	lobby.connected.connect(_on_lobby_connected)
	lobby.disconnected.connect(_on_lobby_disconnected)
	lobby.message.connect(_on_lobby_message)
	menus = Menus.new()
	add_child(menus)
	_connect_menus()

	for arg in OS.get_cmdline_user_args():
		if arg == "--force-relay":
			force_relay = true
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--showcase="):
			var sc := Showcase.new()
			sc.game = self
			sc.out_dir = arg.trim_prefix("--showcase=")
			add_child(sc)
			sc.run.call_deferred()
		elif arg == "--run-tests":
			var tr := TestRunner.new()
			tr.game = self
			add_child(tr)
			tr.run.call_deferred()
		elif arg.begins_with("--net-test="):
			var bot := NetTestBot.new()
			bot.game = self
			bot.spec = arg.trim_prefix("--net-test=")
			add_child(bot)
			bot.run.call_deferred()


# ============================================================================
# Modes
# ============================================================================

func _new_sim(first_to: int, tempo: int = DuelSim.DEFAULT_TEMPO) -> void:
	sim = DuelSim.new(first_to, tempo)
	for i in 2:
		views[i].bind(sim.fighters[i])
		views[i].tabard_color = colors[i]
		views[i].trim_color = Color(0.9, 0.8, 0.4) if i == 0 else Color(0.15, 0.15, 0.15)
	_shown_events.clear()
	_prev_phase = -1
	if fx != null:
		fx.clear()
	for list: Array in _popups:
		for t: FloatText in list:
			if is_instance_valid(t):
				t.queue_free()
		list.clear()
	_shake = 0.0
	p1_input.reset()
	p2_input.reset()


func in_match() -> bool:
	return mode != Mode.NONE


func start_offline(new_mode: Mode, train: bool = false, first_to: int = -1) -> void:
	_new_sim(first_to if first_to > 0 else menus.first_to, menus.tempo)
	mode = new_mode
	training = train
	viewer = 0
	if new_mode == Mode.AI:
		ai = DuelAI.new(sim, 1)
		ai.training = training
		sim.auto_ready[1] = true
		names = ["You", "Rival"]
		p1_input.device = LocalInput.Device.ANY
		views[0].mirror_indicator = false
		views[1].mirror_indicator = true
	else:
		ai = null
		names = ["P1", "P2"]
		p1_input.device = LocalInput.Device.KEYBOARD
		p2_input.device = LocalInput.Device.PAD
		# Each indicator shows the side its attacks arrive on for the opponent;
		# each player's own selected guard is shown in their panel.
		views[0].mirror_indicator = true
		views[1].mirror_indicator = true
	menus.show_screen(Menus.Screen.NONE)


func leave_match() -> void:
	if mode == Mode.ONLINE:
		if session != null and not session.remote_quit and not session.disconnected:
			session.send_quit()
		if duel != null:
			duel.close()
		duel = null
		session = null
		mode = Mode.NONE
		_ended_reason = ""
		if _back_screen == Menus.Screen.LOBBY and not (_in_lobby and lobby.is_open()):
			_back_screen = Menus.Screen.ONLINE
		menus.show_screen(_back_screen)
		return
	mode = Mode.NONE
	ai = null
	menus.show_screen(Menus.Screen.MAIN)


func mode_label() -> String:
	match mode:
		Mode.AI:
			return "TRAINING" if training else "VS AI"
		Mode.LOCAL:
			return "LOCAL VERSUS"
		Mode.ONLINE:
			return "ONLINE"
	return ""


func side_name(i: int) -> String:
	return names[clampi(i, 0, 1)]


func side_color(i: int) -> Color:
	return colors[clampi(i, 0, 1)]


# ============================================================================
# Loop
# ============================================================================

func _physics_process(_delta: float) -> void:
	if manual or mode == Mode.NONE:
		return
	match mode:
		Mode.AI:
			if sim.phase == DuelSim.Phase.ROUND_INTRO and _prev_phase != DuelSim.Phase.ROUND_INTRO:
				ai.reset()
			_prev_phase = sim.phase
			# The AI drives its fighter directly, so it must not act during
			# the impact freeze.
			if sim.phase == DuelSim.Phase.FIGHT and ai_enabled and sim.hitstop == 0:
				ai.update()
			sim.step(p1_input.sample(), 0)
		Mode.LOCAL:
			sim.step(p1_input.sample(), p2_input.sample())
		Mode.ONLINE:
			_online_tick()
	drain_events()


func _process(delta: float) -> void:
	for v in views:
		v.update_visual(delta)
	hud.queue_redraw()
	_shake = maxf(0.0, _shake - 40.0 * delta) if _shake > 0.0 else 0.0
	camera.offset = Vector2(randf_range(-1, 1), randf_range(-1, 1)) * _shake if _shake > 0.0 else Vector2.ZERO
	if duel != null and mode != Mode.ONLINE:
		_poll_connecting()
	if mode == Mode.NONE or manual:
		return
	if Input.is_action_just_pressed("toggle_training") and mode == Mode.AI:
		training = not training
		ai.training = training
	var leaving := Input.is_action_just_pressed("pause_menu")
	if sim.phase == DuelSim.Phase.MATCH_OVER or net_problem() != "":
		leaving = leaving or Input.is_action_just_pressed("leave")
	if leaving:
		leave_match()


func _input(event: InputEvent) -> void:
	if event is InputEventJoypadButton:
		using_pad = true
	elif event is InputEventJoypadMotion:
		if absf((event as InputEventJoypadMotion).axis_value) > 0.5:
			using_pad = true
	elif event is InputEventKey or event is InputEventMouseButton:
		using_pad = false


## Show combat text and impact effects for new simulation events. After a
## rollback the same events are produced again; the (frame, fighter, text)
## key shows each once.
func drain_events() -> void:
	for e: Array in sim.events:
		var key := "%d|%d|%s" % [e[0], e[1], e[2]]
		if _shown_events.has(key):
			continue
		_shown_events[key] = int(e[0])
		var idx := int(e[1])
		var tag := str(e[4]) if e.size() > 4 else ""
		# Older text above this knight moves up so quick sequences stay readable.
		_popups[idx] = _popups[idx].filter(func(t: FloatText) -> bool: return is_instance_valid(t))
		for t: FloatText in _popups[idx]:
			t.position.y -= 24.0
		_popups[idx].append(popup(str(e[2]), views[idx].position + POPUP_OFFSET, e[3],
			tag != "" and tag != Fighter.FX_MISS))
		if tag != "":
			_play_fx(idx, tag)
	sim.events.clear()
	if sim.frame % 120 == 0:
		for k: String in _shown_events.keys():
			if int(_shown_events[k]) < sim.frame - 240:
				_shown_events.erase(k)


func _play_fx(idx: int, tag: String) -> void:
	var me := views[idx]
	var other := views[1 - idx]
	var toward := (other.position - me.position).normalized()
	if toward == Vector2.ZERO:
		toward = Vector2(sim.fighters[idx].facing).normalized()
	var strength := fx.play(tag, me.position, toward)
	if shake_enabled:
		_shake = maxf(_shake, strength)
	match tag:   # knock the struck knight's sprite back a little
		Fighter.FX_HIT:
			me.kick(-toward * 8.0)
		Fighter.FX_HEAVY_HIT, Fighter.FX_BASH, Fighter.FX_SPLAT:
			me.kick(-toward * 16.0)
		Fighter.FX_BLOCK:
			me.kick(-toward * 4.0)
		Fighter.FX_PARRY:
			other.kick(toward * 12.0)   # the parried attacker reels


func popup(text: String, at: Vector2, color: Color, big: bool = false) -> FloatText:
	var t := FloatText.new()
	t.text = text
	t.color = color
	t.big = big
	t.position = at
	t.z_index = 40
	add_child(t)
	return t


# ============================================================================
# Online
# ============================================================================

func _online_tick() -> void:
	if session == null:
		return
	if duel != null:
		duel.poll()
		if duel.transport != null and session.transport != duel.transport:
			session.transport = duel.transport   # relay took over
	if net_problem() == "":
		session.tick(input_override.call() if input_override.is_valid() else p1_input.sample())


func net_problem() -> String:
	if mode != Mode.ONLINE or session == null:
		return ""
	if _ended_reason != "":
		return _ended_reason
	if session.desynced:
		return "DESYNC (frame %d)" % session.desync_frame
	if session.remote_quit:
		return "OPPONENT LEFT"
	if session.disconnected:
		return "CONNECTION LOST"
	return ""


func net_info() -> String:
	if mode != Mode.ONLINE or session == null:
		return ""
	var s := "%s   ping %d ms   rollback %d" % [session.transport.describe(), session.rtt_ms, session.last_rollback]
	if session.stalled:
		s += "   waiting for opponent..."
	return s


func begin_duel(d: OnlineDuel, back: Menus.Screen) -> void:
	duel = d
	_back_screen = back
	if duel.failed != "":
		_connect_failed(duel.failed)
		return
	menus.set_waiting(duel.status)
	menus.show_screen(Menus.Screen.WAITING)


func _poll_connecting() -> void:
	duel.poll()
	if duel.failed != "":
		_connect_failed(duel.failed)
	elif duel.ready:
		_start_online_match()
	else:
		menus.set_waiting(duel.status)


func _connect_failed(reason: String) -> void:
	if duel != null:
		duel.close()
	duel = null
	menus.show_screen(_back_screen)
	menus.set_status(_back_screen, reason, true)


func _start_online_match() -> void:
	_new_sim(duel.first_to, duel.tempo)
	session = RollbackSession.new(sim, duel.transport, duel.side)
	viewer = duel.side
	var me := _player_name if duel.kind == OnlineDuel.Kind.LOBBY else "You"
	names[viewer] = me if me != "" else "You"
	names[1 - viewer] = duel.opponent_name
	views[viewer].mirror_indicator = false
	views[1 - viewer].mirror_indicator = true
	p1_input.device = LocalInput.Device.ANY
	_ended_reason = ""
	ai = null
	mode = Mode.ONLINE
	menus.show_screen(Menus.Screen.NONE)


func cancel_connect() -> void:
	if duel != null:
		duel.close()
	duel = null
	menus.show_screen(_back_screen)


# ---- Lobby server ----

func connect_server(player: String, address: String) -> void:
	var host := address.strip_edges()
	var port := 24680
	var colon := host.rfind(":")
	if colon > 0:
		port = int(host.substr(colon + 1))
		host = host.substr(0, colon)
	if host == "" or port <= 0 or port > 65535:
		menus.set_status(Menus.Screen.ONLINE, "Server should look like host:port", true)
		return
	_player_name = player if player != "" else "Knight"
	var err := lobby.connect_to(host, port)
	if err != OK:
		menus.set_status(Menus.Screen.ONLINE, "Could not reach %s (%s)" % [address, error_string(err)], true)
		return
	menus.set_status(Menus.Screen.ONLINE, "Connecting to %s..." % address)


func _on_lobby_connected() -> void:
	lobby.send_msg({"t": "hello", "name": _player_name, "ver": LobbyClient.PROTOCOL})
	menus.set_connected(true)
	menus.set_status(Menus.Screen.ONLINE, "Connected. Create a lobby or enter a code.")


func _on_lobby_disconnected() -> void:
	_in_lobby = false
	menus.set_connected(false)
	if menus.screen == Menus.Screen.LOBBY or menus.screen == Menus.Screen.ONLINE:
		menus.show_screen(Menus.Screen.ONLINE)
		menus.set_status(Menus.Screen.ONLINE, "Disconnected from the server.", true)


func _on_lobby_message(msg: Dictionary) -> void:
	var t := str(msg.get("t", ""))
	if duel != null:
		duel.on_lobby_message(msg)
	match t:
		"lobby":
			_in_lobby = true
			menus.set_lobby(msg, lobby.my_id)
			if menus.screen == Menus.Screen.ONLINE:
				menus.show_screen(Menus.Screen.LOBBY)
				menus.set_status(Menus.Screen.LOBBY, "")
		"left":
			_in_lobby = false
			menus.set_incoming({})
			if menus.screen == Menus.Screen.LOBBY:
				menus.show_screen(Menus.Screen.ONLINE)
		"error":
			var target := Menus.Screen.LOBBY if _in_lobby else Menus.Screen.ONLINE
			menus.set_status(target, str(msg.get("msg", "Error")), true)
		"challenge":
			if mode == Mode.NONE and duel == null:
				menus.set_incoming(msg)
		"challenge_sent":
			menus.set_status(Menus.Screen.LOBBY, "Challenge sent to %s (first to %d, pace %d%%)..." % [
				str(msg.get("name", "?")), int(msg.get("first_to", 3)), int(msg.get("tempo", DuelSim.DEFAULT_TEMPO))])
		"challenge_cancelled":
			menus.set_incoming({})
		"declined":
			menus.set_status(Menus.Screen.LOBBY, "%s declined." % str(msg.get("name", "They")))
		"duel_start":
			menus.set_incoming({})
			var d := OnlineDuel.new()
			d.start_lobby(lobby, msg, force_relay)
			begin_duel(d, Menus.Screen.LOBBY)
		"duel_ended":
			if duel != null and str(msg.get("duel", "")) == duel.duel_id:
				if mode == Mode.ONLINE:
					if session == null or not session.remote_quit:
						_ended_reason = "OPPONENT LEFT" if str(msg.get("reason", "")) == "left" else "OPPONENT DISCONNECTED"
				else:
					_connect_failed("The other player left.")


func _connect_menus() -> void:
	menus.start_ai.connect(_on_start_ai)
	menus.start_local.connect(_on_start_local)
	menus.connect_server.connect(connect_server)
	menus.disconnect_server.connect(_on_disconnect_server)
	menus.create_lobby.connect(_on_create_lobby)
	menus.join_lobby.connect(_on_join_lobby)
	menus.challenge.connect(_on_challenge)
	menus.respond.connect(_on_respond)
	menus.leave_lobby.connect(_on_leave_lobby)
	menus.direct_host.connect(_on_direct_host)
	menus.direct_join.connect(_on_direct_join)
	menus.cancel_connect.connect(cancel_connect)
	menus.quit_game.connect(_on_quit)


func _on_start_ai(train: bool) -> void:
	start_offline(Mode.AI, train)


func _on_start_local() -> void:
	start_offline(Mode.LOCAL)


func _on_disconnect_server() -> void:
	lobby.close()
	_in_lobby = false
	menus.set_connected(false)
	menus.set_status(Menus.Screen.ONLINE, "")


func _on_create_lobby() -> void:
	lobby.send_msg({"t": "create"})


func _on_join_lobby(code: String) -> void:
	lobby.send_msg({"t": "join", "code": code.strip_edges().to_upper()})


func _on_challenge(id: int) -> void:
	lobby.send_msg({"t": "challenge", "to": id, "first_to": menus.first_to, "tempo": menus.tempo})


func _on_respond(from_id: int, accept: bool) -> void:
	lobby.send_msg({"t": "respond", "from": from_id, "accept": accept})


func _on_leave_lobby() -> void:
	lobby.send_msg({"t": "leave"})


func _on_direct_host(port: int) -> void:
	if port <= 0 or port > 65535:
		menus.set_status(Menus.Screen.DIRECT, "Pick a port between 1 and 65535", true)
		return
	var d := OnlineDuel.new()
	d.start_direct_host(port, menus.first_to, menus.tempo)
	begin_duel(d, Menus.Screen.DIRECT)


func _on_direct_join(address: String) -> void:
	var a := address.strip_edges()
	var port := Menus.DEFAULT_PORT
	var colon := a.rfind(":")
	if colon > 0:
		port = int(a.substr(colon + 1))
		a = a.substr(0, colon)
	if a == "" or port <= 0 or port > 65535:
		menus.set_status(Menus.Screen.DIRECT, "Address should look like ip:port", true)
		return
	var d := OnlineDuel.new()
	d.start_direct_join(a, port)
	begin_duel(d, Menus.Screen.DIRECT)


func _on_quit() -> void:
	get_tree().quit()


# ============================================================================
# Input map (in-game shortcuts; play controls are read by LocalInput)
# ============================================================================

func _setup_input() -> void:
	_add_input("pause_menu", [KEY_ESCAPE], [JOY_BUTTON_START])
	_add_input("leave", [KEY_BACKSPACE], [JOY_BUTTON_B])
	_add_input("toggle_training", [KEY_T], [JOY_BUTTON_BACK])


func _add_input(action: String, keys: Array, joy_buttons: Array = []) -> void:
	if InputMap.has_action(action):
		return
	InputMap.add_action(action)
	for k: int in keys:
		var ev := InputEventKey.new()
		ev.physical_keycode = k as Key
		InputMap.action_add_event(action, ev)
	for jb: int in joy_buttons:
		var jev := InputEventJoypadButton.new()
		jev.button_index = jb as JoyButton
		InputMap.action_add_event(action, jev)


# ============================================================================
# Map drawing
# ============================================================================

func _draw() -> void:
	var rows := DuelSim.MAP.size()
	var cols := DuelSim.MAP[0].length()
	for y in rows:
		for x in cols:
			var r := Rect2(Vector2(x, y) * TILE, Vector2(TILE, TILE))
			if DuelSim.MAP[y][x] == "#":
				draw_rect(r, Color(0.22, 0.23, 0.27))
				draw_rect(Rect2(r.position, Vector2(TILE, 8)), Color(0.34, 0.35, 0.4))
				var off := 0.0 if y % 2 == 0 else TILE * 0.5
				for bx: float in [off, off + TILE * 0.5]:
					var lx: float = r.position.x + fmod(bx, float(TILE))
					draw_line(Vector2(lx, r.position.y + 8), Vector2(lx, r.end.y), Color(0.16, 0.16, 0.19), 2.0)
				draw_line(Vector2(r.position.x, r.position.y + 36), Vector2(r.end.x, r.position.y + 36), Color(0.16, 0.16, 0.19), 2.0)
			else:
				var shade := 0.36 if (x + y) % 2 == 0 else 0.32
				draw_rect(r, Color(shade + 0.06, shade + 0.03, shade - 0.04))
				draw_rect(r, Color(0, 0, 0, 0.18), false, 1.0)
