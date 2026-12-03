class_name Game
extends Node2D
## Arena, grid rules, input and match flow.

const TILE := 64
const MAP: Array[String] = [
	"############",
	"#..........#",
	"#..#....#..#",
	"#..........#",
	"#..........#",
	"#..#....#..#",
	"#..........#",
	"############",
]
const PLAYER_START := Vector2i(2, 4)
const ENEMY_START := Vector2i(9, 3)
const INPUT_BUFFER := 0.18
const STICK_DEADZONE := 0.5
const GUARD_STICK_THRESHOLD := 0.6
const MAX_FIRST_TO := 99
const ROUND_INTRO_TIME := 1.5
const ROUND_OVER_TIME := 2.0
const MENU_REPEAT_DELAY := 0.4
const MENU_REPEAT_RATE := 0.07

enum Phase { MENU, ROUND_INTRO, FIGHT, ROUND_OVER, MATCH_OVER }

## When true, _process does nothing and the caller drives step() (used by tests).
var manual := false
## When false, the rival AI does nothing (used by the screenshot showcase).
var ai_enabled := true

var cols := 0
var rows := 0
var walls := {}
var astar := AStarGrid2D.new()
var player: Fighter
var enemy: Fighter
var ai: DuelAI
var hud: Hud
var phase: Phase = Phase.MENU
var phase_time := 0.0
var first_to := 3          ## round wins needed to take the match (1-99)
var score_player := 0
var score_enemy := 0
var round_num := 1
## True whenever nobody should be fighting (menu, banners, results).
var game_over: bool:
	get:
		return phase != Phase.FIGHT
var training := false
var using_pad := false   ## last input came from a gamepad (switches the HUD help text)

var _buffered := ""
var _buffer_time := 0.0
var _menu_hold_dir := 0
var _menu_hold_t := 0.0


func _ready() -> void:
	_setup_input()
	_build_map()
	player = _spawn_fighter(PLAYER_START, true)
	enemy = _spawn_fighter(ENEMY_START, false)
	player.opponent = enemy
	enemy.opponent = player
	player.facing = Vector2i.RIGHT
	enemy.facing = Vector2i.LEFT
	ai = DuelAI.new()
	ai.me = enemy
	ai.foe = player
	ai.game = self
	add_child(ai)
	hud = Hud.new()
	hud.game = self
	hud.z_index = 50
	add_child(hud)
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--showcase="):
			var sc := Showcase.new()
			sc.game = self
			sc.out_dir = arg.trim_prefix("--showcase=")
			add_child(sc)
			sc.run.call_deferred()


func _spawn_fighter(at: Vector2i, is_player: bool) -> Fighter:
	var f := Fighter.new()
	f.game = self
	f.is_player = is_player
	f.cell = at
	f.position = cell_to_world(at)
	if is_player:
		f.display_name = "You"
		f.tabard_color = Color(0.2, 0.38, 0.72)
		f.trim_color = Color(0.9, 0.8, 0.4)
	else:
		f.display_name = "Rival"
		f.tabard_color = Color(0.62, 0.14, 0.14)
		f.trim_color = Color(0.15, 0.15, 0.15)
	f.z_index = 10
	f.died.connect(_on_fighter_died)
	add_child(f)
	return f


# ============================================================================
# Grid
# ============================================================================

func _build_map() -> void:
	rows = MAP.size()
	cols = MAP[0].length()
	astar.region = Rect2i(0, 0, cols, rows)
	astar.cell_size = Vector2(TILE, TILE)
	astar.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_ONLY_IF_NO_OBSTACLES
	astar.update()
	for y in rows:
		for x in cols:
			if MAP[y][x] == "#":
				walls[Vector2i(x, y)] = true
				astar.set_point_solid(Vector2i(x, y), true)


static func cheb(a: Vector2i, b: Vector2i) -> int:
	return maxi(absi(a.x - b.x), absi(a.y - b.y))


func cell_to_world(c: Vector2i) -> Vector2:
	return Vector2(c) * TILE + Vector2(TILE, TILE) * 0.5


func is_wall(c: Vector2i) -> bool:
	return c.x < 0 or c.y < 0 or c.x >= cols or c.y >= rows or walls.has(c)


func is_free(c: Vector2i) -> bool:
	if is_wall(c):
		return false
	for f in [player, enemy]:
		if f != null and f.cell == c:
			return false
	return true


## One-tile step; diagonals may not cut wall corners.
func can_step(from: Vector2i, dir: Vector2i) -> bool:
	if dir == Vector2i.ZERO or absi(dir.x) > 1 or absi(dir.y) > 1:
		return false
	if not is_free(from + dir):
		return false
	if dir.x != 0 and dir.y != 0:
		if is_wall(from + Vector2i(dir.x, 0)) or is_wall(from + Vector2i(0, dir.y)):
			return false
	return true


## Melee reach: adjacent (8-way); diagonal reach is blocked only if both corners are walls.
func in_reach(a: Vector2i, b: Vector2i) -> bool:
	if cheb(a, b) != 1:
		return false
	var d := b - a
	if d.x != 0 and d.y != 0:
		return not (is_wall(a + Vector2i(d.x, 0)) and is_wall(a + Vector2i(0, d.y)))
	return true


## Push a fighter up to `tiles` cells. "blocked" is true if something stopped it early.
func push(f: Fighter, dir: Vector2i, tiles: int) -> Dictionary:
	var moved := 0
	for _i in tiles:
		if can_step(f.cell, dir):
			f.cell += dir
			moved += 1
		else:
			return {"moved": moved, "blocked": true}
	return {"moved": moved, "blocked": false}


## First step of a shortest path (ZERO if none / already adjacent).
func next_step_toward(from: Vector2i, to: Vector2i) -> Vector2i:
	var path: Array[Vector2i] = astar.get_id_path(from, to)
	if path.size() < 2:
		return Vector2i.ZERO
	return path[1] - from


# ============================================================================
# Loop
# ============================================================================

func _process(delta: float) -> void:
	if manual:
		return
	if Input.is_action_just_pressed("quit"):
		get_tree().quit()
		return
	if Input.is_action_just_pressed("toggle_training"):
		training = not training
		ai.training = training
	match phase:
		Phase.MENU:
			_menu_input(delta)
		Phase.MATCH_OVER:
			if Input.is_action_just_pressed("menu_confirm"):
				start_match()
			elif Input.is_action_just_pressed("restart") or Input.is_action_just_pressed("menu_back"):
				to_menu()
		_:
			if Input.is_action_just_pressed("restart"):
				to_menu()
	if phase == Phase.FIGHT:
		_handle_player_input(delta)
	step(delta)


func step(delta: float) -> void:
	if phase == Phase.FIGHT and ai_enabled:
		ai.update(delta)
	player.tick(delta)
	enemy.tick(delta)
	match phase:
		Phase.ROUND_INTRO:
			phase_time -= delta
			if phase_time <= 0.0:
				phase = Phase.FIGHT
		Phase.ROUND_OVER:
			phase_time -= delta
			if phase_time <= 0.0:
				_finish_round()
	hud.queue_redraw()


# ============================================================================
# Match flow
# ============================================================================

func start_match() -> void:
	score_player = 0
	score_enemy = 0
	round_num = 1
	_begin_round()


func to_menu() -> void:
	phase = Phase.MENU
	reset_fighters(PLAYER_START, ENEMY_START)


func _begin_round() -> void:
	reset_fighters(PLAYER_START, ENEMY_START)
	phase = Phase.ROUND_INTRO
	phase_time = ROUND_INTRO_TIME


func _finish_round() -> void:
	var p_alive := not player.is_dead()
	var e_alive := not enemy.is_dead()
	if p_alive and not e_alive:
		score_player += 1
	elif e_alive and not p_alive:
		score_enemy += 1
	if score_player >= first_to or score_enemy >= first_to:
		phase = Phase.MATCH_OVER
		return
	round_num += 1
	_begin_round()


## Text for the round-over banner ("" while the round is still undecided).
func round_result_text() -> String:
	var p_dead := player.is_dead()
	var e_dead := enemy.is_dead()
	if p_dead and e_dead:
		return "DOUBLE KO"
	if e_dead:
		return "ROUND TO YOU"
	if p_dead:
		return "ROUND TO RIVAL"
	return ""


func match_won() -> bool:
	return score_player >= first_to


## Put both knights back on their tiles, fully restored and idle.
func reset_fighters(pc: Vector2i, ec: Vector2i) -> void:
	player.reset_for_round(pc)
	enemy.reset_for_round(ec)
	player.facing = Vector2i.RIGHT if pc.x <= ec.x else Vector2i.LEFT
	enemy.facing = -player.facing
	ai.reset()
	_buffered = ""
	for c in get_children():
		if c is FloatText:
			c.queue_free()


func _menu_input(delta: float) -> void:
	var dir := 0
	if Input.is_action_pressed("menu_right"):
		dir = 1
	elif Input.is_action_pressed("menu_left"):
		dir = -1
	elif Input.is_action_pressed("menu_up"):
		dir = 10
	elif Input.is_action_pressed("menu_down"):
		dir = -10
	if dir == 0:
		_menu_hold_dir = 0
		_menu_hold_t = 0.0
	elif dir != _menu_hold_dir:
		_menu_hold_dir = dir
		_menu_hold_t = 0.0
		first_to = clampi(first_to + dir, 1, MAX_FIRST_TO)
	else:
		_menu_hold_t += delta
		if _menu_hold_t >= MENU_REPEAT_DELAY:
			_menu_hold_t -= MENU_REPEAT_RATE
			first_to = clampi(first_to + dir, 1, MAX_FIRST_TO)
	if Input.is_action_just_pressed("menu_confirm"):
		start_match()


func _handle_player_input(delta: float) -> void:
	var p := player
	if p.is_dead():
		return
	if Input.is_action_just_pressed("guard_left"):
		p.set_guard(Fighter.G_LEFT)
	if Input.is_action_just_pressed("guard_top"):
		p.set_guard(Fighter.G_TOP)
	if Input.is_action_just_pressed("guard_right"):
		p.set_guard(Fighter.G_RIGHT)
	var stick_guard := _read_guard_stick()
	if stick_guard != -1:
		p.set_guard(stick_guard)
	if Input.is_action_just_pressed("feint"):
		p.try_feint()

	for a in ["light", "heavy", "guard_break", "bash"]:
		if Input.is_action_just_pressed(a):
			_buffered = a
			_buffer_time = INPUT_BUFFER
	if _buffered != "":
		if _do_action(_buffered):
			_buffered = ""
		else:
			_buffer_time -= delta
			if _buffer_time <= 0.0:
				_buffered = ""

	var dir := Vector2i(
		int(Input.is_action_pressed("move_right")) - int(Input.is_action_pressed("move_left")),
		int(Input.is_action_pressed("move_down")) - int(Input.is_action_pressed("move_up")))
	var dir_just := Input.is_action_just_pressed("move_right") or Input.is_action_just_pressed("move_left") \
		or Input.is_action_just_pressed("move_down") or Input.is_action_just_pressed("move_up")
	var dodge_just := Input.is_action_just_pressed("dodge")

	if p.state == Fighter.S.GB_HOLD:
		if dir != Vector2i.ZERO and dir_just:
			p.try_throw(dir)
	elif Input.is_action_pressed("dodge"):
		if dir != Vector2i.ZERO and (dir_just or dodge_just):
			p.try_dodge(dir)
		elif dir == Vector2i.ZERO and dodge_just:
			p.try_dodge(-p.facing)   # back-step
	elif dir != Vector2i.ZERO:
		p.try_move(dir)


func _do_action(a: String) -> bool:
	match a:
		"light":
			return player.try_light()
		"heavy":
			return player.try_heavy()
		"guard_break":
			return player.try_guard_break()
		"bash":
			return player.try_bash()
	return false


func _on_fighter_died(_f: Fighter) -> void:
	# Scoring waits until the banner ends, so a same-frame double KO counts as a draw.
	if phase == Phase.FIGHT:
		phase = Phase.ROUND_OVER
		phase_time = ROUND_OVER_TIME


func popup(text: String, at: Vector2, color: Color) -> void:
	var t := FloatText.new()
	t.text = text
	t.color = color
	t.position = at
	t.z_index = 40
	add_child(t)


# ============================================================================
# Input map (created in code so the project needs no editor setup)
# ============================================================================

func _setup_input() -> void:
	# Keyboard / mouse, plus a gamepad layout modelled on the usual
	# three-direction-guard console scheme (Xbox names; PlayStation equivalents in README).
	_add_input("move_up", [KEY_W], [], [], [[JOY_AXIS_LEFT_Y, -1.0]])
	_add_input("move_down", [KEY_S], [], [], [[JOY_AXIS_LEFT_Y, 1.0]])
	_add_input("move_left", [KEY_A], [], [], [[JOY_AXIS_LEFT_X, -1.0]])
	_add_input("move_right", [KEY_D], [], [], [[JOY_AXIS_LEFT_X, 1.0]])
	_add_input("dodge", [KEY_SHIFT], [], [JOY_BUTTON_A])
	_add_input("guard_left", [KEY_J, KEY_LEFT])
	_add_input("guard_top", [KEY_I, KEY_UP])
	_add_input("guard_right", [KEY_L, KEY_RIGHT])
	_add_input("light", [KEY_U], [MOUSE_BUTTON_LEFT], [JOY_BUTTON_RIGHT_SHOULDER])
	_add_input("heavy", [KEY_O], [MOUSE_BUTTON_RIGHT], [], [[JOY_AXIS_TRIGGER_RIGHT, 1.0]])
	_add_input("guard_break", [KEY_SPACE], [], [JOY_BUTTON_X])
	_add_input("bash", [KEY_E])
	_add_input("feint", [KEY_Q], [], [JOY_BUTTON_B])
	_add_input("restart", [KEY_R], [], [JOY_BUTTON_START])
	_add_input("toggle_training", [KEY_T], [], [JOY_BUTTON_BACK])
	_add_input("quit", [KEY_ESCAPE])
	# Match setup / results screens.
	_add_input("menu_left", [KEY_A, KEY_LEFT], [], [JOY_BUTTON_DPAD_LEFT], [[JOY_AXIS_LEFT_X, -1.0]])
	_add_input("menu_right", [KEY_D, KEY_RIGHT], [], [JOY_BUTTON_DPAD_RIGHT], [[JOY_AXIS_LEFT_X, 1.0]])
	_add_input("menu_up", [KEY_W, KEY_UP], [], [JOY_BUTTON_DPAD_UP], [[JOY_AXIS_LEFT_Y, -1.0]])
	_add_input("menu_down", [KEY_S, KEY_DOWN], [], [JOY_BUTTON_DPAD_DOWN], [[JOY_AXIS_LEFT_Y, 1.0]])
	_add_input("menu_confirm", [KEY_ENTER, KEY_KP_ENTER, KEY_SPACE], [], [JOY_BUTTON_A, JOY_BUTTON_START])
	_add_input("menu_back", [KEY_BACKSPACE], [], [JOY_BUTTON_B])


func _add_input(action: String, keys: Array, mouse_buttons: Array = [],
		joy_buttons: Array = [], joy_axes: Array = []) -> void:
	if InputMap.has_action(action):
		return
	InputMap.add_action(action, STICK_DEADZONE)
	for k in keys:
		var ev := InputEventKey.new()
		ev.physical_keycode = k
		InputMap.action_add_event(action, ev)
	for b in mouse_buttons:
		var mb := InputEventMouseButton.new()
		mb.button_index = b
		InputMap.action_add_event(action, mb)
	for jb in joy_buttons:
		var jev := InputEventJoypadButton.new()
		jev.button_index = jb
		InputMap.action_add_event(action, jev)
	for ax in joy_axes:
		var jm := InputEventJoypadMotion.new()
		jm.axis = ax[0]
		jm.axis_value = ax[1]
		InputMap.action_add_event(action, jm)


## Right stick picks the guard closest to where it points (down = no change).
func _read_guard_stick() -> int:
	var v := Vector2(Input.get_joy_axis(0, JOY_AXIS_RIGHT_X), Input.get_joy_axis(0, JOY_AXIS_RIGHT_Y))
	if v.length() < GUARD_STICK_THRESHOLD:
		return -1
	var a := rad_to_deg(v.angle())   # 0 = right, -90 = up, +-180 = left
	if a >= -135.0 and a <= -45.0:
		return Fighter.G_TOP
	if a > -45.0 and a < 60.0:
		return Fighter.G_RIGHT
	if a < -135.0 or a > 120.0:
		return Fighter.G_LEFT
	return -1


func _input(event: InputEvent) -> void:
	if event is InputEventJoypadButton:
		using_pad = true
	elif event is InputEventJoypadMotion:
		if absf((event as InputEventJoypadMotion).axis_value) > STICK_DEADZONE:
			using_pad = true
	elif event is InputEventKey or event is InputEventMouseButton:
		using_pad = false


# ============================================================================
# Map drawing
# ============================================================================

func _draw() -> void:
	for y in rows:
		for x in cols:
			var c := Vector2i(x, y)
			var r := Rect2(Vector2(c) * TILE, Vector2(TILE, TILE))
			if walls.has(c):
				draw_rect(r, Color(0.22, 0.23, 0.27))
				draw_rect(Rect2(r.position, Vector2(TILE, 8)), Color(0.34, 0.35, 0.4))
				var off := 0 if y % 2 == 0 else TILE / 2
				for bx in [off, off + TILE / 2]:
					var lx: float = r.position.x + fmod(float(bx), float(TILE))
					draw_line(Vector2(lx, r.position.y + 8), Vector2(lx, r.end.y), Color(0.16, 0.16, 0.19), 2.0)
				draw_line(Vector2(r.position.x, r.position.y + 36), Vector2(r.end.x, r.position.y + 36), Color(0.16, 0.16, 0.19), 2.0)
			else:
				var shade := 0.36 if (x + y) % 2 == 0 else 0.32
				draw_rect(r, Color(shade + 0.06, shade + 0.03, shade - 0.04))
				draw_rect(r, Color(0, 0, 0, 0.18), false, 1.0)
