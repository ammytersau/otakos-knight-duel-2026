class_name DuelSim
extends RefCounted
## The whole duel as a deterministic state machine.
##
## step(input_p0, input_p1) advances exactly one 60 Hz frame. Given the same
## starting state and inputs, every machine produces the same result, which is
## what rollback netcode relies on. No floats, no randomness, no node access.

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
const STARTS: Array[Vector2i] = [Vector2i(2, 4), Vector2i(9, 3)]
const MAX_FIRST_TO := 99
## Pace: every (T) duration in Fighter is multiplied by tempo / 100.
## 100 = the original fast pace; higher = slower and easier to read.
## Chosen per match in the menu (online, the challenger's / host's value).
const DEFAULT_TEMPO := 140
const MIN_TEMPO := 70
const MAX_TEMPO := 250
const ROUND_INTRO_FRAMES := 90
const ROUND_OVER_FRAMES := 120
const INPUT_BUFFER_FRAMES := 11
## Dodge: hold the dodge button, THEN press a direction. Tapping the dodge
## button (released within this many frames, no direction pressed) back-steps.
const BACKSTEP_TAP_FRAMES := 12
## A dodge waits this many frames after the direction press, so two keys
## pressed slightly apart (W then D) still give one diagonal dodge.
const DODGE_CHORD_FRAMES := 2
const HEADER_FIELDS := 22

enum Phase { ROUND_INTRO, FIGHT, ROUND_OVER, MATCH_OVER }

var cols := 0
var rows := 0
var walls := {}
var astar := AStarGrid2D.new()
var fighters: Array[Fighter] = []
var first_to := 3
var tempo := DEFAULT_TEMPO
## Sides that count as "ready" for a rematch automatically (the AI).
var auto_ready: Array[bool] = [false, false]
## Events produced while stepping: [frame, fighter_index, text, color].
## The presentation layer drains this list.
var events: Array = []
var resolving := false

# ---- Saved state ----
var frame := 0
var phase: int = Phase.ROUND_INTRO
var phase_time := 0
var score: Array[int] = [0, 0]
var round_num := 1
var prev_input: Array[int] = [0, 0]
var buf_action: Array[int] = [0, 0]
var buf_time: Array[int] = [0, 0]
var ready: Array[bool] = [false, false]
var hitstop := 0                          ## frames left of the impact freeze
var dodge_hold: Array[int] = [0, 0]       ## frames the dodge button has been held
var dodge_used: Array[bool] = [false, false]  ## a direction was pressed during this hold
var dodge_buf: Array[int] = [0, 0]        ## buffered dodge direction (InputBits move bits)
var dodge_buf_time: Array[int] = [0, 0]   ## frames the buffered dodge stays valid



func _init(first_to_rounds: int = 3, tempo_pct: int = DEFAULT_TEMPO) -> void:
	first_to = clampi(first_to_rounds, 1, MAX_FIRST_TO)
	tempo = clampi(tempo_pct, MIN_TEMPO, MAX_TEMPO)
	_build_map()
	for i in 2:
		var f := Fighter.new()
		f.sim = self
		f.index = i
		fighters.append(f)
	fighters[0].opponent = fighters[1]
	fighters[1].opponent = fighters[0]
	start_match()


# ============================================================================
# Match flow
# ============================================================================

func start_match() -> void:
	score = [0, 0]
	round_num = 1
	ready = [false, false]
	_begin_round()


func _begin_round() -> void:
	hitstop = 0
	for i in 2:
		fighters[i].reset_for_round(STARTS[i])
		buf_action[i] = 0
		buf_time[i] = 0
		dodge_buf[i] = 0
		dodge_used[i] = true   # a dodge button held through the intro does nothing
	fighters[0].facing = Vector2i.RIGHT
	fighters[1].facing = Vector2i.LEFT
	phase = Phase.ROUND_INTRO
	phase_time = ROUND_INTRO_FRAMES


func _finish_round() -> void:
	var alive0 := not fighters[0].is_dead()
	var alive1 := not fighters[1].is_dead()
	if alive0 and not alive1:
		score[0] += 1
	elif alive1 and not alive0:
		score[1] += 1
	if score[0] >= first_to or score[1] >= first_to:
		phase = Phase.MATCH_OVER
		ready = [false, false]
		return
	round_num += 1
	_begin_round()


## Winner of the match (-1 while undecided).
func match_winner() -> int:
	if score[0] >= first_to:
		return 0
	if score[1] >= first_to:
		return 1
	return -1


## Winner of the round being shown in ROUND_OVER (-1 = double KO / undecided).
func round_winner() -> int:
	var d0 := fighters[0].is_dead()
	var d1 := fighters[1].is_dead()
	if d1 and not d0:
		return 0
	if d0 and not d1:
		return 1
	return -1


# ============================================================================
# Stepping
# ============================================================================

func step(input0: int, input1: int) -> void:
	var inputs: Array[int] = [input0 & InputBits.MASK, input1 & InputBits.MASK]
	var order: Array[int] = [0, 1]
	if frame % 2 == 1:
		order = [1, 0]
	if phase == Phase.FIGHT and hitstop > 0:
		_hitstop_step(inputs)
		return
	match phase:
		Phase.FIGHT:
			for i in order:
				_apply_input(i, inputs[i])
		Phase.MATCH_OVER:
			for i in 2:
				var pressed := inputs[i] & ~prev_input[i]
				if (pressed & InputBits.CONFIRM) != 0 or auto_ready[i]:
					ready[i] = true
			if ready[0] and ready[1]:
				start_match()

	_advance(order)

	match phase:
		Phase.ROUND_INTRO:
			phase_time -= 1
			if phase_time <= 0:
				phase = Phase.FIGHT
		Phase.FIGHT:
			if fighters[0].is_dead() or fighters[1].is_dead():
				phase = Phase.ROUND_OVER
				phase_time = ROUND_OVER_FRAMES
		Phase.ROUND_OVER:
			phase_time -= 1
			if phase_time <= 0:
				_finish_round()
	prev_input = inputs
	frame += 1


func _apply_input(i: int, bits: int) -> void:
	var f := fighters[i]
	var prev := prev_input[i]
	var pressed := bits & ~prev

	var g := InputBits.guard(bits)
	if g >= 0:
		f.set_guard(g)
	if pressed & InputBits.FEINT:
		f.try_feint()

	for action: int in [InputBits.LIGHT, InputBits.HEAVY, InputBits.GUARD_BREAK, InputBits.BASH]:
		if pressed & action:
			buf_action[i] = action
			buf_time[i] = INPUT_BUFFER_FRAMES
	if buf_action[i] != 0:
		if _do_action(f, buf_action[i]):
			buf_action[i] = 0
		else:
			buf_time[i] -= 1
			if buf_time[i] <= 0:
				buf_action[i] = 0

	var dir := InputBits.move(bits)
	var dir_just := dir != Vector2i.ZERO and dir != InputBits.move(prev)
	var dodge_held := (bits & InputBits.DODGE) != 0
	var dodge_just := (pressed & InputBits.DODGE) != 0
	var dodge_released := not dodge_held and (prev & InputBits.DODGE) != 0
	if dodge_just:
		dodge_hold[i] = 0
		dodge_used[i] = false
	if dodge_held:
		dodge_hold[i] = mini(dodge_hold[i] + 1, 999)

	# Dodge is a modifier: while it is held you don't walk, and each direction
	# pressed during the hold dodges that way (buffered briefly, so a press
	# during recovery still comes out).
	if f.state == Fighter.S.GB_HOLD:
		if dir_just:
			f.try_throw(dir)
	elif dodge_held:
		if dir_just:
			dodge_used[i] = true   # a direction was given, so releasing won't back-step
			dodge_buf[i] = bits & 0xF
			dodge_buf_time[i] = INPUT_BUFFER_FRAMES + DODGE_CHORD_FRAMES
	elif dodge_released:
		if not dodge_used[i] and dodge_hold[i] <= BACKSTEP_TAP_FRAMES:
			if f.try_dodge(-f.facing):   # tap = back-step
				dodge_used[i] = true
	elif dir != Vector2i.ZERO and dodge_buf[i] == 0:
		f.try_move(dir)

	if dodge_buf[i] != 0:
		dodge_buf_time[i] -= 1
		if dodge_buf_time[i] <= INPUT_BUFFER_FRAMES and f.try_dodge(InputBits.move(dodge_buf[i])):
			dodge_buf[i] = 0
		elif dodge_buf_time[i] <= 0:
			dodge_buf[i] = 0


func _do_action(f: Fighter, action: int) -> bool:
	match action:
		InputBits.LIGHT:
			return f.try_light()
		InputBits.HEAVY:
			return f.try_heavy()
		InputBits.GUARD_BREAK:
			return f.try_guard_break()
		InputBits.BASH:
			return f.try_bash()
	return false


## Timers, then every action whose timer ran out resolves. Decisions read the
## state from before resolution and effects on a fighter that is itself
## resolving are deferred, so the outcome does not depend on processing order.
func _advance(order: Array[int]) -> void:
	for f in fighters:
		f.tick_counters()
	var pending: Array[Fighter] = []
	for i in order:
		var f := fighters[i]
		f.deferred_state = -1
		if f.state != Fighter.S.IDLE and f.state != Fighter.S.DEAD:
			f.state_time -= 1
			if f.state_time <= 0:
				pending.append(f)
	for f in fighters:
		f.pre_state = f.state
		f.pre_cell = f.cell
	if pending.is_empty():
		return
	resolving = true
	for f in pending:
		f.resolving = true
	for f in pending:
		f.on_timeout()
		f.resolving = false
		f.apply_deferred()
	resolving = false


## A frame of impact freeze: no timers run and nobody acts. Attack presses are
## buffered, and the previous input is kept so presses made during the freeze
## are still seen as presses once it ends.
func _hitstop_step(inputs: Array[int]) -> void:
	hitstop -= 1
	for i in 2:
		var pressed := inputs[i] & ~prev_input[i]
		for action: int in [InputBits.LIGHT, InputBits.HEAVY, InputBits.GUARD_BREAK, InputBits.BASH]:
			if pressed & action:
				buf_action[i] = action
				buf_time[i] = INPUT_BUFFER_FRAMES
	frame += 1


## A base duration (frames at the original pace) scaled to this match's pace.
func t(base_frames: int) -> int:
	return (base_frames * tempo + 50) / 100


func add_hitstop(frames: int) -> void:
	hitstop = maxi(hitstop, frames)


func emit_event(fighter_index: int, text: String, color: Color, fx: String = "") -> void:
	events.append([frame, fighter_index, text, color, fx])


# ============================================================================
# Save / load / checksum
# ============================================================================

func save_state() -> PackedInt64Array:
	var s := PackedInt64Array()
	for v: int in [frame, phase, phase_time, score[0], score[1], round_num,
			prev_input[0], prev_input[1], buf_action[0], buf_action[1],
			buf_time[0], buf_time[1], int(ready[0]), int(ready[1]), hitstop,
			dodge_hold[0], dodge_hold[1], int(dodge_used[0]), int(dodge_used[1]),
			dodge_buf[0] | (dodge_buf_time[0] << 4), dodge_buf[1] | (dodge_buf_time[1] << 4), tempo]:
		s.append(v)
	for f in fighters:
		f.save_into(s)
	return s


func load_state(s: PackedInt64Array) -> void:
	frame = s[0]
	phase = s[1]
	phase_time = s[2]
	score = [s[3], s[4]]
	round_num = s[5]
	prev_input = [s[6], s[7]]
	buf_action = [s[8], s[9]]
	buf_time = [s[10], s[11]]
	ready = [s[12] != 0, s[13] != 0]
	hitstop = s[14]
	dodge_hold = [s[15], s[16]]
	dodge_used = [s[17] != 0, s[18] != 0]
	dodge_buf = [s[19] & 0xF, s[20] & 0xF]
	dodge_buf_time = [s[19] >> 4, s[20] >> 4]
	tempo = s[21]
	var i := HEADER_FIELDS
	for f in fighters:
		i = f.load_from(s, i)


func checksum() -> int:
	return checksum_of(save_state())


## 32-bit FNV-1a over the state words (identical on every platform).
static func checksum_of(s: PackedInt64Array) -> int:
	var h := 2166136261
	for v in s:
		for k in 8:
			h = h ^ ((v >> (8 * k)) & 0xFF)
			h = (h * 16777619) & 0xFFFFFFFF
	return h


# ============================================================================
# Grid
# ============================================================================

func _build_map() -> void:
	rows = MAP.size()
	cols = MAP[0].length()
	astar.region = Rect2i(0, 0, cols, rows)
	astar.cell_size = Vector2(1, 1)
	astar.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_ONLY_IF_NO_OBSTACLES
	astar.update()
	for y in rows:
		for x in cols:
			if MAP[y][x] == "#":
				walls[Vector2i(x, y)] = true
				astar.set_point_solid(Vector2i(x, y), true)


static func cheb(a: Vector2i, b: Vector2i) -> int:
	return maxi(absi(a.x - b.x), absi(a.y - b.y))


func is_wall(c: Vector2i) -> bool:
	return c.x < 0 or c.y < 0 or c.x >= cols or c.y >= rows or walls.has(c)


func is_free(c: Vector2i) -> bool:
	if is_wall(c):
		return false
	for f in fighters:
		if f.cell == c:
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


## Push a fighter up to `tiles` cells. Returns true if something stopped it early.
func push(f: Fighter, dir: Vector2i, tiles: int) -> bool:
	for _i in tiles:
		if can_step(f.cell, dir):
			f.cell += dir
		else:
			return true
	return false


## First step of a shortest path (ZERO if none). Used by the offline AI only.
func next_step_toward(from: Vector2i, to: Vector2i) -> Vector2i:
	var path: Array[Vector2i] = astar.get_id_path(from, to)
	if path.size() < 2:
		return Vector2i.ZERO
	return path[1] - from
