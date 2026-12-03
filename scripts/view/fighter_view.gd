class_name FighterView
extends Node2D
## Draws one knight (top-down, procedural) from its Fighter simulation state.

## Walking glides at the pace of the move cooldown (one tile per step), so a
## held direction reads as continuous motion. Bigger jumps (dodges, throws)
## catch up faster.
const CATCH_UP := 10.0
const SHOUT_TEXT := "Miserum!"
## Angle (in the knight's own frame: 0 = facing, -PI/2 = own left) of each
## guard side. The rival's attack telegraph uses the same angles, so a
## correct block is when your guard arc sits under the incoming arc.
const SIDE_ANGLE: Array[float] = [-PI / 2, 0.0, PI / 2]
const GUARD_R := 27.0
const TELEGRAPH_R := 34.0

var fighter: Fighter
var rival: FighterView
var tabard_color := Color(0.2, 0.38, 0.72)
var trim_color := Color(0.9, 0.8, 0.4)
## Show this knight's guard mirrored, i.e. as the side its attacks arrive on
## for the player watching (used for opponents of the local player).
var mirror_indicator := false
## Fixed value for the heavy-attack pulse (>= 0), so screenshots are reproducible.
static var pulse_override := -1.0

var _bubble_style: StyleBoxFlat
var _base := Vector2.ZERO        # smoothed cell position (without recoil)
var _kick := Vector2.ZERO        # recoil offset, decays to zero
var _ghosts: Array[Dictionary] = []   # dodge afterimages: pos, rot, age
var _ghost_timer := 0.0


func bind(f: Fighter) -> void:
	fighter = f
	snap()


func snap() -> void:
	_base = Game.cell_to_world(fighter.cell)
	_kick = Vector2.ZERO
	_ghosts.clear()
	position = _base


## Visual recoil (presentation only).
func kick(offset: Vector2) -> void:
	_kick += offset


func update_visual(delta: float) -> void:
	var target := Game.cell_to_world(fighter.cell)
	var walk_speed := float(Game.TILE) * Fighter.FPS / fighter.sim.t(Fighter.MOVE_CD) * 1.1
	var speed := maxf(walk_speed, _base.distance_to(target) * CATCH_UP)
	_base = _base.move_toward(target, speed * delta)
	_kick = _kick.lerp(Vector2.ZERO, minf(1.0, 14.0 * delta))
	position = _base + _kick
	# Afterimages while dodging.
	_ghost_timer -= delta
	if fighter.state == Fighter.S.DODGE and _ghost_timer <= 0.0:
		_ghost_timer = 0.035
		_ghosts.append({"pos": position, "rot": Vector2(fighter.facing).angle(), "age": 0.0})
	for g in _ghosts:
		g.age += delta
	_ghosts = _ghosts.filter(func(g: Dictionary) -> bool: return g.age < 0.25)
	queue_redraw()


func _stunned() -> bool:
	var st := fighter.state
	return st == Fighter.S.STAGGER or st == Fighter.S.GUARD_BROKEN or st == Fighter.S.GB_CAUGHT


func shown_side(d: int) -> int:
	return Fighter.mirror(d) if mirror_indicator else d


func status_text() -> String:
	var f := fighter
	match f.state:
		Fighter.S.STAGGER:
			return "STAGGERED"
		Fighter.S.GUARD_BROKEN:
			return "GUARD BROKEN"
		Fighter.S.GB_CAUGHT:
			return "GRABBED!"
		Fighter.S.DEAD:
			return "DEFEATED"
		Fighter.S.WINDUP:
			return ("HEAVY " if f.attack_kind == Fighter.KIND_HEAVY else "LIGHT ") \
				+ Fighter.dir_name(shown_side(f.attack_dir))
		Fighter.S.GB_WINDUP:
			return "GUARD BREAK"
		Fighter.S.BASH_WINDUP:
			return "BASH"
	return ""


func _progress() -> float:
	return 1.0 - clampf(float(fighter.state_time) / maxf(float(fighter.state_total), 1.0), 0.0, 1.0)


func _sword_angle() -> float:
	const IDLE_A := 0.2
	var f := fighter
	match f.state:
		Fighter.S.WINDUP:
			var wind: float = [-2.4, PI, 2.3][f.attack_dir]
			return lerp_angle(IDLE_A, wind, clampf(_progress() * 2.5, 0.0, 1.0))
		Fighter.S.GB_WINDUP, Fighter.S.GB_HOLD, Fighter.S.BASH_WINDUP:
			return 1.5
		Fighter.S.DEAD:
			return 1.9
	if f.slash_fx > 0:
		return [1.5, 0.0, -1.2][f.slash_side]
	return IDLE_A


func _draw() -> void:
	if fighter == null:
		return
	var f := fighter
	var dead := f.state == Fighter.S.DEAD
	var body := tabard_color.lerp(Color.WHITE, float(f.flash) / Fighter.FLASH_TIME)
	if dead:
		body = body.darkened(0.5)
	var steel := Color(0.72, 0.74, 0.78) if not dead else Color(0.4, 0.4, 0.42)

	var t := Time.get_ticks_msec() / 1000.0
	var face_a := Vector2(f.facing).angle()

	# Dodge afterimages (world positions, drawn relative to this node).
	for g in _ghosts:
		var k: float = 1.0 - g.age / 0.25
		draw_circle(g.pos - position, 17, Color(0.6, 0.9, 1.0, 0.35 * k))

	draw_circle(Vector2(3, 5), 21, Color(0, 0, 0, 0.3))   # shadow
	if not dead:
		_draw_state_ring(t)

	# Body in local space: +x = facing, -y = own left, +y = own right.
	var bashing := f.state == Fighter.S.BASH_WINDUP
	var lunge := -4.0 * _progress() if bashing else 0.0
	var wobble := sin(t * 14.0) * 0.18 if _stunned() else 0.0
	draw_set_transform(Vector2.ZERO, face_a + wobble, Vector2.ONE)
	if not dead:
		_draw_guard_arc()
	if bashing:
		draw_circle(Vector2.ZERO, 27, Color(1.0, 0.85, 0.2, 0.35))
	if f.iframes > 0:
		draw_circle(Vector2.ZERO, 25, Color(0.6, 0.9, 1.0, 0.25))

	# Torso.
	draw_circle(Vector2(lunge, 0), 17, body)
	draw_arc(Vector2(lunge, 0), 17, 0, TAU, 24, body.darkened(0.4), 2.0)
	draw_line(Vector2(lunge - 9, 0), Vector2(lunge + 9, 0), trim_color, 3.0)

	# Steel pauldrons; the left one leads the shoulder bash.
	var bash_lead := 9.0 if bashing else 0.0
	draw_circle(Vector2(lunge + 2 + bash_lead, -13), 7, steel.darkened(0.1))
	draw_circle(Vector2(lunge + 2, 13), 7, steel.darkened(0.1))

	# Two-handed longsword: both gauntlets on the long grip.
	var grip := Vector2(11 + lunge, 3)
	var fwd := Vector2.from_angle(_sword_angle())
	var side_v := fwd.orthogonal()
	var tip := grip + fwd * 42.0
	var blade := steel.lightened(0.15)
	if f.state == Fighter.S.WINDUP:
		# The blade heats up as the swing winds up; gold once it can be parried.
		var hot := Color(1, 0.85, 0.2) if f.state_time <= f.sim.t(Fighter.PARRY_WINDOW) \
			else (Color(1, 0.45, 0.1) if f.attack_kind == Fighter.KIND_HEAVY else Color(1, 0.2, 0.15))
		blade = blade.lerp(hot, 0.35 + 0.65 * _progress())
		draw_line(grip, tip, Color(hot, 0.3), 10.0)                     # glow
	draw_line(grip - fwd * 13.0, grip, Color(0.35, 0.22, 0.12), 4.0)    # long grip
	draw_circle(grip - fwd * 14.0, 3.0, trim_color)                     # pommel
	draw_line(grip, tip, blade, 4.0)                                     # blade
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

	# Slash trail after an attack resolves.
	if f.slash_fx > 0:
		var col := Color(1, 0.95, 0.85, float(f.slash_fx) / Fighter.SLASH_FX_TIME)
		if f.slash_side == Fighter.G_TOP:
			draw_line(Vector2(14, 0), Vector2(44, 0), col, 4.0)   # overhead chop
		else:
			draw_arc(Vector2(4, 0), 38, -1.3, 1.3, 16, col, 3.0)  # horizontal sweep

	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	if not dead:
		_draw_telegraph(face_a)
		if _stunned():
			_draw_stun_stars(t)
		_draw_guard_indicator(Vector2(0, -50))
	if f.shout_time > 0 and not dead:
		_draw_shout()
	var st := status_text()
	if st != "":
		var font := ThemeDB.fallback_font
		draw_string_outline(font, Vector2(-70, 40), st, HORIZONTAL_ALIGNMENT_CENTER, 140, 11, 3, Color.BLACK)
		draw_string(font, Vector2(-70, 40), st, HORIZONTAL_ALIGNMENT_CENTER, 140, 11, Color(1, 0.9, 0.7))


func _tri(c: Vector2, side: int, scale_f: float) -> PackedVector2Array:
	match side:
		Fighter.G_LEFT:
			return PackedVector2Array([c + Vector2(-20, 2) * scale_f, c + Vector2(-8, -6) * scale_f, c + Vector2(-8, 10) * scale_f])
		Fighter.G_TOP:
			return PackedVector2Array([c + Vector2(0, -16) * scale_f, c + Vector2(-8, -5) * scale_f, c + Vector2(8, -5) * scale_f])
	return PackedVector2Array([c + Vector2(20, 2) * scale_f, c + Vector2(8, -6) * scale_f, c + Vector2(8, 10) * scale_f])


func _draw_guard_indicator(c: Vector2) -> void:
	var f := fighter
	var base := tabard_color.lerp(Color.WHITE, 0.7)
	var attacking := f.state == Fighter.S.WINDUP
	var pulse := 0.5 + 0.5 * sin(Time.get_ticks_msec() / 60.0)
	if pulse_override >= 0.0:
		pulse = pulse_override
	draw_circle(c + Vector2(0, 1), 4, Color(0, 0, 0, 0.6))
	for side: int in [Fighter.G_LEFT, Fighter.G_TOP, Fighter.G_RIGHT]:
		var own_side := shown_side(side)   # mirror is its own inverse
		var pts := _tri(c, side, 1.3)
		var col := Color(0.15, 0.15, 0.18, 0.75)
		if attacking and own_side == f.attack_dir:
			if f.attack_kind == Fighter.KIND_HEAVY:
				col = Color(1.0, 0.45, 0.1).lerp(Color(1, 0.1, 0.05), pulse)
				pts = _tri(c, side, 1.6)
			else:
				col = Color(1.0, 0.15, 0.1)
		elif not attacking and own_side == f.guard:
			col = base
		draw_colored_polygon(pts, col)
		var o := pts.duplicate()
		o.append(pts[0])
		draw_polyline(o, Color(0, 0, 0, 0.8), 1.5)
	if attacking:
		# Wind-up timer ring; turns gold once inside the parry window.
		var frac := clampf(float(f.state_time) / maxf(float(f.state_total), 1.0), 0.0, 1.0)
		var ring := Color(1, 0.85, 0.2) if f.state_time <= f.sim.t(Fighter.PARRY_WINDOW) else Color(1, 1, 1, 0.8)
		draw_arc(c + Vector2(0, -2), 32, -PI / 2, -PI / 2 + TAU * frac, 24, ring, 2.0)
	var font := ThemeDB.fallback_font
	if f.state == Fighter.S.GB_WINDUP:
		draw_string_outline(font, c + Vector2(-30, -22), "GB", HORIZONTAL_ALIGNMENT_CENTER, 60, 14, 3, Color.BLACK)
		draw_string(font, c + Vector2(-30, -22), "GB", HORIZONTAL_ALIGNMENT_CENTER, 60, 14, Color(0.85, 0.55, 1.0))
	elif f.state == Fighter.S.BASH_WINDUP:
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
	var font_size := 14
	var text_w := font.get_string_size(SHOUT_TEXT, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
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
	draw_string(font, box_pos + Vector2(8, 17), SHOUT_TEXT, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, Color(0.1, 0.05, 0.05))


# ----------------------------------------------------------------------------
# Readability layers
# ----------------------------------------------------------------------------

## Ring on the floor: dashed grey while recovering (open to punishes), pulsing
## while stunned (free hits).
func _draw_state_ring(t: float) -> void:
	var f := fighter
	match f.state:
		Fighter.S.RECOVERY:
			for k in 10:
				var a := k * TAU / 10.0
				draw_arc(Vector2.ZERO, 24, a, a + TAU / 20.0, 4, Color(0.85, 0.85, 0.85, 0.55), 2.0)
		Fighter.S.STAGGER, Fighter.S.GUARD_BROKEN, Fighter.S.GB_CAUGHT:
			var c := Color(0.85, 0.55, 1.0) if f.state != Fighter.S.STAGGER else Color(1, 0.75, 0.25)
			c.a = 0.45 + 0.35 * sin(t * 10.0)
			draw_arc(Vector2.ZERO, 26, 0, TAU, 32, c, 3.0)


## This knight's own guard: a steel arc on the guarded side (drawn in the
## rotated body frame). Faint and thin when the knight cannot block.
func _draw_guard_arc() -> void:
	var f := fighter
	if f.state == Fighter.S.WINDUP:
		return   # the swing's own telegraph shows the side instead
	var a: float = SIDE_ANGLE[f.guard]
	var blocking := Fighter.can_block_in(f.state)
	var c := Color(0.85, 0.9, 1.0, 0.9) if blocking else Color(0.6, 0.6, 0.65, 0.35)
	if f.state == Fighter.S.BLOCKSTUN:
		c = Color(0.7, 0.9, 1.0)
	draw_arc(Vector2.ZERO, GUARD_R, a - 0.6, a + 0.6, 12, Color(0, 0, 0, 0.5 * c.a), 7.0 if blocking else 4.0)
	draw_arc(Vector2.ZERO, GUARD_R, a - 0.6, a + 0.6, 12, c, 4.0 if blocking else 2.0)


## Incoming-attack telegraph, drawn around the RIVAL on the side this knight's
## swing will land. It fills up over the wind-up and turns gold in the parry
## window. Guard breaks show a closing ring, bashes a charging arrow.
func _draw_telegraph(face_a: float) -> void:
	var f := fighter
	if rival == null:
		return
	var rel := rival.position - position
	var p := _progress()
	match f.state:
		Fighter.S.WINDUP:
			draw_set_transform(Vector2.ZERO, face_a, Vector2.ONE)
			var at := rel.rotated(-face_a)
			var a: float = PI if f.attack_dir == Fighter.G_TOP else SIDE_ANGLE[f.attack_dir]
			var heavy := f.attack_kind == Fighter.KIND_HEAVY
			var span := 0.85 if heavy else 0.7
			var parry := f.state_time <= f.sim.t(Fighter.PARRY_WINDOW)
			var col := Color(1, 0.85, 0.2) if parry else (Color(1, 0.45, 0.1) if heavy else Color(1, 0.2, 0.15))
			var w := 7.0 if heavy else 5.0
			draw_arc(at, TELEGRAPH_R, a - span, a + span, 16, Color(col, 0.25), w)          # track
			draw_arc(at, TELEGRAPH_R, a - span, a - span + 2.0 * span * p, 16, Color(0, 0, 0, 0.6), w + 3.0)
			draw_arc(at, TELEGRAPH_R, a - span, a - span + 2.0 * span * p, 16, col, w)     # fill
			if parry:
				draw_arc(at, TELEGRAPH_R + 7.0, a - span, a + span, 16, Color(1, 0.95, 0.6, 0.8), 2.0)
			draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
		Fighter.S.GB_WINDUP:
			draw_arc(rel, lerpf(48.0, 24.0, p), 0, TAU, 32, Color(0.85, 0.55, 1.0, 0.4 + 0.5 * p), 3.0)
		Fighter.S.BASH_WINDUP:
			var dir := rel.normalized()
			var side := dir.orthogonal()
			var tip := dir * lerpf(26.0, 46.0, p)
			draw_colored_polygon(PackedVector2Array([tip, tip - dir * 14.0 + side * 9.0, tip - dir * 14.0 - side * 9.0]),
				Color(1, 0.85, 0.25, 0.5 + 0.5 * p))


## Little stars circling the head while stunned.
func _draw_stun_stars(t: float) -> void:
	var col := Color(0.85, 0.55, 1.0) if fighter.state != Fighter.S.STAGGER else Color(1, 0.85, 0.3)
	for k in 3:
		var a := t * 5.0 + k * TAU / 3.0
		var c := Vector2(cos(a) * 16.0, -26.0 + sin(a) * 5.0)
		draw_circle(c, 3.5, Color.BLACK)
		draw_circle(c, 2.5, col)
