## A thought bubble over the enemy board: what Peek read in an enemy's mind.
##
## It stays long enough to read a few lines, then fades on its own. It never blocks input; the
## board is already running again when it appears.
class_name UIMindRead extends PanelContainer

const COLOR_BORDER: = Color(0.78, 0.55, 1.0)
const COLOR_TITLE: = Color(0.85, 0.7, 1.0)
const COLOR_TEXT: = Color(0.92, 0.9, 1.0)
const HOLD_SECONDS: = 6.0
const FADE_SECONDS: = 0.6


## Shows `lines` from `enemy_name`'s mind inside `rect`, near its top, then frees itself.
func play(enemy_name: String, lines: PackedStringArray, rect: Rect2) -> void:
	var style: = StyleBoxFlat.new()
	style.bg_color = Color(0.08, 0.05, 0.14, 0.94)
	style.border_color = COLOR_BORDER
	style.set_border_width_all(2)
	style.set_corner_radius_all(8)
	style.set_content_margin_all(12)
	add_theme_stylebox_override("panel", style)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	z_index = 14

	var column: = VBoxContainer.new()
	column.add_theme_constant_override("separation", 6)
	add_child(column)
	column.add_child(_make_label("PEEK  %s" % enemy_name, 18, COLOR_TITLE, rect.size.x - 40.0))
	for line in lines:
		column.add_child(_make_label(line, 15, COLOR_TEXT, rect.size.x - 40.0))

	custom_minimum_size.x = rect.size.x - 20.0
	position = rect.position + Vector2(10.0, 110.0)

	modulate.a = 0.0
	var tween: = create_tween()
	tween.tween_property(self, "modulate:a", 1.0, 0.2)
	tween.tween_interval(HOLD_SECONDS)
	tween.tween_property(self, "modulate:a", 0.0, FADE_SECONDS)
	tween.tween_callback(queue_free)


func _make_label(text: String, size: int, color: Color, width: float) -> Label:
	var label: = Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", color)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.custom_minimum_size.x = width
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return label
