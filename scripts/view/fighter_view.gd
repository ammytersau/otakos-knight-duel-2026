class_name FighterView
extends Node2D
## Draws one knight (top-down, procedural) from its Fighter simulation state.

const VISUAL_SPEED := 600.0
const SHOUT_TEXT := "Miserum!"

var fighter: Fighter
var tabard_color := Color(0.2, 0.38, 0.72)
var trim_color := Color(0.9, 0.8, 0.4)
## Show this knight's guard mirrored, i.e. as the side its attacks arrive on
## for the player watching (used for opponents of the local player).
var mirror_indicator := false
## Fixed value for the heavy-attack pulse (>= 0), so screenshots are reproducible.
static var pulse_override := -1.0

var _bubble_style: StyleBoxFlat


func bind(f: Fighter) -> void:
	fighter = f
	position = Game.cell_to_world(f.cell)


func snap() -> void:
	position = Game.cell_to_world(fighter.cell)


func update_visual(delta: float) -> void:
	position = position.move_toward(Game.cell_to_world(fighter.cell), VISUAL_SPEED * delta)
	queue_redraw()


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

	draw_circle(Vector2(3, 5), 21, Color(0, 0, 0, 0.3))   # shadow

	# Body in local space: +x = facing, -y = own left, +y = own right.
	var bashing := f.state == Fighter.S.BASH_WINDUP
	var lunge := -4.0 * _progress() if bashing else 0.0
	draw_set_transform(Vector2.ZERO, Vector2(f.facing).angle(), Vector2.ONE)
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
	draw_line(grip - fwd * 13.0, grip, Color(0.35, 0.22, 0.12), 4.0)    # long grip
	draw_circle(grip - fwd * 14.0, 3.0, trim_color)                     # pommel
	draw_line(grip, tip, steel.lightened(0.15), 4.0)                     # blade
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
		var ring := Color(1, 0.85, 0.2) if f.state_time <= Fighter.PARRY_WINDOW else Color(1, 1, 1, 0.8)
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
