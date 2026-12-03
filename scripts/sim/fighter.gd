class_name Fighter
extends RefCounted
## Deterministic simulation of one longsword knight.
##
## Everything runs on integer frames at 60 Hz with integer values, so two
## machines given the same inputs produce bit-identical results (required for
## rollback netcode). Drawing lives in FighterView.
##
## Directions (guard / attack) are in the fighter's OWN frame of reference:
## an attack from the attacker's left arrives on the defender's right, so to
## block you hold mirror(attack_dir).

const G_LEFT := 0
const G_TOP := 1
const G_RIGHT := 2

const KIND_NONE := 0
const KIND_LIGHT := 1
const KIND_HEAVY := 2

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

# All durations are frames at 60 Hz.
const FPS := 60

## Game speed knob. Every combat and movement duration below is written as
## "base frames * TEMPO_PCT / 100". 100 = the original (fast) pace; higher is
## slower and easier to read. Change this one number to retune the whole game.
## (Both online players must run the same value.)
const TEMPO_PCT := 140

# --- General -----------------------------------------------------------------
const MAX_HP := 120
const STAMINA_SCALE := 10            # stamina is stored x10 (1000 = 100.0)
const MAX_STAMINA := 1000
const STAMINA_REGEN := 5             # per frame (30 per second)
const STAMINA_REGEN_DELAY := 42 * TEMPO_PCT / 100
const LOCK_RANGE := 5
const MOVE_CD := 12 * TEMPO_PCT / 100

# --- Light / heavy attacks -----------------------------------------------------
const LIGHT_WINDUP := 30 * TEMPO_PCT / 100
const HEAVY_WINDUP := 54 * TEMPO_PCT / 100
const CHAIN_WINDUP_PCT := 85         # chained attacks wind up faster
const CHAIN_WINDOW := 30 * TEMPO_PCT / 100
const LIGHT_DMG := 12
const HEAVY_DMG := 24
const LIGHT_FINISHER_DMG := 16       # 3rd attack of a chain
const HEAVY_FINISHER_DMG := 32
const LIGHT_COST := 80
const HEAVY_COST := 140
const LIGHT_HIT_REC := 15 * TEMPO_PCT / 100
const HEAVY_HIT_REC := 24 * TEMPO_PCT / 100
const LIGHT_BLOCK_REC := 21 * TEMPO_PCT / 100
const HEAVY_BLOCK_REC := 27 * TEMPO_PCT / 100
const LIGHT_WHIFF_REC := 27 * TEMPO_PCT / 100
const HEAVY_WHIFF_REC := 42 * TEMPO_PCT / 100
const LIGHT_HITSTUN := 21 * TEMPO_PCT / 100
const HEAVY_HITSTUN := 33 * TEMPO_PCT / 100
const LIGHT_BLOCKSTUN := 7 * TEMPO_PCT / 100
const HEAVY_BLOCKSTUN := 12 * TEMPO_PCT / 100

# --- Parry / feint -------------------------------------------------------------
const PARRY_WINDOW := 18 * TEMPO_PCT / 100   # final frames of an incoming wind-up that can be parried
const PARRY_REC := 9 * TEMPO_PCT / 100
const PARRIED_LIGHT_STAGGER := 48 * TEMPO_PCT / 100
const PARRIED_HEAVY_STAGGER := 60 * TEMPO_PCT / 100
const PARRIED_STAMINA_LOSS := 150
const FEINT_CUTOFF := PARRY_WINDOW   # heavies can only be feinted before this point
const FEINT_COST := 60
const FEINT_REC := 9 * TEMPO_PCT / 100

# --- Guard break -----------------------------------------------------------------
const GB_WINDUP_TIME := 18 * TEMPO_PCT / 100
const GB_COST := 120
const GB_WHIFF_REC := 36 * TEMPO_PCT / 100
const GB_BOUNCE_REC := 30 * TEMPO_PCT / 100
const TECH_WINDOW := 21 * TEMPO_PCT / 100
const TECHER_REC := 12 * TEMPO_PCT / 100
const TECHED_REC := 27 * TEMPO_PCT / 100
const GB_STUN := 66 * TEMPO_PCT / 100
const GB_HOLD_TIME := 66 * TEMPO_PCT / 100
const THROW_TILES := 2
const THROW_STUN := 54 * TEMPO_PCT / 100
const WALL_SPLAT_STUN := 96 * TEMPO_PCT / 100
const THROW_REC := 6 * TEMPO_PCT / 100

# --- Shoulder bash ---------------------------------------------------------------
const BASH_WINDUP_TIME := 24 * TEMPO_PCT / 100
const BASH_COST := 180
const BASH_STAGGER := 45 * TEMPO_PCT / 100
const BASH_WALL_STUN := 78 * TEMPO_PCT / 100
const BASH_STAMINA_DRAIN := 100
const BASH_HIT_REC := 9 * TEMPO_PCT / 100
const BASH_WHIFF_REC := 54 * TEMPO_PCT / 100

# --- Dodge -------------------------------------------------------------------------
const DODGE_TIME := 21 * TEMPO_PCT / 100
const IFRAME_TIME := 15 * TEMPO_PCT / 100
const DODGE_COST := 100

# --- Hitstop: the whole duel freezes for a few frames on impact so hits read ----
# (not scaled by TEMPO_PCT: these are about feel, not pacing)
const HITSTOP_LIGHT := 5
const HITSTOP_HEAVY := 8
const HITSTOP_FINISHER := 11
const HITSTOP_BLOCK := 3
const HITSTOP_PARRY := 12
const HITSTOP_GRAB := 5
const HITSTOP_BASH := 7
const HITSTOP_SPLAT := 11

# --- Cosmetic timers (part of the state so rollback replays them too) ---------------
const SHOUT_TIME := 54
const SLASH_FX_TIME := 12 * TEMPO_PCT / 100
const FLASH_TIME := 15
const NO_STAMINA_POPUP_CD := 36

# Effect tags carried by events; the presentation layer turns them into
# sparks, screen shake and so on (see Game.drain_events / Fx).
const FX_NONE := ""
const FX_HIT := "hit"
const FX_HEAVY_HIT := "heavy_hit"
const FX_BLOCK := "block"
const FX_PARRY := "parry"
const FX_GRAB := "grab"
const FX_TECH := "tech"
const FX_SPLAT := "splat"
const FX_BASH := "bash"
const FX_DODGED := "dodged"
const FX_MISS := "miss"

# Event colours.
const C_GREY := Color(0.7, 0.7, 0.7)
const C_BLOCK := Color(0.75, 0.85, 1.0)
const C_DAMAGE := Color(1.0, 0.35, 0.3)
const C_PARRY := Color(1.0, 0.95, 0.4)
const C_GRAB := Color(0.8, 0.5, 1.0)
const C_SPLAT := Color(1.0, 0.6, 0.2)
const C_BASH := Color(1.0, 0.85, 0.3)
const C_DODGE := Color(0.6, 0.9, 1.0)
const C_TECH := Color(0.5, 1.0, 0.6)
const C_FEINT := Color(0.8, 0.8, 0.8)

var sim: DuelSim
var index := 0
var opponent: Fighter

# ---- Saved state (see save_into / load_from) ----
var cell := Vector2i.ZERO
var facing := Vector2i.RIGHT
var guard := G_TOP
var state: int = S.IDLE
var state_time := 0
var state_total := 0
var attack_kind := KIND_NONE
var attack_dir := G_TOP
var attack_damage := 0
var chain_idx := 0             # 0 = opener, 1 = second, 2 = finisher
var chain_timer := 0
var action_id := 0             # increments each time a new offensive action starts
var hp := MAX_HP
var stamina := MAX_STAMINA
var stamina_delay := 0
var iframes := 0
var move_cd := 0
var gb_techable := false
var stagger_from_parry := false
var dodge_dir := Vector2i.ZERO
var shout_time := 0
var slash_fx := 0
var slash_side := G_TOP
var flash := 0
var no_stam_cd := 0
const SAVED_FIELDS := 30

# ---- Per-frame scratch (never needs saving: reset every frame) ----
var pre_state: int = S.IDLE
var pre_cell := Vector2i.ZERO
var resolving := false
var deferred_state := -1
var deferred_time := 0


static func mirror(d: int) -> int:
	return 2 - d


static func dir_name(d: int) -> String:
	match d:
		G_LEFT:
			return "LEFT"
		G_RIGHT:
			return "RIGHT"
	return "TOP"


# ============================================================================
# Save / load (rollback)
# ============================================================================

func save_into(out: PackedInt64Array) -> void:
	for v: int in [cell.x, cell.y, facing.x, facing.y, guard, state, state_time, state_total,
			attack_kind, attack_dir, attack_damage, chain_idx, chain_timer, action_id, hp,
			stamina, stamina_delay, iframes, move_cd, int(gb_techable), int(stagger_from_parry),
			dodge_dir.x, dodge_dir.y, shout_time, slash_fx, slash_side, flash, no_stam_cd,
			0, 0]:   # two spare slots keep SAVED_FIELDS stable if fields are added
		out.append(v)


func load_from(a: PackedInt64Array, i: int) -> int:
	cell = Vector2i(a[i], a[i + 1])
	facing = Vector2i(a[i + 2], a[i + 3])
	guard = a[i + 4]
	state = a[i + 5]
	state_time = a[i + 6]
	state_total = a[i + 7]
	attack_kind = a[i + 8]
	attack_dir = a[i + 9]
	attack_damage = a[i + 10]
	chain_idx = a[i + 11]
	chain_timer = a[i + 12]
	action_id = a[i + 13]
	hp = a[i + 14]
	stamina = a[i + 15]
	stamina_delay = a[i + 16]
	iframes = a[i + 17]
	move_cd = a[i + 18]
	gb_techable = a[i + 19] != 0
	stagger_from_parry = a[i + 20] != 0
	dodge_dir = Vector2i(a[i + 21], a[i + 22])
	shout_time = a[i + 23]
	slash_fx = a[i + 24]
	slash_side = a[i + 25]
	flash = a[i + 26]
	no_stam_cd = a[i + 27]
	return i + SAVED_FIELDS


## Restore everything for a new round and stand on `at`.
func reset_for_round(at: Vector2i) -> void:
	cell = at
	guard = G_TOP
	_enter(S.IDLE, 0)
	attack_kind = KIND_NONE
	attack_dir = G_TOP
	attack_damage = 0
	chain_idx = 0
	chain_timer = 0
	hp = MAX_HP
	stamina = MAX_STAMINA
	stamina_delay = 0
	iframes = 0
	move_cd = 0
	gb_techable = false
	stagger_from_parry = false
	dodge_dir = Vector2i.ZERO
	shout_time = 0
	slash_fx = 0
	flash = 0
	no_stam_cd = 0
	deferred_state = -1


# ============================================================================
# Per-frame update (called by DuelSim)
# ============================================================================

func tick_counters() -> void:
	shout_time = maxi(0, shout_time - 1)
	slash_fx = maxi(0, slash_fx - 1)
	flash = maxi(0, flash - 1)
	if state == S.DEAD:
		return
	move_cd = maxi(0, move_cd - 1)
	iframes = maxi(0, iframes - 1)
	chain_timer = maxi(0, chain_timer - 1)
	no_stam_cd = maxi(0, no_stam_cd - 1)
	if chain_timer == 0 and state == S.IDLE:
		chain_idx = 0
	if stamina_delay > 0:
		stamina_delay -= 1
	else:
		stamina = mini(MAX_STAMINA, stamina + STAMINA_REGEN)
	if not opponent.is_dead() and DuelSim.cheb(cell, opponent.cell) <= LOCK_RANGE \
			and opponent.cell != cell:
		var d := opponent.cell - cell
		facing = Vector2i(signi(d.x), signi(d.y))


func on_timeout() -> void:
	match state:
		S.WINDUP:
			_resolve_attack()
		S.GB_WINDUP:
			_resolve_guard_break()
		S.BASH_WINDUP:
			_resolve_bash()
		S.GB_CAUGHT:
			_enter(S.GUARD_BROKEN, GB_STUN)
			_event("GUARD BROKEN", C_GRAB, FX_GRAB, HITSTOP_GRAB)
		_:
			_enter(S.IDLE, 0)


## A state change caused by the OTHER fighter. If this fighter is resolving its
## own action this same frame, the change waits until that action resolves, so
## simultaneous hits trade instead of depending on processing order.
func impose(s: int, t: int) -> void:
	if resolving:
		if deferred_state != S.DEAD:
			deferred_state = s
			deferred_time = t
	else:
		_enter(s, t)


func apply_deferred() -> void:
	if deferred_state >= 0:
		_enter(deferred_state, deferred_time)
		_reset_chain()
		deferred_state = -1


func _enter(s: int, t: int) -> void:
	state = s
	state_time = t
	state_total = t


func is_dead() -> bool:
	return state == S.DEAD


func can_act() -> bool:
	return state == S.IDLE or (state == S.GB_HOLD and opponent.state == S.GUARD_BROKEN)


static func can_block_in(st: int) -> bool:
	return st == S.IDLE or st == S.BLOCKSTUN


## During resolution, decisions read the opponent as it was at the start of the
## resolution step (same result whichever fighter resolves first).
func _opp_state() -> int:
	return opponent.pre_state if sim.resolving else opponent.state


func _opp_cell() -> Vector2i:
	return opponent.pre_cell if sim.resolving else opponent.cell


func _my_cell() -> Vector2i:
	return pre_cell if sim.resolving else cell


## Report something that happened to THIS fighter. `fx` tells the presentation
## which effect to play; `stop` > 0 freezes the duel for that many frames.
func _event(text: String, color: Color, fx: String = FX_NONE, stop: int = 0) -> void:
	sim.emit_event(index, text, color, fx)
	if stop > 0:
		sim.add_hitstop(stop)


func _spend(cost: int) -> bool:
	if stamina < cost:
		if no_stam_cd == 0:
			_event("NO STAMINA", C_DODGE)
			no_stam_cd = NO_STAMINA_POPUP_CD
		return false
	stamina -= cost
	stamina_delay = STAMINA_REGEN_DELAY
	return true


func _drain(amount: int) -> void:
	stamina = maxi(0, stamina - amount)
	stamina_delay = STAMINA_REGEN_DELAY


func _reset_chain() -> void:
	chain_idx = 0
	chain_timer = 0


# ============================================================================
# Commands (return true if accepted)
# ============================================================================

func set_guard(d: int) -> void:
	if d < G_LEFT or d > G_RIGHT:
		return
	if state == S.WINDUP or state == S.BASH_WINDUP or state == S.GB_WINDUP or state == S.DEAD:
		return
	guard = d


func try_move(dir: Vector2i) -> bool:
	if state != S.IDLE or move_cd > 0 or dir == Vector2i.ZERO:
		return false
	var options: Array[Vector2i] = [dir]
	if dir.x != 0 and dir.y != 0:
		options.append(Vector2i(dir.x, 0))
		options.append(Vector2i(0, dir.y))
	for o in options:
		if sim.can_step(cell, o):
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
	if sim.can_step(cell, dir):
		cell += dir
	iframes = IFRAME_TIME
	move_cd = 0
	_enter(S.DODGE, DODGE_TIME)
	return true


func try_light() -> bool:
	return _start_attack(KIND_LIGHT)


func try_heavy() -> bool:
	if state == S.DODGE and _dodged_forward():
		return _start_bash(false)   # forward dodge + heavy = shoulder bash
	if not can_act():
		return false
	if _try_parry():
		return true
	return _start_attack(KIND_HEAVY)


func _start_attack(kind: int) -> bool:
	if not can_act():
		return false
	if not _spend(LIGHT_COST if kind == KIND_LIGHT else HEAVY_COST):
		return false
	chain_idx = mini(chain_idx + 1, 2) if chain_timer > 0 else 0
	chain_timer = 0
	attack_kind = kind
	attack_dir = guard
	var t := LIGHT_WINDUP if kind == KIND_LIGHT else HEAVY_WINDUP
	if chain_idx > 0:
		t = (t * CHAIN_WINDUP_PCT + 50) / 100
	if chain_idx == 2:
		attack_damage = LIGHT_FINISHER_DMG if kind == KIND_LIGHT else HEAVY_FINISHER_DMG
	else:
		attack_damage = LIGHT_DMG if kind == KIND_LIGHT else HEAVY_DMG
	action_id += 1
	_enter(S.WINDUP, t)
	return true


func _can_feint() -> bool:
	return state == S.WINDUP and attack_kind == KIND_HEAVY and state_time > FEINT_CUTOFF


func try_feint() -> bool:
	if not _can_feint() or not _spend(FEINT_COST):
		return false
	_reset_chain()
	_event("FEINT", C_FEINT)
	_enter(S.RECOVERY, FEINT_REC)
	return true


func _try_parry() -> bool:
	var o := opponent
	if o.state != S.WINDUP or o.state_time > PARRY_WINDOW:
		return false
	if not sim.in_reach(cell, o.cell) or guard != mirror(o.attack_dir):
		return false
	action_id += 1
	_reset_chain()
	o._get_parried()
	_event("PARRY!", C_PARRY, FX_PARRY, HITSTOP_PARRY)
	_enter(S.RECOVERY, PARRY_REC)
	return true


func _get_parried() -> void:
	var heavy := attack_kind == KIND_HEAVY
	_reset_chain()
	_drain(PARRIED_STAMINA_LOSS)
	stagger_from_parry = true
	impose(S.STAGGER, PARRIED_HEAVY_STAGGER if heavy else PARRIED_LIGHT_STAGGER)


func try_guard_break() -> bool:
	if state == S.GB_CAUGHT:
		return _tech()
	var feint := _can_feint()
	if state != S.IDLE and not feint:
		return false
	if not _spend(GB_COST + (FEINT_COST if feint else 0)):
		return false
	if feint:
		_event("FEINT", C_FEINT)
	_reset_chain()
	action_id += 1
	_enter(S.GB_WINDUP, GB_WINDUP_TIME)
	return true


func _tech() -> bool:
	if state != S.GB_CAUGHT or not gb_techable:
		return false
	_event("COUNTER GB!", C_TECH, FX_TECH, HITSTOP_BLOCK)
	_enter(S.RECOVERY, TECHER_REC)
	if opponent.state == S.GB_HOLD:
		opponent.impose(S.RECOVERY, TECHED_REC)
	return true


func try_throw(dir: Vector2i) -> bool:
	if state != S.GB_HOLD or opponent.state != S.GUARD_BROKEN or dir == Vector2i.ZERO:
		return false
	if opponent.cell + dir == cell:
		return false
	var blocked := sim.push(opponent, dir, THROW_TILES)
	if blocked:
		opponent.impose(S.GUARD_BROKEN, WALL_SPLAT_STUN)
		opponent._event("WALL SPLAT!", C_SPLAT, FX_SPLAT, HITSTOP_SPLAT)
	else:
		opponent.impose(S.GUARD_BROKEN, THROW_STUN)
		opponent._event("THROWN", C_GRAB, FX_GRAB, HITSTOP_GRAB)
	_enter(S.RECOVERY, THROW_REC)
	return true


func try_bash() -> bool:
	var feint := _can_feint()
	if state != S.IDLE and not feint:
		return false
	return _start_bash(feint)


## True if the current dodge went toward the opponent.
func _dodged_forward() -> bool:
	if dodge_dir == Vector2i.ZERO:
		return false
	var to_opp := opponent.cell - cell
	return to_opp != Vector2i.ZERO and dodge_dir.x * to_opp.x + dodge_dir.y * to_opp.y > 0


func _start_bash(feint: bool) -> bool:
	if not _spend(BASH_COST + (FEINT_COST if feint else 0)):
		return false
	if feint:
		_event("FEINT", C_FEINT)
	_reset_chain()
	action_id += 1
	shout_time = SHOUT_TIME
	_enter(S.BASH_WINDUP, BASH_WINDUP_TIME)
	return true


func clear_shout() -> void:
	shout_time = 0


# ============================================================================
# Resolution (only called from DuelSim's resolution step)
# ============================================================================

func _resolve_attack() -> void:
	var o := opponent
	var heavy := attack_kind == KIND_HEAVY
	slash_fx = SLASH_FX_TIME
	slash_side = attack_dir
	var ost := _opp_state()
	if ost == S.DEAD or not sim.in_reach(_my_cell(), _opp_cell()):
		_event("MISS", C_GREY, FX_MISS)
		_reset_chain()
		_enter(S.RECOVERY, HEAVY_WHIFF_REC if heavy else LIGHT_WHIFF_REC)
		return
	if o.iframes > 0:
		o._event("DODGED", C_DODGE, FX_DODGED)
		_reset_chain()
		_enter(S.RECOVERY, HEAVY_WHIFF_REC if heavy else LIGHT_WHIFF_REC)
		return
	var rec: int
	if can_block_in(ost) and o.guard == mirror(attack_dir):
		o.impose(S.BLOCKSTUN, HEAVY_BLOCKSTUN if heavy else LIGHT_BLOCKSTUN)
		o._event("BLOCKED", C_BLOCK, FX_BLOCK, HITSTOP_BLOCK)
		rec = HEAVY_BLOCK_REC if heavy else LIGHT_BLOCK_REC
	else:
		var finisher := chain_idx == 2
		o.take_hit(attack_damage, heavy)
		o._event(("FINISHER %d" if finisher else "%d") % attack_damage, C_DAMAGE,
			FX_HEAVY_HIT if heavy or finisher else FX_HIT,
			HITSTOP_FINISHER if finisher else (HITSTOP_HEAVY if heavy else HITSTOP_LIGHT))
		rec = HEAVY_HIT_REC if heavy else LIGHT_HIT_REC
	_enter(S.RECOVERY, rec)
	chain_timer = rec + CHAIN_WINDOW


func _resolve_guard_break() -> void:
	var o := opponent
	var ost := _opp_state()
	if ost == S.DEAD or not sim.in_reach(_my_cell(), _opp_cell()) or o.iframes > 0:
		_event("MISS", C_GREY, FX_MISS)
		_enter(S.RECOVERY, GB_WHIFF_REC)
		return
	if ost == S.WINDUP or ost == S.BASH_WINDUP or ost == S.GB_WINDUP:
		_event("BOUNCED", C_GREY, FX_BLOCK, HITSTOP_BLOCK)
		if ost == S.GB_WINDUP:
			o.impose(S.RECOVERY, GB_BOUNCE_REC)
		_enter(S.RECOVERY, GB_BOUNCE_REC)
		return
	if ost == S.GUARD_BROKEN or ost == S.GB_CAUGHT or ost == S.GB_HOLD \
			or (ost == S.STAGGER and not o.stagger_from_parry):
		_event("NO EFFECT", C_GREY, FX_MISS)
		_enter(S.RECOVERY, GB_WHIFF_REC)
		return
	o._reset_chain()
	o.gb_techable = can_block_in(ost)
	if o.gb_techable:
		o.impose(S.GB_CAUGHT, TECH_WINDOW)
		o._event("GRABBED", C_GRAB, FX_GRAB, HITSTOP_GRAB)
		_enter(S.GB_HOLD, TECH_WINDOW + GB_HOLD_TIME)
	else:
		o.impose(S.GUARD_BROKEN, GB_STUN)
		o._event("GUARD BROKEN", C_GRAB, FX_GRAB, HITSTOP_GRAB)
		_enter(S.GB_HOLD, GB_HOLD_TIME)


func _resolve_bash() -> void:
	var o := opponent
	var ost := _opp_state()
	var start := _my_cell()
	var target := _opp_cell()
	# Lunge one tile if the target is two tiles away.
	var reach_from := start
	if DuelSim.cheb(start, target) == 2:
		var d := target - start
		var step := Vector2i(signi(d.x), signi(d.y))
		if sim.can_step(start, step):
			reach_from = start + step
	if ost == S.DEAD or not sim.in_reach(reach_from, target):
		_event("WHIFF", C_GREY, FX_MISS)
		_enter(S.RECOVERY, BASH_WHIFF_REC)
		return
	if cell == start and reach_from != start and sim.is_free(reach_from):
		cell = reach_from
	if o.iframes > 0:
		o._event("DODGED", C_DODGE, FX_DODGED)
		_enter(S.RECOVERY, BASH_WHIFF_REC)
		return
	if ost == S.STAGGER or ost == S.GUARD_BROKEN or ost == S.GB_CAUGHT:
		_event("NO EFFECT", C_GREY, FX_MISS)
		_enter(S.RECOVERY, BASH_WHIFF_REC)
		return
	var pd := target - reach_from
	var blocked := sim.push(o, Vector2i(signi(pd.x), signi(pd.y)), 1)
	o._reset_chain()
	o._drain(BASH_STAMINA_DRAIN)
	o.stagger_from_parry = false
	if blocked:
		o.impose(S.STAGGER, BASH_WALL_STUN)
		o._event("WALL SPLAT!", C_SPLAT, FX_SPLAT, HITSTOP_SPLAT)
	else:
		o.impose(S.STAGGER, BASH_STAGGER)
		o._event("BASHED", C_BASH, FX_BASH, HITSTOP_BASH)
	_enter(S.RECOVERY, BASH_HIT_REC)


func take_hit(dmg: int, heavy: bool) -> void:
	hp = maxi(0, hp - dmg)
	flash = FLASH_TIME
	_reset_chain()
	stagger_from_parry = false
	if hp == 0:
		impose(S.DEAD, 0)
	else:
		impose(S.HITSTUN, HEAVY_HITSTUN if heavy else LIGHT_HITSTUN)
