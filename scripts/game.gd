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

## When true, _process does nothing and the caller drives step() (used by tests).
var manual := false

var cols := 0
var rows := 0
var walls := {}
var astar := AStarGrid2D.new()
var player: Fighter
var enemy: Fighter
var ai: DuelAI
var hud: Hud
var game_over := false
var result_text := ""
var training := false

var _buffered := ""
var _buffer_time := 0.0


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
	if Input.is_action_just_pressed("restart"):
		get_tree().reload_current_scene()
		return
	if Input.is_action_just_pressed("quit"):
		get_tree().quit()
		return
	if Input.is_action_just_pressed("toggle_training"):
		training = not training
		ai.training = training
	if not game_over:
		_handle_player_input(delta)
	step(delta)


func step(delta: float) -> void:
	if not game_over:
		ai.update(delta)
	player.tick(delta)
	enemy.tick(delta)
	hud.queue_redraw()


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


func _on_fighter_died(f: Fighter) -> void:
	game_over = true
	result_text = "DEFEAT" if f == player else "VICTORY"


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
	_add_keys("move_up", [KEY_W])
	_add_keys("move_down", [KEY_S])
	_add_keys("move_left", [KEY_A])
	_add_keys("move_right", [KEY_D])
	_add_keys("dodge", [KEY_SHIFT])
	_add_keys("guard_left", [KEY_J, KEY_LEFT])
	_add_keys("guard_top", [KEY_I, KEY_UP])
	_add_keys("guard_right", [KEY_L, KEY_RIGHT])
	_add_keys("light", [KEY_U], [MOUSE_BUTTON_LEFT])
	_add_keys("heavy", [KEY_O], [MOUSE_BUTTON_RIGHT])
	_add_keys("guard_break", [KEY_SPACE])
	_add_keys("bash", [KEY_E])
	_add_keys("feint", [KEY_Q])
	_add_keys("restart", [KEY_R])
	_add_keys("toggle_training", [KEY_T])
	_add_keys("quit", [KEY_ESCAPE])


func _add_keys(action: String, keys: Array, mouse_buttons: Array = []) -> void:
	if InputMap.has_action(action):
		return
	InputMap.add_action(action)
	for k in keys:
		var ev := InputEventKey.new()
		ev.physical_keycode = k
		InputMap.action_add_event(action, ev)
	for b in mouse_buttons:
		var mb := InputEventMouseButton.new()
		mb.button_index = b
		InputMap.action_add_event(action, mb)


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
