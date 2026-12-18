## The Techniques menu, laid over the player's board while the board is paused.
##
## The design lets the player use a Technique "at any time" they have the Tech Points for, opened
## with F (L on a controller). This only draws: [TetrisBattle] owns the menu's state, reads the
## input and resolves what is chosen. Every Technique the active team provides is listed, including
## the ones that cannot be used right now, each with the reason, so a greyed-out row is never a
## mystery.
class_name UITechniqueMenu extends PanelContainer

## One row of the menu: who provides it (null for the player's own, e.g. Peek), the Technique, and
## why it cannot be used ("" if it can).
class Entry:
	var ally: CombatUnit
	var ability: Ability
	var blocked_reason: = ""

	func _init(provider: CombatUnit, technique: Ability, reason: String) -> void:
		ally = provider
		ability = technique
		blocked_reason = reason


const COLOR_TITLE: = Color(0.37, 0.83, 1.0)
const COLOR_ROW: = Color(0.9, 0.92, 1.0)
const COLOR_SELECTED_BG: = Color(0.37, 0.83, 1.0, 0.22)
const COLOR_BLOCKED: = Color(0.55, 0.57, 0.65)
const COLOR_HINT: = Color(0.7, 0.74, 0.85)

var _title: Label = null
var _rows: VBoxContainer = null
var _detail: Label = null
var _hint: Label = null


func _ready() -> void:
	var style: = StyleBoxFlat.new()
	style.bg_color = Color(0.05, 0.06, 0.12)
	style.border_color = COLOR_TITLE
	style.set_border_width_all(2)
	style.set_corner_radius_all(6)
	style.set_content_margin_all(14)
	add_theme_stylebox_override("panel", style)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	z_index = 15

	var column: = VBoxContainer.new()
	column.add_theme_constant_override("separation", 8)
	add_child(column)

	_title = _make_label(24, COLOR_TITLE)
	column.add_child(_title)
	_rows = VBoxContainer.new()
	_rows.add_theme_constant_override("separation", 4)
	column.add_child(_rows)
	_detail = _make_label(16, COLOR_HINT)
	_detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_detail.custom_minimum_size.x = 300.0
	column.add_child(_detail)
	_hint = _make_label(14, COLOR_HINT)
	_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_hint.custom_minimum_size.x = 300.0
	column.add_child(_hint)


## Draws the list with `selected` highlighted. `targeting` swaps the hint for aiming instructions.
func show_list(entries: Array[Entry], selected: int, tech_points: int, targeting: bool) -> void:
	_title.text = "TECHNIQUES    TP %d" % tech_points
	for child in _rows.get_children():
		child.queue_free()

	for i in entries.size():
		var entry: = entries[i]
		var row: = PanelContainer.new()
		var row_style: = StyleBoxFlat.new()
		row_style.bg_color = COLOR_SELECTED_BG if i == selected else Color.TRANSPARENT
		row_style.set_corner_radius_all(3)
		row_style.set_content_margin_all(5)
		row.add_theme_stylebox_override("panel", row_style)

		var line: = HBoxContainer.new()
		line.add_theme_constant_override("separation", 16)
		row.add_child(line)
		var color: = COLOR_ROW if entry.blocked_reason == "" else COLOR_BLOCKED
		var name_label: = _make_label(19, color)
		name_label.text = ("> " if i == selected else "  ") + entry.ability.display_name
		name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		line.add_child(name_label)
		var who: = _make_label(16, color)
		# Peek comes from the player's psionic power, not from an ally.
		who.text = entry.ally.display_name if entry.ally != null else "You"
		line.add_child(who)
		var cost: = _make_label(19, color)
		cost.text = "%d TP" % entry.ability.cost
		line.add_child(cost)
		_rows.add_child(row)

	if entries.is_empty():
		_detail.text = "Nobody on the team has a Technique."
	elif selected >= 0 and selected < entries.size():
		var chosen: = entries[selected]
		_detail.text = chosen.ability.description
		if chosen.blocked_reason != "":
			_detail.text += "\n" + chosen.blocked_reason
	var scheme_a: = TetrisControls.active_scheme == TetrisControls.Scheme.KEYBOARD_A
	if targeting:
		_hint.text = "%s pick a target   Space use   Esc back" % ("A/D" if scheme_a else "Left/Right")
	else:
		_hint.text = "%s choose   Space use   Esc or F close   (the board waits)" % (
			"W/S" if scheme_a else "Up/Down")


func _make_label(size: int, color: Color) -> Label:
	var label: = Label.new()
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", color)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return label
