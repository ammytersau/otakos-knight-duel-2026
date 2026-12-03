class_name Hud
extends Node2D
## Bottom panel: health, stamina, mode and controls. Also the result overlay.

const PANEL_Y := 512.0
const W := 768.0

var game: Game


func _draw() -> void:
	if game == null or game.player == null:
		return
	var font := ThemeDB.fallback_font
	draw_rect(Rect2(0, PANEL_Y, W, 640 - PANEL_Y), Color(0.08, 0.08, 0.1))
	draw_line(Vector2(0, PANEL_Y), Vector2(W, PANEL_Y), Color(0.5, 0.45, 0.3), 2.0)

	_fighter_block(game.player, 16.0, font)
	_fighter_block(game.enemy, W - 16.0 - 240.0, font)

	var score := "%d  -  %d" % [game.score_player, game.score_enemy]
	draw_string(font, Vector2(0, PANEL_Y + 26), score, HORIZONTAL_ALIGNMENT_CENTER, W, 20, Color(1, 0.9, 0.6))
	var mode := "TRAINING" if game.training else "DUEL"
	draw_string(font, Vector2(0, PANEL_Y + 42), "First to %d  -  %s" % [game.first_to, mode], HORIZONTAL_ALIGNMENT_CENTER, W, 11, Color(0.85, 0.8, 0.65))
	var hint := "Back: training   Start: match setup" if game.using_pad else "T: training   R: match setup"
	draw_string(font, Vector2(0, PANEL_Y + 56), hint, HORIZONTAL_ALIGNMENT_CENTER, W, 10, Color(0.55, 0.55, 0.6))

	var lines := [
		"Move WASD   Dodge Shift+dir   Guard J / I / L (or arrows)   Light U / LMB   Heavy O / RMB",
		"Guard Break Space (press when grabbed to counter)   Bash E or forward dodge + Heavy   Feint Q",
		"Block: match your guard to the red side above the rival.  Parry: Heavy into it while its ring is gold.",
	]
	if game.using_pad:
		lines = [
			"Move L-stick   Guard R-stick   Light RB   Heavy RT   Guard Break X   Dodge A + L-stick   Feint B",
			"Shoulder Bash: dodge toward the rival + RT   Counter GB: X when grabbed   Throw: L-stick after a GB",
			"Block: match your guard to the red side above the rival.  Parry: Heavy into it while its ring is gold.",
		]
	for i in lines.size():
		draw_string(font, Vector2(0, PANEL_Y + 90 + i * 15), lines[i], HORIZONTAL_ALIGNMENT_CENTER, W, 12, Color(0.8, 0.8, 0.85))

	match game.phase:
		Game.Phase.MENU:
			_draw_menu(font)
		Game.Phase.ROUND_INTRO:
			_banner(font, "ROUND %d" % game.round_num, Color(1, 0.9, 0.6),
				"FIGHT!" if game.phase_time < 0.6 else "First to %d" % game.first_to)
		Game.Phase.ROUND_OVER:
			var t := game.round_result_text()
			var col := Color(1, 0.85, 0.3) if t == "ROUND TO YOU" else (Color(1, 0.3, 0.25) if t == "ROUND TO RIVAL" else Color.WHITE)
			_banner(font, t, col, "")
		Game.Phase.MATCH_OVER:
			draw_rect(Rect2(0, 0, W, PANEL_Y), Color(0, 0, 0, 0.5))
			var won := game.match_won()
			_banner(font, "VICTORY" if won else "DEFEAT",
				Color(1, 0.85, 0.3) if won else Color(1, 0.3, 0.25),
				"%d - %d" % [game.score_player, game.score_enemy])
			var again := "A: rematch    B: match setup" if game.using_pad else "Enter: rematch    R: match setup"
			draw_string(font, Vector2(0, 330), again, HORIZONTAL_ALIGNMENT_CENTER, W, 16, Color(0.85, 0.85, 0.9))


func _banner(font: Font, title: String, col: Color, sub: String) -> void:
	if title == "":
		return
	draw_string_outline(font, Vector2(0, 240), title, HORIZONTAL_ALIGNMENT_CENTER, W, 52, 8, Color.BLACK)
	draw_string(font, Vector2(0, 240), title, HORIZONTAL_ALIGNMENT_CENTER, W, 52, col)
	if sub != "":
		draw_string_outline(font, Vector2(0, 285), sub, HORIZONTAL_ALIGNMENT_CENTER, W, 24, 6, Color.BLACK)
		draw_string(font, Vector2(0, 285), sub, HORIZONTAL_ALIGNMENT_CENTER, W, 24, Color.WHITE)


func _draw_menu(font: Font) -> void:
	draw_rect(Rect2(0, 0, W, PANEL_Y), Color(0, 0, 0, 0.55))
	var box := Rect2(184, 96, 400, 300)
	draw_rect(box, Color(0.1, 0.1, 0.13, 0.95))
	draw_rect(box, Color(0.6, 0.52, 0.3), false, 2.0)
	draw_string(font, Vector2(box.position.x, 146), "MATCH SETUP", HORIZONTAL_ALIGNMENT_CENTER, box.size.x, 30, Color(1, 0.9, 0.6))
	draw_string(font, Vector2(box.position.x, 196), "FIRST TO", HORIZONTAL_ALIGNMENT_CENTER, box.size.x, 18, Color(0.8, 0.8, 0.85))
	draw_string(font, Vector2(box.position.x, 262), "<   %d   >" % game.first_to, HORIZONTAL_ALIGNMENT_CENTER, box.size.x, 54, Color.WHITE)
	var wins := "round win" if game.first_to == 1 else "round wins"
	draw_string(font, Vector2(box.position.x, 290), "%d %s takes the match" % [game.first_to, wins], HORIZONTAL_ALIGNMENT_CENTER, box.size.x, 14, Color(0.7, 0.7, 0.75))
	var adjust := "D-pad / L-stick: left/right +-1, up/down +-10" if game.using_pad else "A/D or arrows: +-1     W/S or up/down: +-10"
	draw_string(font, Vector2(box.position.x, 330), adjust, HORIZONTAL_ALIGNMENT_CENTER, box.size.x, 13, Color(0.75, 0.75, 0.8))
	var mode := "Training (rival only defends)" if game.training else "Duel"
	var toggle := "Back" if game.using_pad else "T"
	draw_string(font, Vector2(box.position.x, 352), "Mode: %s   (%s to toggle)" % [mode, toggle], HORIZONTAL_ALIGNMENT_CENTER, box.size.x, 13, Color(0.75, 0.75, 0.8))
	var go := "Press A or Start to begin" if game.using_pad else "Press Enter or Space to begin"
	draw_string(font, Vector2(box.position.x, 382), go, HORIZONTAL_ALIGNMENT_CENTER, box.size.x, 16, Color(1, 0.9, 0.6))


func _fighter_block(f: Fighter, x: float, font: Font) -> void:
	var y := PANEL_Y + 12.0
	draw_string(font, Vector2(x, y + 10), f.display_name.to_upper(), HORIZONTAL_ALIGNMENT_LEFT, -1, 14, f.tabard_color.lightened(0.4))
	# Health
	var hp_r := Rect2(x, y + 18, 240, 14)
	draw_rect(hp_r, Color(0.2, 0.05, 0.05))
	draw_rect(Rect2(hp_r.position, Vector2(240.0 * f.hp / Fighter.MAX_HP, 14)), Color(0.8, 0.2, 0.2))
	draw_rect(hp_r, Color(0, 0, 0), false, 1.0)
	draw_string(font, Vector2(x + 4, y + 30), "%d / %d" % [int(ceilf(f.hp)), int(Fighter.MAX_HP)], HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color.WHITE)
	# Stamina
	var st_r := Rect2(x, y + 36, 240, 8)
	var low := f.stamina < Fighter.HEAVY_COST
	draw_rect(st_r, Color(0.05, 0.1, 0.2))
	draw_rect(Rect2(st_r.position, Vector2(240.0 * f.stamina / Fighter.MAX_STAMINA, 8)),
		Color(0.9, 0.5, 0.2) if low else Color(0.3, 0.6, 1.0))
	draw_rect(st_r, Color(0, 0, 0), false, 1.0)
	draw_string(font, Vector2(x, y + 54), "Guard: " + Fighter.dir_name(f.shown_side(f.guard)), HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0.7, 0.7, 0.75))
