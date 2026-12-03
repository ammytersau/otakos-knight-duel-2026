class_name NetTestBot
extends Node
## Plays a real online match with scripted random inputs, through the same
## menus/lobby/rollback code a player uses. Two instances test each other:
##
##   --net-test=lobby-create,<server>,<code file>,<expect>
##   --net-test=lobby-join,<server>,<code file>,<expect>
##   --net-test=direct-host,<port>
##   --net-test=direct-join,<ip:port>
##
## <expect> is "punch" or "relay" (start with --force-relay for the latter).
## Passes once TARGET_FRAMES frames ran with matching checksums and no desync.

const TARGET_FRAMES := 1500
const MIN_CHECKSUMS := 20
const TIMEOUT_MS := 90000
const LINGER_MS := 3000

var game: Game
var spec := ""

var _role := ""
var _args: PackedStringArray
var _expect := ""
var _code_file := ""
var _joined := false
var _created := false
var _challenged := false
var _start_ms := 0
var _done_ms := -1
var _result := ""
var _gen: TestRunner.InputGen


func run() -> void:
	game.manual = false
	_args = spec.split(",")
	_role = _args[0]
	_start_ms = Time.get_ticks_msec()
	_gen = TestRunner.InputGen.new(1234 if _role.ends_with("create") or _role.ends_with("host") else 4321)
	game.input_override = _gen.next
	game.lobby.message.connect(_on_message)
	match _role:
		"lobby-create", "lobby-join":
			_code_file = _args[2]
			_expect = _args[3] if _args.size() > 3 else "punch"
			game.connect_server("bot-" + _role.trim_prefix("lobby-"), _args[1])
		"direct-host":
			_expect = "direct"
			game._on_direct_host(int(_args[1]))
		"direct-join":
			_expect = "direct"
			game._on_direct_join(_args[1])
		_:
			_finish("unknown role " + _role)
	_log("started (%s)" % spec)


func _log(text: String) -> void:
	print("[net-test %s] %s" % [_role, text])


func _finish(result: String) -> void:
	if _result != "":
		return
	_result = result
	_done_ms = Time.get_ticks_msec()
	_log("NETTEST %s" % result)


func _on_message(msg: Dictionary) -> void:
	match str(msg.get("t", "")):
		"lobby":
			var code := str(msg.get("code", ""))
			if _role == "lobby-create" and not _created:
				_created = true
				var f := FileAccess.open(_code_file, FileAccess.WRITE)
				f.store_string(code)
				f.close()
				_log("lobby %s created" % code)
			var members: Array = msg.get("members", [])
			if _role == "lobby-create" and not _challenged and members.size() >= 2:
				for m: Dictionary in members:
					if int(m.get("id", -1)) != game.lobby.my_id:
						_challenged = true
						game.menus.first_to = 3
						game._on_challenge(int(m["id"]))
						_log("challenged %s" % str(m.get("name", "?")))
						break
		"challenge":
			if _role == "lobby-join":
				game._on_respond(int(msg.get("from", -1)), true)
				_log("accepted challenge")
		"error":
			_log("server error: %s" % str(msg.get("msg", "")))
		"duel_start":
			_log("duel %s started, side %d" % [str(msg.get("duel", "")), int(msg.get("side", -1))])


func _process(_delta: float) -> void:
	if _role == "":
		return
	var now := Time.get_ticks_msec()
	if _result != "":
		if now - _done_ms > LINGER_MS:
			game.leave_match()
			get_tree().quit(0 if _result.begins_with("PASS") else 1)
		return
	if now - _start_ms > TIMEOUT_MS:
		_finish("FAIL timeout (mode %d, waiting: %s)" % [game.mode, game.menus._wait_label.text])
		return

	if _role == "lobby-join" and not _joined and game.lobby.my_id >= 0 and FileAccess.file_exists(_code_file):
		var code := FileAccess.get_file_as_string(_code_file).strip_edges()
		if code.length() == 6:
			_joined = true
			game._on_join_lobby(code)
			_log("joining %s" % code)
	if _role == "lobby-create" and not _created and game.lobby.my_id >= 0 and game.menus.screen != Menus.Screen.LOBBY:
		if not has_meta("create_sent"):
			set_meta("create_sent", true)
			game._on_create_lobby()

	if game.mode != Game.Mode.ONLINE or game.session == null:
		return
	var s := game.session
	var problem := game.net_problem()
	if problem != "":
		_finish("FAIL %s at frame %d" % [problem, s.frame])
		return
	if s.frame >= TARGET_FRAMES and s.checksums_matched >= MIN_CHECKSUMS:
		var kind := s.transport.describe()
		var ok := true
		match _expect:
			"relay":
				ok = s.transport is RelayTransport
			"punch", "direct":
				ok = s.transport is UdpTransport
		var stats := "transport=%s frames=%d checksums=%d rollbacks=%d max_rollback=%d score=%s" % [
			kind, s.frame, s.checksums_matched, s.rollbacks, s.max_rollback_seen, game.sim.score]
		if ok:
			_finish("PASS " + stats)
		else:
			_finish("FAIL expected %s link, got %s" % [_expect, stats])
