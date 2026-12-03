class_name TestRunner
extends Node
## Headless engine tests:  godot --headless --path . -- --run-tests
## Prints one line per test and exits with code 0 only if all pass.

var game: Game
var _failures := 0
var _passes := 0


func run() -> void:
	game.manual = true
	_case("input bits round trip", _test_input_bits)
	_case("same inputs give the same match", _test_determinism)
	_case("save/load restores the exact state", _test_save_load)
	_case("matches finish and rematch", _test_match_flow)
	_case("dodge: hold dodge, then a direction", _test_dodge_input)
	_case("hitstop freezes the duel on impact", _test_hitstop)
	_case("pace setting scales action timings", _test_tempo)
	_case("rollback: perfect link", _test_rollback.bind(0, 0, 0, 11, 1.0))
	_case("rollback: 100 ms latency + jitter", _test_rollback.bind(6, 3, 0, 12, 1.0))
	_case("rollback: 20% packet loss", _test_rollback.bind(4, 2, 20, 13, 1.0))
	_case("rollback: uneven tick rates", _test_rollback.bind(3, 4, 10, 14, 0.85))
	_case("rollback: desync is detected", _test_desync_detected)
	print("TESTS: %d passed, %d failed" % [_passes, _failures])
	get_tree().quit(1 if _failures > 0 else 0)


func _case(test_name: String, fn: Callable) -> void:
	var err: String = fn.call()
	if err == "":
		_passes += 1
		print("TEST PASS  %s" % test_name)
	else:
		_failures += 1
		print("TEST FAIL  %s: %s" % [test_name, err])


## Pseudo-random "player" input: holds each choice for a few frames, so
## predictions are sometimes right and sometimes wrong, like real play.
class InputGen:
	var rng := RandomNumberGenerator.new()
	var current := 0
	var hold := 0

	func _init(seed_value: int) -> void:
		rng.seed = seed_value

	func next() -> int:
		if hold > 0:
			hold -= 1
			return current
		hold = rng.randi_range(2, 12)
		var move := Vector2i.ZERO
		if rng.randf() < 0.35:
			move = Vector2i(rng.randi_range(-1, 1), rng.randi_range(-1, 1))
		var buttons := 0
		var r := rng.randf()
		if r < 0.12:
			buttons = InputBits.LIGHT
		elif r < 0.2:
			buttons = InputBits.HEAVY
		elif r < 0.24:
			buttons = InputBits.GUARD_BREAK
		elif r < 0.27:
			buttons = InputBits.BASH
		elif r < 0.3:
			buttons = InputBits.DODGE
		elif r < 0.32:
			buttons = InputBits.FEINT
		elif r < 0.34:
			buttons = InputBits.CONFIRM
		current = InputBits.make(move, rng.randi_range(0, 2), buttons)
		return current


# ----------------------------------------------------------------------------

func _test_input_bits() -> String:
	for mx in [-1, 0, 1]:
		for my in [-1, 0, 1]:
			for g in [-1, 0, 1, 2]:
				for b: int in [0, InputBits.LIGHT, InputBits.BUTTONS]:
					var bits := InputBits.make(Vector2i(mx, my), g, b)
					if InputBits.move(bits) != Vector2i(mx, my) or InputBits.guard(bits) != g:
						return "mismatch for %s %d %d" % [Vector2i(mx, my), g, b]
					if (bits & InputBits.BUTTONS) != b or bits & ~InputBits.MASK != 0:
						return "button bits wrong for %d" % b
	return ""


func _run_inputs(sim: DuelSim, frames: int, seed_value: int) -> void:
	var g0 := InputGen.new(seed_value)
	var g1 := InputGen.new(seed_value + 1000)
	for i in frames:
		sim.step(g0.next(), g1.next())


## Start the first round with the knights face to face, so random play
## actually fights instead of wandering the arena.
func _face_off(sim: DuelSim) -> DuelSim:
	sim.fighters[0].cell = Vector2i(5, 3)
	sim.fighters[1].cell = Vector2i(6, 3)
	return sim


func _test_determinism() -> String:
	var a := _face_off(DuelSim.new(3))
	var b := _face_off(DuelSim.new(3))
	_run_inputs(a, 6000, 7)
	_run_inputs(b, 6000, 7)
	if a.checksum() != b.checksum():
		return "checksums differ: %d vs %d" % [a.checksum(), b.checksum()]
	if a.score == [0, 0] and a.fighters[0].hp == Fighter.MAX_HP and a.fighters[1].hp == Fighter.MAX_HP:
		return "random play never landed a hit (test inputs too weak?)"
	var c := _face_off(DuelSim.new(3))
	_run_inputs(c, 6000, 8)
	if c.checksum() == a.checksum():
		return "different inputs gave the same result"
	return ""


func _test_save_load() -> String:
	var sim := DuelSim.new(5)
	_run_inputs(sim, 900, 21)
	var saved := sim.save_state()
	var before := sim.checksum()
	var g0 := InputGen.new(99)
	var g1 := InputGen.new(98)
	var inputs: Array[int] = []
	for i in 600:
		inputs.append(g0.next())
		inputs.append(g1.next())
	for i in 600:
		sim.step(inputs[2 * i], inputs[2 * i + 1])
	var after := sim.checksum()
	sim.load_state(saved)
	if sim.checksum() != before:
		return "state after load differs from the saved one"
	if sim.save_state() != saved:
		return "save -> load -> save is not identical"
	for i in 600:
		sim.step(inputs[2 * i], inputs[2 * i + 1])
	if sim.checksum() != after:
		return "re-simulating after load diverged"
	return ""


func _test_match_flow() -> String:
	var sim := DuelSim.new(1)
	sim.phase = DuelSim.Phase.FIGHT
	sim.fighters[1].hp = 1
	sim.fighters[0].reset_for_round(Vector2i(4, 3))
	sim.fighters[0].hp = Fighter.MAX_HP
	sim.fighters[1].cell = Vector2i(5, 3)
	sim.fighters[0].facing = Vector2i.RIGHT
	sim.fighters[1].facing = Vector2i.LEFT
	sim.fighters[1].set_guard(Fighter.G_LEFT)
	sim.fighters[0].set_guard(Fighter.G_TOP)
	if not sim.fighters[0].try_light():
		return "light attack refused"
	for i in sim.t(Fighter.LIGHT_WINDUP) + DuelSim.ROUND_OVER_FRAMES + 5:
		sim.step(0, 0)
	if sim.phase != DuelSim.Phase.MATCH_OVER or sim.match_winner() != 0:
		return "expected P1 to win the first-to-1 match (phase %d, score %s)" % [sim.phase, sim.score]
	sim.step(InputBits.CONFIRM, 0)
	if sim.phase != DuelSim.Phase.MATCH_OVER or not sim.ready[0] or sim.ready[1]:
		return "one confirm should only ready P1"
	sim.step(0, InputBits.CONFIRM)
	if sim.phase != DuelSim.Phase.ROUND_INTRO or sim.score != [0, 0]:
		return "both ready should start a rematch"
	return ""


## A sim in the FIGHT phase with P1 at (3, 4) facing P2 at (8, 4).
func _open_field() -> DuelSim:
	var sim := DuelSim.new(3)
	sim.phase = DuelSim.Phase.FIGHT
	sim.fighters[0].cell = Vector2i(3, 4)
	sim.fighters[1].cell = Vector2i(8, 4)
	return sim


func _test_dodge_input() -> String:
	var up := InputBits.make(Vector2i.UP, -1, 0)
	var dodge := InputBits.make(Vector2i.ZERO, -1, InputBits.DODGE)
	var dodge_up := InputBits.make(Vector2i.UP, -1, InputBits.DODGE)

	# Hold dodge, then press a direction: one dodge that way, no walk step first.
	var sim := _open_field()
	var f := sim.fighters[0]
	for i in 5:
		sim.step(dodge, 0)
	if f.state != Fighter.S.IDLE or f.cell != Vector2i(3, 4):
		return "holding dodge alone should do nothing yet"
	for i in DuelSim.DODGE_CHORD_FRAMES + 1:
		sim.step(dodge_up, 0)
	if f.state != Fighter.S.DODGE or f.cell != Vector2i(3, 3) or f.dodge_dir != Vector2i.UP:
		return "dodge + up should dodge up (state %d, cell %s)" % [f.state, f.cell]

	# Direction first, then dodge: walks, and does NOT dodge.
	sim = _open_field()
	f = sim.fighters[0]
	sim.step(up, 0)
	for i in 10:
		sim.step(dodge_up, 0)
	if f.state == Fighter.S.DODGE or f.cell != Vector2i(3, 3):
		return "direction then dodge should only walk one step (state %d, cell %s)" % [f.state, f.cell]

	# Tap dodge with no direction: back-step away from the rival.
	sim = _open_field()
	f = sim.fighters[0]
	for i in 4:
		sim.step(dodge, 0)
	sim.step(0, 0)
	if f.state != Fighter.S.DODGE or f.cell != Vector2i(2, 4):
		return "tapping dodge should back-step (state %d, cell %s)" % [f.state, f.cell]

	# Holding dodge for a long time and releasing does nothing.
	sim = _open_field()
	f = sim.fighters[0]
	for i in DuelSim.BACKSTEP_TAP_FRAMES + 10:
		sim.step(dodge, 0)
	sim.step(0, 0)
	if f.state != Fighter.S.IDLE or f.cell != Vector2i(3, 4):
		return "a long hold released without a direction should not dodge"
	return ""


func _test_hitstop() -> String:
	var sim := _open_field()
	var a := sim.fighters[0]
	var b := sim.fighters[1]
	b.cell = Vector2i(4, 4)
	a.set_guard(Fighter.G_TOP)
	b.set_guard(Fighter.G_LEFT)   # wrong side: the light lands
	a.try_light()
	var guard := 0
	while b.hp == Fighter.MAX_HP and guard < 200:
		sim.step(0, 0)
		guard += 1
	if b.hp == Fighter.MAX_HP:
		return "the light never landed"
	if sim.hitstop != Fighter.HITSTOP_LIGHT or b.state != Fighter.S.HITSTUN:
		return "expected %d frames of hitstop, got %d" % [Fighter.HITSTOP_LIGHT, sim.hitstop]
	var stun_left := b.state_time
	for i in Fighter.HITSTOP_LIGHT:
		sim.step(0, 0)
	if b.state_time != stun_left or sim.hitstop != 0:
		return "timers should not run during hitstop"
	sim.step(0, 0)
	if b.state_time != stun_left - 1:
		return "timers should resume after hitstop"
	return ""


func _test_tempo() -> String:
	var windups: Array[int] = []
	for tempo: int in [100, 200]:
		var sim := DuelSim.new(3, tempo)
		sim.phase = DuelSim.Phase.FIGHT
		if not sim.fighters[0].try_heavy():
			return "heavy refused at pace %d" % tempo
		windups.append(sim.fighters[0].state_time)
	if windups != [Fighter.HEAVY_WINDUP, Fighter.HEAVY_WINDUP * 2]:
		return "heavy wind-ups %s, expected base and double" % [windups]
	if DuelSim.new(3, 100).checksum() == DuelSim.new(3, 200).checksum():
		return "the pace should be part of the checked state (catches mismatched settings online)"
	if DuelSim.new(3, 9999).tempo != DuelSim.MAX_TEMPO:
		return "pace should be clamped"
	return ""


## Two rollback sessions over a simulated link, then the confirmed inputs are
## replayed on a plain sim: both peers must match that reference exactly.
func _test_rollback(latency: int, jitter: int, loss: int, seed_value: int, b_rate: float) -> String:
	var link := MemoryTransport.make_pair(latency, jitter, loss, seed_value)
	var sims: Array[DuelSim] = [DuelSim.new(3), DuelSim.new(3)]
	var sessions: Array[RollbackSession] = []
	for i in 2:
		var s := RollbackSession.new(sims[i], link[i], i)
		s.realtime = false
		s.record_inputs = true
		sessions.append(s)
	var gens: Array[InputGen] = [InputGen.new(seed_value * 3), InputGen.new(seed_value * 3 + 1)]
	var rate_rng := RandomNumberGenerator.new()
	rate_rng.seed = seed_value
	for t in 3600:
		link[0].now = t
		link[1].now = t
		sessions[0].tick(gens[0].next())
		if b_rate >= 1.0 or rate_rng.randf() < b_rate:
			sessions[1].tick(gens[1].next())
	# Let the link drain: tick with neutral input until both have confirmed everything.
	for t in range(3600, 3600 + 120):
		link[0].now = t
		link[1].now = t
		sessions[0].tick(0)
		sessions[1].tick(0)

	for s in sessions:
		if s.desynced:
			return "desync reported at frame %d" % s.desync_frame
	if sessions[0].checksums_matched < 5 or sessions[1].checksums_matched < 5:
		return "too few checksums compared (%d / %d)" % [sessions[0].checksums_matched, sessions[1].checksums_matched]
	if latency > 0 and sessions[0].rollbacks + sessions[1].rollbacks == 0:
		return "no rollbacks happened, test is not exercising prediction"

	# Replay confirmed inputs on a reference sim. Each peer is checked at its
	# newest final frame (all inputs before it confirmed).
	var check: Array[int] = []
	for s in sessions:
		check.append(mini(s.remote_contig, s.frame - 1))
	if mini(check[0], check[1]) < 1500:
		return "only %s frames confirmed" % [check]
	var ref := DuelSim.new(3)
	for f in maxi(check[0], check[1]) + 1:
		for i in 2:
			if f == check[i]:
				var s := sessions[i]
				if not s._states.has(f):
					return "peer %d has no saved state for frame %d" % [i, f]
				if DuelSim.checksum_of(s._states[f]) != ref.checksum():
					return "peer %d state at frame %d differs from the reference" % [i, f]
		var i0: int = sessions[0].local_log.get(f, -1)
		var i1: int = sessions[1].local_log.get(f, -1)
		if i0 < 0 or i1 < 0:
			break
		if sessions[1].remote_log.get(f, -2) != i0 or sessions[0].remote_log.get(f, -2) != i1:
			if f < mini(check[0], check[1]):
				return "a peer received a different input than was sent at frame %d" % f
		ref.step(i0, i1)
	print("    frames %d/%d  rollbacks %d/%d  max %d/%d  checksums %d/%d" % [
		sessions[0].frame, sessions[1].frame, sessions[0].rollbacks, sessions[1].rollbacks,
		sessions[0].max_rollback_seen, sessions[1].max_rollback_seen,
		sessions[0].checksums_matched, sessions[1].checksums_matched])
	return ""


## Tamper with one peer's simulation: the checksum exchange must notice.
func _test_desync_detected() -> String:
	var link := MemoryTransport.make_pair(2, 0, 0, 5)
	var sims: Array[DuelSim] = [DuelSim.new(3), DuelSim.new(3)]
	var sessions: Array[RollbackSession] = []
	for i in 2:
		var s := RollbackSession.new(sims[i], link[i], i)
		s.realtime = false
		sessions.append(s)
	for t in 600:
		link[0].now = t
		link[1].now = t
		if t == 200:
			sims[1].fighters[0].hp -= 1   # corrupt peer B's copy of player A
		sessions[0].tick(0)
		sessions[1].tick(0)
	if not sessions[0].desynced or not sessions[1].desynced:
		return "desync not detected"
	return ""
