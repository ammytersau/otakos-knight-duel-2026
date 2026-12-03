class_name Fx
extends Node2D
## Short-lived impact effects drawn in code: spark bursts, expanding rings and
## a full-arena colour flash. Presentation only (real time, may use
## randomness); the simulation never reads any of this.
##
## Game.drain_events() calls play() with the effect tag a simulation event
## carries (Fighter.FX_*).

const ARENA := Rect2(0, 0, 768, 512)

var _sparks: Array[Dictionary] = []   # pos, vel, life, max_life, color, width
var _rings: Array[Dictionary] = []    # pos, r0, r1, life, max_life, color, width
var _flash_color := Color(1, 1, 1, 0)
var _flash_life := 0.0
var _flash_max := 1.0


## Play the effect for `tag`. `at` is the fighter the event happened to,
## `toward` the unit vector from it toward its rival.
## Returns how hard the screen should shake (pixels).
func play(tag: String, at: Vector2, toward: Vector2) -> float:
	var impact := at + toward * 22.0
	match tag:
		Fighter.FX_HIT:
			burst(impact, toward * -1.0, Color(1, 0.35, 0.25), 12, 260.0, 3.0)
			burst(impact, toward * -1.0, Color(1, 0.95, 0.85), 6, 180.0, 2.0)
			ring(impact, 6.0, 30.0, 0.18, Color(1, 0.5, 0.4), 3.0)
			return 4.0
		Fighter.FX_HEAVY_HIT:
			burst(impact, toward * -1.0, Color(1, 0.3, 0.15), 22, 360.0, 4.0)
			burst(impact, toward * -1.0, Color(1, 0.95, 0.8), 10, 240.0, 2.5)
			ring(impact, 8.0, 48.0, 0.25, Color(1, 0.45, 0.2), 4.0)
			flash(Color(1, 0.3, 0.2, 0.18), 0.12)
			return 9.0
		Fighter.FX_BLOCK:
			var guard_pt := at + toward * 28.0
			burst(guard_pt, toward, Color(0.75, 0.9, 1.0), 10, 220.0, 2.5)
			ring(guard_pt, 4.0, 22.0, 0.15, Color(0.7, 0.85, 1.0), 3.0)
			return 2.5
		Fighter.FX_PARRY:
			var mid := at + toward * 32.0
			burst(mid, Vector2.ZERO, Color(1, 0.9, 0.3), 26, 320.0, 3.5)
			ring(mid, 10.0, 70.0, 0.35, Color(1, 0.9, 0.35), 5.0)
			ring(mid, 4.0, 40.0, 0.25, Color(1, 1, 0.85), 3.0)
			flash(Color(1, 0.9, 0.4, 0.22), 0.18)
			return 7.0
		Fighter.FX_GRAB:
			ring(at, 34.0, 12.0, 0.25, Color(0.8, 0.5, 1.0), 4.0)
			burst(at, Vector2.ZERO, Color(0.85, 0.6, 1.0), 8, 140.0, 2.5)
			return 3.0
		Fighter.FX_TECH:
			ring(at, 8.0, 44.0, 0.25, Color(0.5, 1.0, 0.6), 4.0)
			burst(at + toward * 20.0, Vector2.ZERO, Color(0.6, 1.0, 0.7), 12, 220.0, 2.5)
			return 4.0
		Fighter.FX_SPLAT:
			var wall_pt := at - toward * 30.0
			burst(wall_pt, -toward, Color(1, 0.6, 0.2), 24, 300.0, 4.0)
			burst(wall_pt, -toward, Color(0.75, 0.7, 0.6), 14, 160.0, 5.0)   # dust
			ring(wall_pt, 10.0, 60.0, 0.3, Color(1, 0.6, 0.2), 5.0)
			flash(Color(1, 0.55, 0.2, 0.2), 0.15)
			return 12.0
		Fighter.FX_BASH:
			burst(impact, -toward, Color(1, 0.85, 0.3), 16, 260.0, 3.5)
			ring(impact, 8.0, 46.0, 0.25, Color(1, 0.85, 0.3), 4.0)
			return 7.0
		Fighter.FX_DODGED:
			ring(at, 20.0, 40.0, 0.25, Color(0.6, 0.9, 1.0, 0.8), 2.0)
			return 0.0
		Fighter.FX_MISS:
			burst(at + toward * 40.0, toward, Color(0.8, 0.8, 0.8, 0.7), 5, 120.0, 2.0)
			return 0.0
	return 0.0


## Sparks flying out from `pos`, biased along `dir` (ZERO = all around).
func burst(pos: Vector2, dir: Vector2, color: Color, count: int, speed: float, width: float) -> void:
	for i in count:
		var a: float
		if dir == Vector2.ZERO:
			a = randf() * TAU
		else:
			a = dir.angle() + randf_range(-1.1, 1.1)
		var life := randf_range(0.18, 0.38)
		_sparks.append({
			"pos": pos, "vel": Vector2.from_angle(a) * speed * randf_range(0.4, 1.0),
			"life": life, "max_life": life, "color": color, "width": width,
		})


func ring(pos: Vector2, r0: float, r1: float, life: float, color: Color, width: float) -> void:
	_rings.append({"pos": pos, "r0": r0, "r1": r1, "life": life, "max_life": life,
		"color": color, "width": width})


func flash(color: Color, life: float) -> void:
	_flash_color = color
	_flash_life = life
	_flash_max = life


func clear() -> void:
	_sparks.clear()
	_rings.clear()
	_flash_life = 0.0
	queue_redraw()


func _process(delta: float) -> void:
	if _sparks.is_empty() and _rings.is_empty() and _flash_life <= 0.0:
		return
	for s in _sparks:
		s.life -= delta
		s.pos += s.vel * delta
		s.vel *= 0.9   # drag
	_sparks = _sparks.filter(func(s: Dictionary) -> bool: return s.life > 0.0)
	for r in _rings:
		r.life -= delta
	_rings = _rings.filter(func(r: Dictionary) -> bool: return r.life > 0.0)
	_flash_life = maxf(0.0, _flash_life - delta)
	queue_redraw()


func _draw() -> void:
	if _flash_life > 0.0:
		var c := _flash_color
		c.a *= _flash_life / _flash_max
		draw_rect(ARENA, c)
	for r in _rings:
		var t: float = 1.0 - r.life / r.max_life
		var c: Color = r.color
		c.a *= 1.0 - t
		draw_arc(r.pos, lerpf(r.r0, r.r1, ease(t, 0.4)), 0.0, TAU, 32, c, r.width)
	for s in _sparks:
		var k: float = s.life / s.max_life
		var c: Color = s.color
		c.a *= k
		var tail: Vector2 = s.vel * 0.035
		draw_line(s.pos - tail, s.pos, c, s.width * (0.5 + 0.5 * k))
