class_name DuelAI
extends RefCounted
## Reactive offline opponent. It reads the player's actions with a human-ish
## reaction delay and a chance to guess wrong, so it can be beaten by mix-ups.
## It drives its fighter through the same commands the inputs use. Offline
## only: it uses randomness, so it is never part of a networked match.

const DT := 1.0 / 60.0

var me: Fighter
var foe: Fighter
var sim: DuelSim
var training := false   ## only defends, never attacks

var _think := 1.0
var _seen_attack := -1
var _guard_timer := -1.0
var _guard_target := Fighter.G_TOP
var _parry_planned := false
var _seen_bash := -1
var _dodge_timer := -1.0
var _tech_decided := false
var _tech_timer := -1.0
var _hold_decided := false
var _hold_timer := -1.0
var _hold_choice := ""
var _feint_plan := ""       # "", "gb" or "bash": feint the current heavy into this
var _feint_at := 0


func _init(sim_: DuelSim, my_index: int) -> void:
	sim = sim_
	me = sim.fighters[my_index]
	foe = me.opponent


## Forget all pending reactions and plans (new round).
func reset() -> void:
	_think = 1.0
	_seen_attack = -1
	_guard_timer = -1.0
	_parry_planned = false
	_seen_bash = -1
	_dodge_timer = -1.0
	_tech_decided = false
	_tech_timer = -1.0
	_hold_decided = false
	_hold_timer = -1.0
	_hold_choice = ""
	_feint_plan = ""


## Call once per simulation frame, before DuelSim.step().
func update() -> void:
	if me.is_dead() or foe.is_dead():
		return
	_defend()
	_handle_grabs()
	if not training:
		_attack()


# ----------------------------------------------------------------------------
# Defence
# ----------------------------------------------------------------------------

func _defend() -> void:
	# React to a new incoming light/heavy.
	if foe.state == Fighter.S.WINDUP and foe.action_id != _seen_attack:
		_seen_attack = foe.action_id
		var correct := Fighter.mirror(foe.attack_dir)
		var heavy := foe.attack_kind == Fighter.KIND_HEAVY
		var p_block := (0.88 if heavy else 0.72) + (0.1 if training else 0.0)
		if foe.chain_idx > 0:
			p_block -= 0.1
		if randf() < p_block:
			_guard_target = correct
		else:
			_guard_target = (correct + 1 + randi() % 2) % 3
		_guard_timer = randf_range(0.16, 0.3)
		_parry_planned = not training and _guard_target == correct \
			and randf() < (0.35 if heavy else 0.15)

	if _guard_timer >= 0.0:
		_guard_timer -= DT
		if _guard_timer < 0.0:
			me.set_guard(_guard_target)

	if _parry_planned:
		if foe.state != Fighter.S.WINDUP or foe.action_id != _seen_attack:
			_parry_planned = false
		elif foe.state_time <= sim.t(Fighter.PARRY_WINDOW) * 3 / 4 \
				and me.guard == Fighter.mirror(foe.attack_dir) and me.state == Fighter.S.IDLE:
			_parry_planned = false
			me.try_heavy()

	# React to a shoulder bash by dodging sideways.
	if foe.state == Fighter.S.BASH_WINDUP and foe.action_id != _seen_bash:
		_seen_bash = foe.action_id
		if randf() < (0.55 if training else 0.4):
			_dodge_timer = randf_range(0.1, 0.2)
	if _dodge_timer >= 0.0:
		_dodge_timer -= DT
		if _dodge_timer < 0.0:
			var d := foe.cell - me.cell
			var away := Vector2i(signi(d.x), signi(d.y))
			var side := Vector2i(-away.y, away.x)
			var options: Array[Vector2i] = [side, -side, -away]
			if randf() < 0.5:
				options = [-side, side, -away]
			var dodged := false
			for o in options:
				if sim.can_step(me.cell, o):
					dodged = me.try_dodge(o)
					break
			if not dodged:
				me.try_dodge(-away)


# ----------------------------------------------------------------------------
# Guard breaks: countering and follow-ups
# ----------------------------------------------------------------------------

func _handle_grabs() -> void:
	if me.state == Fighter.S.GB_CAUGHT:
		if not _tech_decided:
			_tech_decided = true
			_tech_timer = randf_range(0.1, 0.28) if randf() < (0.5 if training else 0.4) else -1.0
		if _tech_timer >= 0.0:
			_tech_timer -= DT
			if _tech_timer < 0.0:
				me.try_guard_break()
	else:
		_tech_decided = false
		_tech_timer = -1.0

	if me.state == Fighter.S.GB_HOLD and foe.state == Fighter.S.GUARD_BROKEN and not training:
		if not _hold_decided:
			_hold_decided = true
			_hold_timer = randf_range(0.08, 0.2)
			var r := randf()
			_hold_choice = "throw" if r < 0.35 else ("heavy" if r < 0.7 else "light")
		_hold_timer -= DT
		if _hold_timer < 0.0:
			match _hold_choice:
				"throw":
					var d := foe.cell - me.cell
					if not me.try_throw(Vector2i(signi(d.x), signi(d.y))):
						me.try_light()
				"heavy":
					me.set_guard(randi() % 3)
					me.try_heavy()
				_:
					me.set_guard(randi() % 3)
					me.try_light()
	elif me.state != Fighter.S.GB_HOLD:
		_hold_decided = false


# ----------------------------------------------------------------------------
# Offence
# ----------------------------------------------------------------------------

func _attack() -> void:
	_think -= DT

	# Planned feint out of a heavy wind-up.
	if _feint_plan != "" and me.state == Fighter.S.WINDUP and me.attack_kind == Fighter.KIND_HEAVY:
		if me.state_time <= _feint_at:
			var plan := _feint_plan
			_feint_plan = ""
			if plan == "gb":
				me.try_guard_break()
			else:
				me.try_bash()
		return
	elif me.state != Fighter.S.WINDUP:
		_feint_plan = ""

	if me.state != Fighter.S.IDLE:
		return

	var dist := DuelSim.cheb(me.cell, foe.cell)
	var reach := sim.in_reach(me.cell, foe.cell)

	# Punish a defenceless opponent.
	if foe.state == Fighter.S.STAGGER or foe.state == Fighter.S.GUARD_BROKEN:
		if reach:
			me.set_guard(randi() % 3)
			if foe.state_time > sim.t(Fighter.HEAVY_WINDUP) + 6:
				me.try_heavy()
			else:
				me.try_light()
		else:
			me.try_move(sim.next_step_toward(me.cell, foe.cell))
		return
	if foe.state == Fighter.S.RECOVERY and foe.state_time > sim.t(Fighter.GB_WINDUP_TIME) + 6 and reach:
		me.try_guard_break()
		_think = randf_range(0.3, 0.7)
		return

	if not reach:
		if dist == 2 and _think <= 0.0 and randf() < 0.3 and me.stamina > 400:
			me.try_bash()   # lunging bash
			_think = randf_range(0.5, 1.0)
			return
		me.try_move(sim.next_step_toward(me.cell, foe.cell))
		return

	if _think > 0.0:
		return
	_think = randf_range(0.35, 0.95)
	if me.stamina < 250 and randf() < 0.7:
		return   # catch its breath, keep blocking

	var roll := randf()
	if roll < 0.4:
		_pick_dir()
		me.try_light()
	elif roll < 0.62:
		_pick_dir()
		me.try_heavy()
	elif roll < 0.76:
		me.try_guard_break()
	elif roll < 0.85:
		me.try_bash()
	elif roll < 0.94:
		_pick_dir()
		if me.try_heavy() and me.state == Fighter.S.WINDUP:
			_feint_plan = "gb" if randf() < 0.6 else "bash"
			_feint_at = randi_range(sim.t(Fighter.FEINT_CUTOFF) + 5, sim.t(Fighter.HEAVY_WINDUP) * 2 / 3)
	else:
		_think = randf_range(0.6, 1.2)   # hold and watch


## Mostly aim at a side the player is not guarding.
func _pick_dir() -> void:
	var blocked_by_foe := Fighter.mirror(foe.guard)   # my attack dir that the foe's guard stops
	var d := randi() % 3
	if randf() < 0.65:
		while d == blocked_by_foe:
			d = randi() % 3
	me.set_guard(d)
