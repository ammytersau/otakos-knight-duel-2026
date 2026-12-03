class_name Fighter
extends Node2D
## A two-handed longsword duelist with a three-direction guard.
##
## Directions (guard / attack) are stored in the fighter's OWN frame of
## reference. An attack thrown from the attacker's left arrives on the
## defender's right, so to block you must hold mirror(attack_dir).

signal died(fighter: Fighter)

const G_LEFT := 0
const G_TOP := 1
const G_RIGHT := 2

enum S {
	IDLE,          # guarding in `guard`, free to act / move
	WINDUP,        # light or heavy attack winding up (impact when timer hits 0)
	RECOVERY,      # after an action, cannot act or block
	HITSTUN,       # got hit
	BLOCKSTUN,     # blocked an attack (can still block)
	STAGGER,       # parried / bashed
	DODGE,         # dodging (i-frames at the start)
	GB_WINDUP,     # reaching for a guard break
	GB_HOLD,       # holding a guard-broken opponent (throw or attack)
	GB_CAUGHT,     # grabbed, short window to counter the guard break
	GUARD_BROKEN,  # guard broken / thrown, defenceless
	BASH_WINDUP,   # shoulder bash wind-up
	DEAD,
}

# --- General -----------------------------------------------------------------
const MAX_HP := 120.0
const MAX_STAMINA := 100.0
const STAMINA_REGEN := 30.0
const STAMINA_REGEN_DELAY := 0.7
const LOCK_RANGE := 5
const MOVE_CD := 0.2
const VISUAL_SPEED := 600.0

# --- Light / heavy attacks -----------------------------------------------------
const LIGHT_WINDUP := 0.5
const HEAVY_WINDUP := 0.9
const CHAIN_SPEED := 0.85        # chained attacks wind up faster
const CHAIN_WINDOW := 0.5        # time after recovery to continue a chain
const FINISHER_MULT := 1.35      # 3rd attack of a chain
const LIGHT_DMG := 12.0
const HEAVY_DMG := 24.0
const LIGHT_COST := 8.0
const HEAVY_COST := 14.0
const LIGHT_HIT_REC := 0.25
const HEAVY_HIT_REC := 0.4
const LIGHT_BLOCK_REC := 0.35
const HEAVY_BLOCK_REC := 0.45
const LIGHT_WHIFF_REC := 0.45
const HEAVY_WHIFF_REC := 0.7
const LIGHT_HITSTUN := 0.35
const HEAVY_HITSTUN := 0.55
const LIGHT_BLOCKSTUN := 0.12
const HEAVY_BLOCKSTUN := 0.2

# --- Parry / feint -------------------------------------------------------------
const PARRY_WINDOW := 0.3        # final part of an incoming wind-up that can be parried
const PARRY_REC := 0.15
const PARRIED_LIGHT_STAGGER := 0.8
const PARRIED_HEAVY_STAGGER := 1.0
const PARRIED_STAMINA_LOSS := 15.0
const FEINT_CUTOFF := PARRY_WINDOW   # heavies can only be feinted before this point
const FEINT_COST := 6.0
const FEINT_REC := 0.15

# --- Guard break -----------------------------------------------------------------
const GB_WINDUP_TIME := 0.3
const GB_COST := 12.0
const GB_WHIFF_REC := 0.6
const GB_BOUNCE_REC := 0.5
const TECH_WINDOW := 0.35        # time to counter a guard break
const TECHER_REC := 0.2
const TECHED_REC := 0.45
const GB_STUN := 1.1
const GB_HOLD_TIME := 1.1
const THROW_TILES := 2
const THROW_STUN := 0.9
const WALL_SPLAT_STUN := 1.6
const THROW_REC := 0.1

# --- Shoulder bash ---------------------------------------------------------------
const BASH_WINDUP_TIME := 0.4
const BASH_COST := 18.0
const BASH_STAGGER := 0.75
const BASH_WALL_STUN := 1.3
const BASH_STAMINA_DRAIN := 10.0
const BASH_HIT_REC := 0.15
const BASH_WHIFF_REC := 0.9

# --- Dodge -------------------------------------------------------------------------
const DODGE_TIME := 0.35
const IFRAME_TIME := 0.25
const DODGE_COST := 10.0

var display_name := "Sentinel"
var tabard_color := Color(0.2, 0.35, 0.7)
var trim_color := Color(0.85, 0.75, 0.35)
var is_player := false
var game: Game
var opponent: Fighter

var cell := Vector2i.ZERO
var facing := Vector2i.RIGHT
var guard := G_TOP
var state: S = S.IDLE
var state_time := 0.0
var state_total := 0.0
var attack_kind := ""          # "light" or "heavy"
var attack_dir := G_TOP
var attack_damage := 0.0
var chain_idx := 0             # 0 = opener, 1 = second, 2 = finisher
var chain_timer := 0.0
var action_id := 0             # increments each time a new offensive action starts
var hp := MAX_HP
var stamina := MAX_STAMINA
var stamina_delay := 0.0
var iframes := 0.0
var move_cd := 0.0
var gb_techable := false
var stagger_from_parry := false
var dodge_dir := Vector2i.ZERO

var _slash_fx := 0.0
var _slash_side := G_TOP
var _flash := 0.0
var _no_stam_cd := 0.0
var _shout_time := 0.0
## Fixed value for the heavy-attack pulse (>= 0), so screenshots are reproducible.
static var pulse_override := -1.0
var _bubble_style: StyleBoxFlat

const SHOUT_TEXT := "Miserum!"
const SHOUT_TIME := 0.9


static func mirror(d: int) -> int:
	return 2 - d


static func dir_name(d: int) -> String:
	return ["LEFT", "TOP", "RIGHT"][d]


# ============================================================================
# Simulation
# ============================================================================

func tick(delta: float) -> void:
	var target := game.cell_to_world(cell)
	position = position.move_toward(target, VISUAL_SPEED * delta)
	_slash_fx = maxf(0.0, _slash_fx - delta)
	_flash = maxf(0.0, _flash - delta * 4.0)
	_shout_time = maxf(0.0, _shout_time - delta)
	queue_redraw()
	if state == S.DEAD:
		return

	move_cd = maxf(0.0, move_cd - delta)
	iframes = maxf(0.0, iframes - delta)
	chain_timer = maxf(0.0, chain_timer - delta)
	_no_stam_cd = maxf(0.0, _no_stam_cd - delta)
	if chain_timer <= 0.0 and state == S.IDLE:
		chain_idx = 0

	if stamina_delay > 0.0:
		stamina_delay -= delta
	else:
		stamina = minf(MAX_STAMINA, stamina + STAMINA_REGEN * delta)

	if opponent != null and not opponent.is_dead() \
			and Game.cheb(cell, opponent.cell) <= LOCK_RANGE and opponent.cell != cell:
		var d := opponent.cell - cell
		facing = Vector2i(signi(d.x), signi(d.y))

	if state != S.IDLE:
		state_time -= delta
		if state_time <= 0.0:
			_on_state_timeout()


func _on_state_timeout() -> void:
	match state:
		S.WINDUP:
			_resolve_attack()
		S.GB_WINDUP:
			_resolve_guard_break()
		S.BASH_WINDUP:
			_resolve_bash()
		S.GB_CAUGHT:
			_enter(S.GUARD_BROKEN, GB_STUN)
			_popup("GUARD BROKEN", Color(0.8, 0.5, 1.0))
		_:
			_enter(S.IDLE, 0.0)


func _enter(s: S, t: float) -> void:
	state = s
	state_time = t
	state_total = t


## Restore everything for a new round and stand on `at`.
func reset_for_round(at: Vector2i) -> void:
	cell = at
	position = game.cell_to_world(at)
	hp = MAX_HP
	stamina = MAX_STAMINA
	stamina_delay = 0.0
	iframes = 0.0
	move_cd = 0.0
	guard = G_TOP
	attack_kind = ""
	gb_techable = false
	stagger_from_parry = false
	dodge_dir = Vector2i.ZERO
	_reset_chain()
	clear_shout()
	_slash_fx = 0.0
	_flash = 0.0
	_enter(S.IDLE, 0.0)


func clear_shout() -> void:
	_shout_time = 0.0


func is_dead() -> bool:
	return state == S.DEAD


func can_act() -> bool:
	return state == S.IDLE \
		or (state == S.GB_HOLD and opponent != null and opponent.state == S.GUARD_BROKEN)


func can_block() -> bool:
	return state == S.IDLE or state == S.BLOCKSTUN


## Guard side as seen by the player (the enemy's guard is mirrored so its
## indicator shows the side its attacks will arrive from).
func shown_side(d: int) -> int:
	return d if is_player else mirror(d)


func _spend(cost: float) -> bool:
	if stamina < cost:
		if _no_stam_cd <= 0.0:
			_popup("NO STAMINA", Color(0.6, 0.8, 1.0))
			_no_stam_cd = 0.6
		return false
	stamina -= cost
	stamina_delay = STAMINA_REGEN_DELAY
	return true


func _drain(amount: float) -> void:
	stamina = maxf(0.0, stamina - amount)
	stamina_delay = STAMINA_REGEN_DELAY


func _reset_chain() -> void:
	chain_idx = 0
	chain_timer = 0.0


# ============================================================================
# Commands (return true if the command was accepted)
# ============================================================================

func set_guard(d: int) -> void:
	if state in [S.WINDUP, S.BASH_WINDUP, S.GB_WINDUP, S.DEAD]:
		return
	guard = d


func try_move(dir: Vector2i) -> bool:
	if state != S.IDLE or move_cd > 0.0 or dir == Vector2i.ZERO:
		return false
	var options: Array[Vector2i] = [dir]
	if dir.x != 0 and dir.y != 0:
		options.append(Vector2i(dir.x, 0))
		options.append(Vector2i(0, dir.y))
	for o in options:
		if game.can_step(cell, o):
			cell += o
			move_cd = MOVE_CD
			return true
	return false


func try_dodge(dir: Vector2i) -> bool:
	if state != S.IDLE or dir == Vector2i.ZERO:
		return false
	if not _spend(DODGE_COST):
		return false
	dodge_dir = dir
	if game.can_step(cell, dir):
		cell += dir
	iframes = IFRAME_TIME
	move_cd = 0.0
	_enter(S.DODGE, DODGE_TIME)
	return true


func try_light() -> bool:
	return _start_attack("light")


func try_heavy() -> bool:
	if state == S.DODGE and _dodged_forward():
		return _start_bash(false)   # forward dodge + heavy = shoulder bash
	if not can_act():
		return false
	if _try_parry():
		return true
	return _start_attack("heavy")


func _start_attack(kind: String) -> bool:
	if not can_act():
		return false
	if not _spend(LIGHT_COST if kind == "light" else HEAVY_COST):
		return false
	chain_idx = mini(chain_idx + 1, 2) if chain_timer > 0.0 else 0
	chain_timer = 0.0
	attack_kind = kind
	attack_dir = guard
	var t := LIGHT_WINDUP if kind == "light" else HEAVY_WINDUP
	if chain_idx > 0:
		t *= CHAIN_SPEED
	attack_damage = LIGHT_DMG if kind == "light" else HEAVY_DMG
	if chain_idx == 2:
		attack_damage = roundf(attack_damage * FINISHER_MULT)
	action_id += 1
	_enter(S.WINDUP, t)
	return true


func _can_feint() -> bool:
	return state == S.WINDUP and attack_kind == "heavy" and state_time > FEINT_CUTOFF


func try_feint() -> bool:
	if not _can_feint() or not _spend(FEINT_COST):
		return false
	_reset_chain()
	_popup("FEINT", Color(0.8, 0.8, 0.8))
	_enter(S.RECOVERY, FEINT_REC)
	return true


func _try_parry() -> bool:
	var o := opponent
	if o == null or o.state != S.WINDUP or o.state_time > PARRY_WINDOW:
		return false
	if not game.in_reach(cell, o.cell) or guard != mirror(o.attack_dir):
		return false
	action_id += 1
	_reset_chain()
	o._get_parried()
	_popup("PARRY!", Color(1.0, 0.95, 0.4))
	_enter(S.RECOVERY, PARRY_REC)
	return true


func _get_parried() -> void:
	var heavy := attack_kind == "heavy"
	_reset_chain()
	_drain(PARRIED_STAMINA_LOSS)
	stagger_from_parry = true
	_enter(S.STAGGER, PARRIED_HEAVY_STAGGER if heavy else PARRIED_LIGHT_STAGGER)


func try_guard_break() -> bool:
	if state == S.GB_CAUGHT:
		return _tech()
	var feint := _can_feint()
	if state != S.IDLE and not feint:
		return false
	var cost := GB_COST + (FEINT_COST if feint else 0.0)
	if not _spend(cost):
		return false
	if feint:
		_popup("FEINT", Color(0.8, 0.8, 0.8))
	_reset_chain()
	action_id += 1
	_enter(S.GB_WINDUP, GB_WINDUP_TIME)
	return true


func _tech() -> bool:
	if state != S.GB_CAUGHT or not gb_techable:
		return false
	_popup("COUNTER GB!", Color(0.5, 1.0, 0.6))
	_enter(S.RECOVERY, TECHER_REC)
	if opponent.state == S.GB_HOLD:
		opponent._enter(S.RECOVERY, TECHED_REC)
	return true


func try_throw(dir: Vector2i) -> bool:
	if state != S.GB_HOLD or opponent.state != S.GUARD_BROKEN or dir == Vector2i.ZERO:
		return false
	if opponent.cell + dir == cell:
		return false
	var r := game.push(opponent, dir, THROW_TILES)
	if r["blocked"]:
		opponent._enter(S.GUARD_BROKEN, WALL_SPLAT_STUN)
		opponent._popup("WALL SPLAT!", Color(1.0, 0.6, 0.2))
	else:
		opponent._enter(S.GUARD_BROKEN, THROW_STUN)
		opponent._popup("THROWN", Color(0.8, 0.5, 1.0))
	_enter(S.RECOVERY, THROW_REC)
	return true


## True if the current dodge went toward the opponent.
func _dodged_forward() -> bool:
	if opponent == null or dodge_dir == Vector2i.ZERO:
		return false
	var to_opp := Vector2(opponent.cell - cell)
	return to_opp != Vector2.ZERO and Vector2(dodge_dir).dot(to_opp) > 0.0


func try_bash() -> bool:
	var feint := _can_feint()
	if state != S.IDLE and not feint:
		return false
	return _start_bash(feint)


func _start_bash(feint: bool) -> bool:
	var cost := BASH_COST + (FEINT_COST if feint else 0.0)
	if not _spend(cost):
		return false
	if feint:
		_popup("FEINT", Color(0.8, 0.8, 0.8))
	_reset_chain()
	action_id += 1
	_shout_time = SHOUT_TIME
	_enter(S.BASH_WINDUP, BASH_WINDUP_TIME)
	return true


# ============================================================================
# Resolution
# ============================================================================

func _resolve_attack() -> void:
	var o := opponent
	var heavy := attack_kind == "heavy"
	_slash_fx = 0.2
	_slash_side = attack_dir
	if o.is_dead() or not game.in_reach(cell, o.cell):
		_popup("MISS", Color(0.7, 0.7, 0.7))
		_reset_chain()
		_enter(S.RECOVERY, HEAVY_WHIFF_REC if heavy else LIGHT_WHIFF_REC)
		return
	if o.iframes > 0.0:
		o._popup("DODGED", Color(0.6, 0.9, 1.0))
		_reset_chain()
		_enter(S.RECOVERY, HEAVY_WHIFF_REC if heavy else LIGHT_WHIFF_REC)
		return
	var rec: float
	if o.can_block() and o.guard == mirror(attack_dir):
		o._enter(S.BLOCKSTUN, HEAVY_BLOCKSTUN if heavy else LIGHT_BLOCKSTUN)
		o._popup("BLOCKED", Color(0.75, 0.85, 1.0))
		rec = HEAVY_BLOCK_REC if heavy else LIGHT_BLOCK_REC
	else:
		var finisher := chain_idx == 2
		o.take_hit(attack_damage, heavy)
		o._popup(("FINISHER %d" if finisher else "%d") % int(attack_damage), Color(1.0, 0.35, 0.3))
		rec = HEAVY_HIT_REC if heavy else LIGHT_HIT_REC
	_enter(S.RECOVERY, rec)
	chain_timer = rec + CHAIN_WINDOW


func _resolve_guard_break() -> void:
	var o := opponent
	if o.is_dead() or not game.in_reach(cell, o.cell) or o.iframes > 0.0:
		_popup("MISS", Color(0.7, 0.7, 0.7))
		_enter(S.RECOVERY, GB_WHIFF_REC)
		return
	if o.state in [S.WINDUP, S.BASH_WINDUP, S.GB_WINDUP]:
		_popup("BOUNCED", Color(0.7, 0.7, 0.7))
		if o.state == S.GB_WINDUP:
			o._enter(S.RECOVERY, GB_BOUNCE_REC)
		_enter(S.RECOVERY, GB_BOUNCE_REC)
		return
	if o.state in [S.GUARD_BROKEN, S.GB_CAUGHT, S.GB_HOLD] \
			or (o.state == S.STAGGER and not o.stagger_from_parry):
		_popup("NO EFFECT", Color(0.7, 0.7, 0.7))
		_enter(S.RECOVERY, GB_WHIFF_REC)
		return
	o._reset_chain()
	o.gb_techable = o.state in [S.IDLE, S.BLOCKSTUN]
	if o.gb_techable:
		o._enter(S.GB_CAUGHT, TECH_WINDOW)
		o._popup("GRABBED", Color(0.8, 0.5, 1.0))
		_enter(S.GB_HOLD, TECH_WINDOW + GB_HOLD_TIME)
	else:
		o._enter(S.GUARD_BROKEN, GB_STUN)
		o._popup("GUARD BROKEN", Color(0.8, 0.5, 1.0))
		_enter(S.GB_HOLD, GB_HOLD_TIME)


func _resolve_bash() -> void:
	var o := opponent
	var d := o.cell - cell
	if Game.cheb(cell, o.cell) == 2:
		var step := Vector2i(signi(d.x), signi(d.y))
		if game.can_step(cell, step):
			cell += step   # lunge forward one tile
	if o.is_dead() or not game.in_reach(cell, o.cell):
		_popup("WHIFF", Color(0.7, 0.7, 0.7))
		_enter(S.RECOVERY, BASH_WHIFF_REC)
		return
	if o.iframes > 0.0:
		o._popup("DODGED", Color(0.6, 0.9, 1.0))
		_enter(S.RECOVERY, BASH_WHIFF_REC)
		return
	if o.state in [S.STAGGER, S.GUARD_BROKEN, S.GB_CAUGHT]:
		_popup("NO EFFECT", Color(0.7, 0.7, 0.7))
		_enter(S.RECOVERY, BASH_WHIFF_REC)
		return
	d = o.cell - cell
	var push_dir := Vector2i(signi(d.x), signi(d.y))
	var r := game.push(o, push_dir, 1)
	o._reset_chain()
	o._drain(BASH_STAMINA_DRAIN)
	o.stagger_from_parry = false
	if r["blocked"]:
		o._enter(S.STAGGER, BASH_WALL_STUN)
		o._popup("WALL SPLAT!", Color(1.0, 0.6, 0.2))
	else:
		o._enter(S.STAGGER, BASH_STAGGER)
		o._popup("BASHED", Color(1.0, 0.85, 0.3))
	_enter(S.RECOVERY, BASH_HIT_REC)


func take_hit(dmg: float, heavy: bool) -> void:
	hp = maxf(0.0, hp - dmg)
	_flash = 1.0
	_reset_chain()
	stagger_from_parry = false
	if hp <= 0.0:
		_enter(S.DEAD, 0.0)
		died.emit(self)
		return
	_enter(S.HITSTUN, HEAVY_HITSTUN if heavy else LIGHT_HITSTUN)


func _popup(text: String, color: Color) -> void:
	if game != null:
		game.popup(text, position + Vector2(0, -78), color)


func status_text() -> String:
	match state:
		S.STAGGER:
			return "STAGGERED"
		S.GUARD_BROKEN:
			return "GUARD BROKEN"
		S.GB_CAUGHT:
			return "GRABBED!"
		S.DEAD:
			return "DEFEATED"
		S.WINDUP:
			return ("HEAVY " if attack_kind == "heavy" else "LIGHT ") + dir_name(shown_side(attack_dir))
		S.GB_WINDUP:
			return "GUARD BREAK"
		S.BASH_WINDUP:
			return "BASH"
	return ""


# ============================================================================
# Drawing (top-down, procedural)
# ============================================================================

func _sword_angle() -> float:
	const IDLE_A := 0.2
	match state:
		S.WINDUP:
			var p := 1.0 - clampf(state_time / maxf(state_total, 0.001), 0.0, 1.0)
			return lerp_angle(IDLE_A, [-2.4, PI, 2.3][attack_dir], clampf(p * 2.5, 0.0, 1.0))
		S.GB_WINDUP, S.GB_HOLD, S.BASH_WINDUP:
			return 1.5
		S.DEAD:
			return 1.9
	if _slash_fx > 0.0:
		return [1.5, 0.0, -1.2][_slash_side]
	return IDLE_A


func _draw() -> void:
	var dead := state == S.DEAD
	var body := tabard_color.lerp(Color.WHITE, _flash)
	if dead:
		body = body.darkened(0.5)
	var steel := Color(0.72, 0.74, 0.78) if not dead else Color(0.4, 0.4, 0.42)

	# Shadow (screen space).
	draw_circle(Vector2(3, 5), 21, Color(0, 0, 0, 0.3))

	# Body in local space: +x = facing, -y = own left, +y = own right.
	var lunge := 0.0
	if state == S.BASH_WINDUP:
		lunge = -4.0 * (1.0 - state_time / maxf(state_total, 0.001))
	draw_set_transform(Vector2.ZERO, Vector2(facing).angle(), Vector2.ONE)

	if state == S.BASH_WINDUP:
		draw_circle(Vector2.ZERO, 27, Color(1.0, 0.85, 0.2, 0.35))
	if iframes > 0.0:
		draw_circle(Vector2.ZERO, 25, Color(0.6, 0.9, 1.0, 0.25))

	# Torso.
	draw_circle(Vector2(lunge, 0), 17, body)
	draw_arc(Vector2(lunge, 0), 17, 0, TAU, 24, body.darkened(0.4), 2.0)
	draw_line(Vector2(lunge - 9, 0), Vector2(lunge + 9, 0), trim_color, 3.0)

	# Steel pauldrons; the left one leads the shoulder bash.
	var bash_lead := 9.0 if state == S.BASH_WINDUP else 0.0
	draw_circle(Vector2(lunge + 2 + bash_lead, -13), 7, steel.darkened(0.1))
	draw_circle(Vector2(lunge + 2, 13), 7, steel.darkened(0.1))

	# Two-handed longsword: both gauntlets on the long grip.
	var grip := Vector2(11 + lunge, 3)
	var sa := _sword_angle()
	var fwd := Vector2.from_angle(sa)
	var side_v := fwd.orthogonal()
	var tip := grip + fwd * 42.0
	draw_line(grip - fwd * 13.0, grip, Color(0.35, 0.22, 0.12), 4.0)   # long grip
	draw_circle(grip - fwd * 14.0, 3.0, trim_color)                    # pommel
	draw_line(grip, tip, steel.lightened(0.15), 4.0)                    # blade
	draw_line(grip + side_v * 8.0, grip - side_v * 8.0, trim_color, 3.0) # crossguard
	var gauntlet := steel.darkened(0.25)
	draw_circle(grip - fwd * 3.0, 3.5, gauntlet)
	draw_circle(grip - fwd * 10.0, 3.5, gauntlet)
	draw_line(Vector2(lunge + 4, -9), grip - fwd * 10.0, body.darkened(0.2), 4.0)  # left arm
	draw_line(Vector2(lunge + 4, 9), grip - fwd * 3.0, body.darkened(0.2), 4.0)    # right arm

	# Helmet with visor slit.
	draw_circle(Vector2(lunge + 1, 0), 10, steel)
	draw_line(Vector2(lunge + 8, -5), Vector2(lunge + 8, 5), Color(0.1, 0.1, 0.12), 2.5)
	draw_line(Vector2(lunge - 6, 0), Vector2(lunge + 6, 0), steel.darkened(0.3), 1.5)

	# Slash arc after an attack resolves.
	if _slash_fx > 0.0:
		var a := _slash_fx / 0.2
		var col := Color(1, 0.95, 0.85, a)
		if _slash_side == G_TOP:
			draw_line(Vector2(14, 0), Vector2(44, 0), col, 4.0)   # overhead chop
		else:
			draw_arc(Vector2(4, 0), 38, -1.3, 1.3, 16, col, 3.0)  # horizontal sweep

	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	if not dead:
		_draw_guard_indicator(Vector2(0, -50))
	if _shout_time > 0.0 and not dead:
		_draw_shout()
	var st := status_text()
	if st != "":
		var font := ThemeDB.fallback_font
		draw_string_outline(font, Vector2(-70, 40), st, HORIZONTAL_ALIGNMENT_CENTER, 140, 11, 3, Color.BLACK)
		draw_string(font, Vector2(-70, 40), st, HORIZONTAL_ALIGNMENT_CENTER, 140, 11, Color(1, 0.9, 0.7))


func _tri(c: Vector2, side: int, scale_f: float) -> PackedVector2Array:
	match side:
		G_LEFT:
			return PackedVector2Array([c + Vector2(-20, 2) * scale_f, c + Vector2(-8, -6) * scale_f, c + Vector2(-8, 10) * scale_f])
		G_TOP:
			return PackedVector2Array([c + Vector2(0, -16) * scale_f, c + Vector2(-8, -5) * scale_f, c + Vector2(8, -5) * scale_f])
	return PackedVector2Array([c + Vector2(20, 2) * scale_f, c + Vector2(8, -6) * scale_f, c + Vector2(8, 10) * scale_f])


func _draw_guard_indicator(c: Vector2) -> void:
	var base := Color(0.85, 0.92, 1.0) if is_player else Color(1.0, 0.82, 0.78)
	var attacking := state == S.WINDUP
	var pulse := 0.5 + 0.5 * sin(Time.get_ticks_msec() / 60.0)
	if pulse_override >= 0.0:
		pulse = pulse_override
	draw_circle(c + Vector2(0, 1), 4, Color(0, 0, 0, 0.6))
	for side: int in [G_LEFT, G_TOP, G_RIGHT]:
		var own_side := side if is_player else mirror(side)  # convert shown side back to own frame
		var pts := _tri(c, side, 1.3)
		var col := Color(0.15, 0.15, 0.18, 0.75)
		if attacking and own_side == attack_dir:
			if attack_kind == "heavy":
				col = Color(1.0, 0.45, 0.1).lerp(Color(1, 0.1, 0.05), pulse)
				pts = _tri(c, side, 1.6)
			else:
				col = Color(1.0, 0.15, 0.1)
		elif not attacking and own_side == guard:
			col = base
		draw_colored_polygon(pts, col)
		var o := pts.duplicate()
		o.append(pts[0])
		draw_polyline(o, Color(0, 0, 0, 0.8), 1.5)
	if attacking:
		# Wind-up timer ring; turns gold once inside the parry window.
		var frac := clampf(state_time / maxf(state_total, 0.001), 0.0, 1.0)
		var ring := Color(1, 0.85, 0.2) if state_time <= PARRY_WINDOW else Color(1, 1, 1, 0.8)
		draw_arc(c + Vector2(0, -2), 32, -PI / 2, -PI / 2 + TAU * frac, 24, ring, 2.0)
	var font := ThemeDB.fallback_font
	if state == S.GB_WINDUP:
		draw_string_outline(font, c + Vector2(-30, -22), "GB", HORIZONTAL_ALIGNMENT_CENTER, 60, 14, 3, Color.BLACK)
		draw_string(font, c + Vector2(-30, -22), "GB", HORIZONTAL_ALIGNMENT_CENTER, 60, 14, Color(0.85, 0.55, 1.0))
	elif state == S.BASH_WINDUP:
		draw_string_outline(font, c + Vector2(-30, -22), "!", HORIZONTAL_ALIGNMENT_CENTER, 60, 18, 3, Color.BLACK)
		draw_string(font, c + Vector2(-30, -22), "!", HORIZONTAL_ALIGNMENT_CENTER, 60, 18, Color(1, 0.85, 0.2))


## Speech bubble beside the head while shoulder bashing.
func _draw_shout() -> void:
	if _bubble_style == null:
		_bubble_style = StyleBoxFlat.new()
		_bubble_style.bg_color = Color(1, 1, 0.95)
		_bubble_style.border_color = Color(0.1, 0.1, 0.1)
		_bubble_style.set_border_width_all(2)
		_bubble_style.set_corner_radius_all(8)
	var font := ThemeDB.fallback_font
	var size := 14
	var text_w := font.get_string_size(SHOUT_TEXT, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
	var box := Vector2(text_w + 16.0, 24.0)
	# Bubble to the right of the head, or to the left near the right wall.
	var on_left := position.x > 560.0
	var head := Vector2(-12 if on_left else 12, -18)
	var box_pos := Vector2(-box.x - 34.0 if on_left else 34.0, -42.0)
	var tail_base := box_pos + Vector2(box.x - 14.0 if on_left else 14.0, box.y - 2.0)
	draw_colored_polygon(PackedVector2Array([
		tail_base + Vector2(-6, 0), tail_base + Vector2(6, 0), head]), Color(0.1, 0.1, 0.1))
	draw_colored_polygon(PackedVector2Array([
		tail_base + Vector2(-4, -1), tail_base + Vector2(4, -1), head + (tail_base - head).normalized() * 3.0]),
		Color(1, 1, 0.95))
	_bubble_style.draw(get_canvas_item(), Rect2(box_pos, box))
	draw_string(font, box_pos + Vector2(8, 17), SHOUT_TEXT, HORIZONTAL_ALIGNMENT_LEFT, -1, size, Color(0.1, 0.05, 0.05))
