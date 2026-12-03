class_name FloatText
extends Node2D
## Short-lived combat text that drifts up and fades.

const LIFE := 0.9

var text := ""
var color := Color.WHITE
var _age := 0.0


func _process(delta: float) -> void:
	_age += delta
	position.y -= 32.0 * delta
	modulate.a = clampf(1.0 - (_age / LIFE) ** 2, 0.0, 1.0)
	if _age >= LIFE:
		queue_free()
	queue_redraw()


func _draw() -> void:
	var font := ThemeDB.fallback_font
	draw_string_outline(font, Vector2(-100, 0), text, HORIZONTAL_ALIGNMENT_CENTER, 200, 15, 4, Color.BLACK)
	draw_string(font, Vector2(-100, 0), text, HORIZONTAL_ALIGNMENT_CENTER, 200, 15, color)
