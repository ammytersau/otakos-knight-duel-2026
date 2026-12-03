class_name FloatText
extends Node2D
## Short-lived combat text that pops in, drifts up and fades.

const LIFE := 1.1
const POP_TIME := 0.12

var text := ""
var color := Color.WHITE
var big := false   ## impacts (hits, blocks, parries...) use larger text
var _age := 0.0


func _process(delta: float) -> void:
	_age += delta
	position.y -= 28.0 * delta
	modulate.a = clampf(1.0 - (_age / LIFE) ** 3, 0.0, 1.0)
	if _age >= LIFE:
		queue_free()
	queue_redraw()


func _draw() -> void:
	var font := ThemeDB.fallback_font
	var size := 22 if big else 15
	# Pop: starts larger and settles to normal size.
	var pop := 1.0 + 0.6 * clampf(1.0 - _age / POP_TIME, 0.0, 1.0) if big else 1.0
	draw_set_transform(Vector2.ZERO, 0.0, Vector2(pop, pop))
	draw_string_outline(font, Vector2(-120, 0), text, HORIZONTAL_ALIGNMENT_CENTER, 240, size, 5, Color.BLACK)
	draw_string(font, Vector2(-120, 0), text, HORIZONTAL_ALIGNMENT_CENTER, 240, size, color)
