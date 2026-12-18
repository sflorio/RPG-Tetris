## The party's Tech Points, shown beside the board under the Union meter.
##
## Tech Points are what Techniques are paid for with: the pool starts each battle full, Techniques
## spend it and Charged tops it up. A cost the player cannot see is a menu they cannot plan around,
## so the number is on screen beside the board, and it jumps when it goes up.
class_name UITechPoints extends VBoxContainer

const COLOR_LABEL: = Color(0.85, 0.88, 1.0)
const COLOR_VALUE: = Color(0.37, 0.83, 1.0)

var _label: Label = null
var _total: = 0


func _ready() -> void:
	add_theme_constant_override("separation", 2)

	_label = Label.new()
	_label.add_theme_font_size_override("font_size", 22)
	_label.add_theme_color_override("font_color", COLOR_LABEL)
	add_child(_label)

	refresh(_total)


## Shows `total` Tech Points, flashing when it has gone up.
func refresh(total: int) -> void:
	var gained: = total > _total
	_total = total
	_label.text = "TP  %d" % total

	if not gained or not is_inside_tree():
		return

	_label.add_theme_color_override("font_color", COLOR_VALUE)
	var tween: = create_tween()
	tween.tween_property(_label, "scale", Vector2(1.25, 1.25), 0.08)
	tween.tween_property(_label, "scale", Vector2.ONE, 0.18)
	await tween.finished
	_label.add_theme_color_override("font_color", COLOR_LABEL)
