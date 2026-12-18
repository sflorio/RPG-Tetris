## A combat "arena" that resolves a fight across two Tetris boards.
##
## The player's active team plays the left board. Clearing lines makes characters attack, following
## the design's Boards note: the block used decides [i]who[/i] attacks, the number of lines decides
## [i]how[/i] (1 Basic, 2 Special, 3 Special +50%, 4 rallies the whole team). Lines also fill the
## Union meter, which fires a Union Assault at ten.
##
## The enemy team holds the right board. That board is scripted rather than simulated — see
## [EnemyBoard]. Enemies charge over Rounds and strike when their cast completes.
##
## The battle is won when every enemy is down, and lost when the whole active team is down or the
## player tops out.
class_name TetrisBattle extends Control

## Emitted once when the battle ends.
signal finished(won: bool, score: int, lines: int)

const PLAYER_BOARD_SCENE: PackedScene = preload("res://scn/Main.tscn")

## The area a board scene was authored against (its Background rect is 600x821).
const DESIGN_SIZE: = Vector2(600.0, 821.0)

## The playfield's rect inside that scene, i.e. the grid itself without the Hold/Score panels.
## Blind fogs a third of the playfield, not a third of the whole board scene.
const PLAYFIELD_RECT: = Rect2(139.0, 74.0, 322.0, 662.0)

## The next-block column inside that scene, covered while Confused.
const PREVIEW_RECT: = Rect2(470.0, 60.0, 130.0, 560.0)

## The board was laid out for Godot's default font size; the project theme uses a much larger one.
const TETRIS_FONT_SIZE: = 18

## Clean font for the board's readouts, replacing the DOS pixel font.
const BOARD_FONT: = "res://addons/dialogic/Example Assets/Fonts/Roboto-Bold.ttf"

## Shared by both boards, so they are styled identically.

const BANNER_HEIGHT: = 90.0
const TALLY_HEIGHT: = 84.0
const ROSTER_WIDTH: = 260.0
const MARGIN: = 24.0

## Pause after the final blow so the player sees the last unit drop before the screen fades.
const END_PAUSE: = 0.8

## Chance an enemy attack also inflicts a status effect. Placeholder: the design gives enemies
## attack tables, so eventually specific enemies should inflict specific effects rather than every
## enemy rolling against one shared list. Kept low so afflictions stay notable rather than constant.
const ENEMY_STATUS_CHANCE: = 0.18

## Delay before a status call-out follows the damage number, so the two are read in order.
const STATUS_POPUP_DELAY: = 0.45

## Screen shake in pixels for the lightest and heaviest attacks.
const SHAKE_MIN: = 4.0
const SHAKE_MAX: = 22.0

## Screen flash colour per attack weight. A Union Assault washes the screen; a jab does not flash.
const FLASH_COLORS: = {
	AttackResolver.Kind.ADVANCED_BOOSTED: Color(0.55, 0.45, 1.0),
	AttackResolver.Kind.TECHNIQUE: Color(0.37, 0.83, 1.0),
	AttackResolver.Kind.RALLY_STRIKE: Color(1.0, 0.85, 0.35),
	AttackResolver.Kind.UNION_ASSAULT: Color(1.0, 0.35, 0.45),
}

## Who is fighting and how the boards start. Assign before adding this node to the tree.
var config: = TetrisBattleConfig.new()

## Progress toward the Union Assault.
var union_meter: = UnionMeter.new()

var _tetris: Node2D = null
var _grid: Node2D = null
var _enemy_board: EnemyBoard = null

var _ally_roster: UIUnitRoster = null
var _enemy_roster: UIUnitRoster = null
var _clear_tally: UIClearTally = null
var _union_ui: UIUnionMeter = null
var _tech_points_ui: UITechPoints = null

var _player_board_rect: = Rect2()
var _enemy_board_rect: = Rect2()
var _active_popup: UICombatPopup = null
var _is_over: = false

## Fog panels covering thirds of the player's board, shown by the Blind effect.
var _fog_panels: Array[ColorRect] = []

## Covers the next-block column while Confused, so the preview is visibly withheld rather than
## simply missing.
var _confusion_overlay: Control = null

## Always-on list of the effects currently changing how the board plays.
var _board_status: UIBoardStatus = null

## Scale applied to both board scenes, needed to place overlays on the playfield.
var _board_scale: = 1.0

## Full-screen rectangle used for impact flashes.
var _flash: ColorRect = null

## Burn, Freeze and Thorns on the player's board.
var _block_effects: BlockEffects = null

## The Techniques menu while it is open, else null. The board is paused for as long as it exists.
var _tech_menu: UITechniqueMenu = null
var _tech_entries: Array[UITechniqueMenu.Entry] = []
var _tech_selected: = 0
## True once a single-target Technique is chosen and the player is picking which enemy.
var _tech_targeting: = false
var _tech_target: = -1
# True Sight's Perfect Strikes, rolled when a target is first aimed at and kept until the Technique
# is used or the Round ends, so backing out and aiming again cannot fish for a better roll.
# "ally|technique|target index" -> bool.
var _perfect_rolls: Dictionary = {}

## When the next board notice may start, in msec, so several in one moment play one after another
## rather than on top of each other.
var _next_notice_msec: = 0

## Seconds a board notice is given before the next one replaces it.
const NOTICE_GAP: = 1.1


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	TetrisControls.apply()

	var viewport_size: = get_viewport_rect().size

	var backdrop: = ColorRect.new()
	backdrop.color = Color(0.05, 0.05, 0.09)
	backdrop.size = viewport_size
	backdrop.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(backdrop)

	_add_banner(viewport_size)
	_add_boards(viewport_size)
	_add_rosters()
	_add_union_meter()
	_add_clear_tally(viewport_size)
	_add_fog()
	_add_confusion_overlay()
	_add_board_status(viewport_size)
	_add_flash(viewport_size)

	_enemy_board.take_control()
	_refresh_board_effects()


func _add_banner(viewport_size: Vector2) -> void:
	var banner: = Label.new()
	banner.text = "VS %s" % config.enemy_description
	banner.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	banner.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	banner.size = Vector2(viewport_size.x, BANNER_HEIGHT)
	banner.add_theme_font_size_override("font_size", 38)
	add_child(banner)


# Left to right: ally roster, player board, enemy board, enemy roster.
func _add_boards(viewport_size: Vector2) -> void:
	var board_area_height: = viewport_size.y - BANNER_HEIGHT - TALLY_HEIGHT
	var board_area_width: = (viewport_size.x - (ROSTER_WIDTH + MARGIN*2.0)*2.0) * 0.5
	var scale_factor: = minf(board_area_width / DESIGN_SIZE.x, board_area_height / DESIGN_SIZE.y)
	_board_scale = scale_factor
	var board_size: = DESIGN_SIZE * scale_factor
	var board_y: = BANNER_HEIGHT + (board_area_height - board_size.y) * 0.5

	var player_x: = ROSTER_WIDTH + MARGIN*2.0
	var enemy_x: = player_x + board_size.x
	_player_board_rect = Rect2(Vector2(player_x, board_y), board_size)
	_enemy_board_rect = Rect2(Vector2(enemy_x, board_y), board_size)

	# The player's board: the one that is actually played.
	_tetris = PLAYER_BOARD_SCENE.instantiate() as Node2D
	_grid = _tetris.get_node("Grid") as Node2D
	# Fall speed comes from the party's Gravity stat, not from the enemies present.
	_grid.start_level = maxi(config.party.gravity, 1)
	_grid.junk_rows = config.junk_rows
	_grid.cells_cleared.connect(_on_cells_cleared)
	_grid.lines_cleared.connect(_on_lines_cleared)
	_grid.round_finished.connect(_on_round_finished)
	_block_effects = BlockEffects.new(_grid)
	_grid.piece_rotated.connect(_on_piece_rotated)
	_grid.rotation_blocked.connect(_on_rotation_blocked)
	_grid.battle_finished.connect(_on_grid_battle_finished)
	_apply_board_theme(_grid)
	BoardSkin.apply(_grid)
	_tetris.scale = Vector2(scale_factor, scale_factor)
	_tetris.position = _player_board_rect.position
	add_child(_tetris)

	# The enemy's board: a picture of what the enemy team is doing.
	_enemy_board = EnemyBoard.new(
		config.junk_rows, config.party.has_power(PartyStats.THIRD_EYE)
	)
	_apply_board_theme(_enemy_board.grid)
	BoardSkin.apply(_enemy_board.grid)
	_enemy_board.root.scale = Vector2(scale_factor, scale_factor)
	_enemy_board.root.position = _enemy_board_rect.position
	add_child(_enemy_board.root)

	_add_playfield_frame(_player_board_rect)
	_add_playfield_frame(_enemy_board_rect)


# A thin rounded border around a playfield, standing in for the pixel frame the skin hides.
func _add_playfield_frame(board_rect: Rect2) -> void:
	var frame: = Panel.new()
	frame.add_theme_stylebox_override("panel", BoardSkin.make_frame_style())
	frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	frame.position = board_rect.position + (PLAYFIELD_RECT.position - Vector2(4, 4))*_board_scale
	frame.size = (PLAYFIELD_RECT.size + Vector2(8, 8)) * _board_scale
	# Above the board (whose Grid sits at z_index 1) so the border is not covered by blocks.
	frame.z_index = 2
	add_child(frame)


func _apply_board_theme(grid: Node2D) -> void:
	var board_theme: = Theme.new()
	board_theme.default_font_size = TETRIS_FONT_SIZE
	board_theme.set_font_size("font_size", "Label", TETRIS_FONT_SIZE)
	var font: = load(BOARD_FONT) as Font
	if font != null:
		board_theme.default_font = font
		board_theme.set_font("font", "Label", font)
	(grid.get_node("UI") as Control).theme = board_theme


func _add_rosters() -> void:
	var roster_y: = BANNER_HEIGHT + MARGIN

	_ally_roster = UIUnitRoster.new()
	_ally_roster.position = Vector2(MARGIN, roster_y)
	_ally_roster.size = Vector2(ROSTER_WIDTH, _player_board_rect.size.y * 0.5)
	add_child(_ally_roster)
	# The player always sees their own team in full.
	_ally_roster.setup(config.allies, true, false, true)

	_enemy_roster = UIUnitRoster.new()
	_enemy_roster.position = Vector2(_enemy_board_rect.end.x + MARGIN, roster_y)
	_enemy_roster.size = Vector2(ROSTER_WIDTH, _player_board_rect.size.y * 0.5)
	add_child(_enemy_roster)
	# Enemy health needs HP Sight; their cast bars need Future Sight.
	_enemy_roster.setup(
		config.enemies,
		config.party.has_power(PartyStats.HP_SIGHT),
		config.party.has_power(PartyStats.FUTURE_SIGHT)
	)


# The impact flash sits above everything and is transparent until something lands.
func _add_flash(viewport_size: Vector2) -> void:
	_flash = ColorRect.new()
	_flash.color = Color(1, 1, 1, 0)
	_flash.size = viewport_size
	_flash.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_flash.z_index = 30
	add_child(_flash)


# Blind hides a third of the board. Which third depends on the blinded unit's position in the
# team, so one panel is created per third and shown as needed.
func _add_fog() -> void:
	var playfield_origin: = _player_board_rect.position + PLAYFIELD_RECT.position*_board_scale
	var playfield_size: = PLAYFIELD_RECT.size * _board_scale

	for i in 3:
		var fog: = ColorRect.new()
		fog.color = Color(0.03, 0.03, 0.07, 0.94)
		fog.mouse_filter = Control.MOUSE_FILTER_IGNORE
		fog.position = Vector2(
			playfield_origin.x + playfield_size.x * (i/3.0), playfield_origin.y
		)
		fog.size = Vector2(playfield_size.x / 3.0, playfield_size.y)
		fog.z_index = 5
		fog.visible = false
		add_child(fog)
		_fog_panels.append(fog)

		# Without a label the dark third just looks like a rendering fault.
		var tag: = Label.new()
		tag.text = "BLIND"
		tag.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		tag.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		tag.size = fog.size
		tag.mouse_filter = Control.MOUSE_FILTER_IGNORE
		tag.add_theme_font_size_override("font_size", 22)
		tag.add_theme_color_override("font_color", Color(0.75, 0.55, 0.95))
		fog.add_child(tag)


# Confusion hides the upcoming blocks. Covering the column with a visible marker is clearer than
# letting the previews disappear, which reads as them simply not being there.
func _add_confusion_overlay() -> void:
	_confusion_overlay = Control.new()
	_confusion_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_confusion_overlay.position = _player_board_rect.position + PREVIEW_RECT.position*_board_scale
	_confusion_overlay.size = PREVIEW_RECT.size * _board_scale
	_confusion_overlay.z_index = 6
	_confusion_overlay.visible = false
	add_child(_confusion_overlay)

	var backdrop: = ColorRect.new()
	backdrop.color = Color(0.05, 0.03, 0.10, 0.92)
	backdrop.size = _confusion_overlay.size
	backdrop.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_confusion_overlay.add_child(backdrop)

	var marks: = Label.new()
	marks.text = "?
?
?
?
?"
	marks.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	marks.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	marks.size = _confusion_overlay.size
	marks.mouse_filter = Control.MOUSE_FILTER_IGNORE
	marks.add_theme_font_size_override("font_size", 40)
	marks.add_theme_color_override("font_color", Color(0.75, 0.55, 0.95))
	_confusion_overlay.add_child(marks)


func _add_board_status(viewport_size: Vector2) -> void:
	_board_status = UIBoardStatus.new()
	_board_status.position = Vector2(_player_board_rect.position.x, BANNER_HEIGHT - 44.0)
	_board_status.size = Vector2(_player_board_rect.size.x, 40.0)
	add_child(_board_status)


func _add_union_meter() -> void:
	_union_ui = UIUnionMeter.new()
	_union_ui.position = Vector2(
		MARGIN, BANNER_HEIGHT + MARGIN + _player_board_rect.size.y*0.5 + 24.0
	)
	_union_ui.size = Vector2(ROSTER_WIDTH, 60.0)
	add_child(_union_ui)

	_tech_points_ui = UITechPoints.new()
	_tech_points_ui.position = _union_ui.position + Vector2(0.0, 70.0)
	_tech_points_ui.size = Vector2(ROSTER_WIDTH, 30.0)
	add_child(_tech_points_ui)
	# Placeholder until Campfires exist: every battle starts with the active team's full Tech
	# Points, each ally adding their Tech Skill. The design keeps spent points spent instead.
	config.party.tech_points = Characters.TECH_SKILL_PLACEHOLDER * config.get_active_allies().size()
	_tech_points_ui.refresh(config.party.tech_points)


func _add_clear_tally(viewport_size: Vector2) -> void:
	_clear_tally = UIClearTally.new()
	_clear_tally.position = Vector2(0.0, viewport_size.y - TALLY_HEIGHT)
	_clear_tally.size = Vector2(viewport_size.x, TALLY_HEIGHT)
	add_child(_clear_tally)
	_clear_tally.setup(config.allies)


# --- The player's turn -------------------------------------------------------------------------

func _on_lines_cleared(count: int, block_type: int) -> void:
	var target: = _get_front_unit(config.enemies)
	if target == null:
		return

	var results: Array[AttackResult] = []
	var rallied: Array[StatusEffect] = []

	if count >= 4:
		# Four lines is only reachable with the Tower block, and rallies the whole team.
		for ally in config.get_active_allies():
			results.append(AttackResolver.resolve(
				ally, target, AttackResolver.Kind.RALLY_STRIKE, config.party.level
			))
			ally.on_line_cleared()
			# Rally Strikes that buff the team do so here. Wilhelm's Formation gives every ally
			# Shield; a character the design has not written one for falls back to the same.
			var boons: Array = Characters.RALLY_ALLY_EFFECTS.get(
				ally.display_name, [StatusEffectDefs.SHIELD])
			for boon: String in boons:
				var effect: = ally.apply_effect(boon)
				if effect != null and rallied.is_empty():
					rallied.append(effect)
			# Olister's Marked for Death inflicts one of three ailments instead of buffing.
			var ailments: Array = Characters.RALLY_ENEMY_AILMENTS.get(ally.display_name, [])
			if not ailments.is_empty():
				target.apply_effect(ailments.pick_random())
		_ally_roster.refresh()
		CombatFX.spawn(
			self, CombatFX.GUARD, _player_board_rect.get_center(), 150.0, 14
		)
		_announce_status(rallied, config.get_active_allies()[0], _player_board_rect)
	else:
		# Otherwise only the character holding this block attacks. A block assigned to nobody still
		# clears the line and fills the Union meter, it just deals no damage.
		var attacker: = config.find_ally_for_block(block_type)
		var kind: = AttackResolver.kind_for_lines(count)
		if attacker != null:
			results.append(
				AttackResolver.resolve(attacker, target, kind, config.party.level)
			)
			attacker.on_line_cleared()
			# Clearing a line with a Stunned unit's block clears the Stun, per the design.
			attacker.remove_effect(StatusEffectDefs.STUN)
			_apply_ability_effects(AttackResolver.ability_for(attacker, kind), target)
		else:
			results.append_array(_resolve_heroism(target, kind))

	_generate_charged_tech_points(count)

	var union_bonus: = union_meter.add_lines(count)
	if union_bonus > 0.0:
		for ally in config.get_active_allies():
			results.append(AttackResolver.resolve(
				ally, target, AttackResolver.Kind.UNION_ASSAULT, config.party.level, union_bonus
			))

	_apply_results(results, config.enemies, _enemy_roster, _enemy_board_rect)

	if union_bonus > 0.0:
		_union_ui.play_assault()
	else:
		_union_ui.refresh(union_meter.lines)

	_clear_tally.record_clear(block_type, count)

	if _get_front_unit(config.enemies) == null:
		_end_battle(true)


# Heroism: "Units with Heroism attack any time an attackless line clear is performed."
#
# A clear is attackless when its block belongs to nobody on the active team, or to somebody who is
# down. Every ally carrying Heroism steps in and makes the attack the line count calls for, which
# for one line is their Basic Attack and for two or three their Advanced.
func _resolve_heroism(target: CombatUnit, kind: AttackResolver.Kind) -> Array[AttackResult]:
	var results: Array[AttackResult] = []
	for ally in config.get_active_allies():
		if not ally.has_effect(StatusEffectDefs.HEROISM):
			continue
		var result: = AttackResolver.resolve(ally, target, kind, config.party.level)
		result.was_heroic = true
		results.append(result)
		ally.on_line_cleared()
		_apply_ability_effects(AttackResolver.ability_for(ally, kind), target)
	return results


# Charged: "Units with Charged generate Tech Points for each line cleared." Tech Points are a party
# stat rather than a unit one, so several Charged allies all pay into the same pool.
func _generate_charged_tech_points(lines: int) -> void:
	var generated: = 0
	for ally in config.get_active_allies():
		var charged: = ally.get_effect(StatusEffectDefs.CHARGED)
		if charged != null:
			generated += StatusEffectDefs.get_amount(StatusEffectDefs.CHARGED, charged.tier)*lines

	if generated <= 0:
		return

	config.party.tech_points += generated
	_tech_points_ui.refresh(config.party.tech_points)
	var popup: = UICombatPopup.new()
	add_child(popup)
	popup.play_notice(
		"+%d TP" % generated, "Charged", Color("5fd4ff"), _player_board_rect
	)


# Applies whatever an ability inflicts on its target, e.g. Shield Bash's Stun-. Returns the effects
# that actually took hold, since the design's Compound Effects can cancel one out instead.
func _apply_ability_effects(ability: Ability, target: CombatUnit) -> Array[StatusEffect]:
	var applied: Array[StatusEffect] = []
	for id in ability.effects:
		var effect: = target.apply_effect(id, ability.effect_tier)
		if effect != null:
			applied.append(effect)
	return applied


# --- The enemy team's turn ---------------------------------------------------------------------

# One completed drop is one Round. Enemies charge on Rounds and strike when their cast completes.
func _on_round_finished(_round_number: int) -> void:
	if _is_over:
		return
	_perfect_rolls.clear()

	# Status effects tick once per Round, before anyone acts. The health change is captured so the
	# player sees Poison and Renew actually land, rather than watching a bar move for no stated
	# reason.
	for i in config.allies.size():
		var before: = config.allies[i].hp
		config.allies[i].tick_effects()
		var delta: = config.allies[i].hp - before
		if delta != 0:
			_ally_roster.play_tick(i, delta)
	for i in config.enemies.size():
		var before: = config.enemies[i].hp
		config.enemies[i].tick_effects()
		var delta: = config.enemies[i].hp - before
		if delta != 0:
			_enemy_roster.play_tick(i, delta)

	var burned: = _block_effects.tick()
	if not burned.is_empty():
		_show_burned_away(burned)

	# Haste guarantees the hasted ally's block comes next.
	for ally in config.get_active_allies():
		if ally.has_effect(StatusEffectDefs.HASTE) and not ally.block_types.is_empty():
			_grid.force_next_block(ally.block_types.pick_random())
			ally.consume_generation(StatusEffectDefs.HASTE)
			break

	_apply_infection()

	_ally_roster.refresh()
	_enemy_roster.refresh()
	_refresh_board_effects()

	if _get_front_unit(config.allies) == null:
		_end_battle(false)
		return

	var attackers: Array[CombatUnit] = []
	for enemy in config.enemies:
		if enemy.advance_cast():
			attackers.append(enemy)

	_enemy_roster.refresh_casts()
	_refresh_enemy_board()

	if not attackers.is_empty():
		_resolve_enemy_attacks(attackers)


# Infection corrupts the team's block supply: each infected ally rolls once per Round to push a
# Xenoblock onto the board. Several infected allies stack the odds, exactly as the design describes.
#
# Only the player's side is wired up. Infected enemies would corrupt their own board, but that board
# is scripted rather than simulated, so there is no block supply to corrupt.
func _apply_infection() -> void:
	var pushed: = 0
	for ally in config.get_active_allies():
		if not ally.has_effect(StatusEffectDefs.INFECTION):
			continue
		if randf() >= StatusEffectDefs.XENOBLOCK_CHANCE:
			continue

		var shape: = _pick_xenoblock()
		if shape.is_empty():
			continue
		_grid.force_next_shape(shape)
		CombatFX.spawn(
			self, CombatFX.XENO,
			Vector2(_player_board_rect.get_center().x, _player_board_rect.position.y + 120.0),
			110.0, 14
		)
		pushed += 1

	if pushed > 0:
		_announce_xenoblock(pushed)


# Any corrupted form of any block, drawn evenly.
func _pick_xenoblock() -> Array:
	var available: = XenoBlocks.get_available()
	if available.is_empty():
		return []
	var pick: Dictionary = available.pick_random()
	return XenoBlocks.get_shape(pick.block_type, pick.form)


func _announce_xenoblock(count: int) -> void:
	await get_tree().create_timer(STATUS_POPUP_DELAY).timeout
	if _is_over or not is_inside_tree():
		return

	var popup: = UICombatPopup.new()
	add_child(popup)
	popup.play_notice(
		"XENOBLOCK!",
		"corrupted block incoming" if count == 1 else "%d corrupted blocks incoming" % count,
		Color("c65cff"),
		_player_board_rect
	)


# Bleed costs health every time the team rotates a block.
func _on_piece_rotated() -> void:
	var bled: = false
	for ally in config.get_active_allies():
		if ally.apply_bleed_on_rotate() > 0:
			bled = true
	if bled:
		_ally_roster.refresh()
		if _get_front_unit(config.allies) == null:
			_end_battle(false)


# Shocked refuses the input; saying so is what separates an effect from a bug.
func _on_rotation_blocked() -> void:
	if _is_over or is_instance_valid(_active_popup):
		return

	var popup: = UICombatPopup.new()
	add_child(popup)
	popup.play_notice(
		"ROTATION LOCKED", "Shocked", Color(1.0, 0.75, 0.35), _player_board_rect
	)
	_active_popup = popup
	_shake_screen(6.0)


# Blind, Shocked and Confusion are carried by units but act on the board. Any afflicted ally
# affects the whole team's board, which is the simplest reading of "some Unit Effects will affect
# the Board".
func _refresh_board_effects() -> void:
	var shocked: = false
	var confused: = false
	var blinded_positions: Array[int] = []

	var pressured: = 0

	for i in config.allies.size():
		var ally: = config.allies[i]
		if ally.is_downed():
			continue
		shocked = shocked or ally.has_effect(StatusEffectDefs.SHOCK)
		confused = confused or ally.has_effect(StatusEffectDefs.CONFUSION)
		if ally.has_effect(StatusEffectDefs.PRESSURE):
			pressured += 1
		if ally.has_effect(StatusEffectDefs.BLIND):
			blinded_positions.append(i % _fog_panels.size())

	# Pressure stacks with the number of allies under it, the way Infection stacks its odds.
	_grid.gravity_modifier = pressured * StatusEffectDefs.PRESSURE_LEVELS_PER_UNIT
	_grid.rotation_locked = shocked
	_grid.set_preview_visible(not confused)
	if is_instance_valid(_confusion_overlay):
		_confusion_overlay.visible = confused
	for i in _fog_panels.size():
		_fog_panels[i].visible = i in blinded_positions

	if is_instance_valid(_board_status):
		_board_status.refresh(config.allies)


# The enemy board shows how close the most advanced enemy is to striking, so it rises as they
# charge and drops back the Round they act.
func _refresh_enemy_board() -> void:
	var highest: = 0.0
	for enemy in config.enemies:
		if not enemy.is_downed():
			highest = maxf(highest, enemy.get_cast_ratio())
	_enemy_board.set_charge(highest)


func _resolve_enemy_attacks(attackers: Array[CombatUnit]) -> void:
	var target: = _get_front_unit(config.allies)
	if target == null:
		return

	var results: Array[AttackResult] = []
	var applied: Array[StatusEffect] = []
	for enemy in attackers:
		var result: = AttackResolver.resolve(
			enemy, target, AttackResolver.Kind.BASIC, config.party.level)
		results.append(result)
		if not result.was_dodged and randf() < ENEMY_STATUS_CHANCE:
			var inflicted: String = StatusEffectDefs.ENEMY_INFLICTABLE.pick_random()
			if BlockEffects.is_block_effect(inflicted):
				apply_block_effect(inflicted)
				continue
			# apply_effect returns null when the effect cancelled against another one, so only
			# what actually took hold gets announced.
			var effect: = target.apply_effect(inflicted)
			if effect != null:
				applied.append(effect)

	_apply_results(results, config.allies, _ally_roster, _player_board_rect)
	_refresh_board_effects()
	_announce_status(applied, target, _player_board_rect)

	if _get_front_unit(config.allies) == null:
		_end_battle(false)


# --- Techniques ---------------------------------------------------------------------------------

func _process(_delta: float) -> void:
	if _is_over:
		return
	if _tech_menu == null:
		if Input.is_action_just_pressed(TetrisControls.ACTION_TECHNIQUES):
			open_techniques()
		return
	_handle_technique_input()


## Opens the Techniques menu and pauses the board until it closes.
func open_techniques() -> void:
	if _tech_menu != null or _is_over:
		return
	_set_board_paused(true)
	_tech_entries = list_techniques()
	_tech_selected = 0
	for i in _tech_entries.size():
		if _tech_entries[i].blocked_reason == "":
			_tech_selected = i
			break
	_tech_targeting = false
	_tech_menu = UITechniqueMenu.new()
	# The board's clean readout font rather than the project's pixel font, which is unreadable at
	# menu sizes.
	_tech_menu.theme = (_grid.get_node("UI") as Control).theme
	_tech_menu.custom_minimum_size.x = _player_board_rect.size.x - 20.0
	_tech_menu.position = _player_board_rect.position + Vector2(10.0, 110.0)
	add_child(_tech_menu)
	_refresh_technique_menu()


func close_techniques() -> void:
	if _tech_menu == null:
		return
	_tech_menu.queue_free()
	_tech_menu = null
	_tech_targeting = false
	_enemy_roster.selected_index = -1
	_enemy_roster.perfect_index = -1
	# Space confirms in the menu and holds a block on the board: let the press end before the board
	# reads input again, or confirming a Technique would also swap the hold.
	await get_tree().physics_frame
	await get_tree().physics_frame
	if _tech_menu == null and not _is_over:
		_set_board_paused(false)


## Every Technique the team provides, each with why it cannot be used right now, if it cannot.
func list_techniques() -> Array[UITechniqueMenu.Entry]:
	var entries: Array[UITechniqueMenu.Entry] = []
	for ally in config.allies:
		for technique in Characters.get_techniques(ally.display_name):
			var reason: = ""
			if ally.is_downed():
				reason = "%s is down." % ally.display_name
			elif ally.has_effect(StatusEffectDefs.STUN):
				reason = "%s is stunned." % ally.display_name
			elif config.party.tech_points < technique.cost:
				reason = "Not enough TP."
			elif technique.display_name == Characters.TECH_OPPORTUNITY \
					and ally.block_types.is_empty():
				reason = "%s holds no block." % ally.display_name
			entries.append(UITechniqueMenu.Entry.new(ally, technique, reason))
	# Peek is the player's own, from a psionic power, so no ally provides it and nothing stops it
	# but its cost.
	if config.party.has_power(PartyStats.PEEK):
		var peek: = Characters.get_peek()
		var peek_reason: = "Not enough TP." if config.party.tech_points < peek.cost else ""
		entries.append(UITechniqueMenu.Entry.new(null, peek, peek_reason))
	return entries


func _refresh_technique_menu() -> void:
	_tech_menu.show_list(
		_tech_entries, _tech_selected, config.party.tech_points, _tech_targeting)


func _handle_technique_input() -> void:
	if _tech_targeting:
		var step: = 0
		if Input.is_action_just_pressed(TetrisControls.ACTION_MENU_LEFT) \
				or Input.is_action_just_pressed(TetrisControls.ACTION_MENU_UP):
			step = -1
		elif Input.is_action_just_pressed(TetrisControls.ACTION_MENU_RIGHT) \
				or Input.is_action_just_pressed(TetrisControls.ACTION_MENU_DOWN):
			step = 1
		if step != 0:
			_aim_technique(_next_living_enemy(_tech_target, step))
		elif Input.is_action_just_pressed(TetrisControls.ACTION_MENU_CONFIRM):
			use_technique(_tech_entries[_tech_selected], _tech_target)
		elif Input.is_action_just_pressed(TetrisControls.ACTION_MENU_BACK):
			_tech_targeting = false
			_enemy_roster.selected_index = -1
			_enemy_roster.perfect_index = -1
			_refresh_technique_menu()
		return

	if Input.is_action_just_pressed(TetrisControls.ACTION_TECHNIQUES) \
			or Input.is_action_just_pressed(TetrisControls.ACTION_MENU_BACK):
		close_techniques()
	elif Input.is_action_just_pressed(TetrisControls.ACTION_MENU_UP) \
			and not _tech_entries.is_empty():
		_tech_selected = posmod(_tech_selected - 1, _tech_entries.size())
		_refresh_technique_menu()
	elif Input.is_action_just_pressed(TetrisControls.ACTION_MENU_DOWN) \
			and not _tech_entries.is_empty():
		_tech_selected = posmod(_tech_selected + 1, _tech_entries.size())
		_refresh_technique_menu()
	elif Input.is_action_just_pressed(TetrisControls.ACTION_MENU_CONFIRM):
		_choose_technique()


# Confirm on a row: a single-target Technique asks for its target first; the rest go off at once.
func _choose_technique() -> void:
	if _tech_entries.is_empty():
		return
	var entry: = _tech_entries[_tech_selected]
	if entry.blocked_reason != "":
		return
	if entry.ability.targets == Ability.Targets.ONE_ENEMY:
		_tech_targeting = true
		_aim_technique(_next_living_enemy(-1, 1))
		_refresh_technique_menu()
		return
	use_technique(entry)


## Selects the Technique named `technique_name` in the open menu and aims it at the first enemy,
## as if chosen by hand. For the sandbox and tests; returns false when it cannot be aimed.
func aim_technique(technique_name: String) -> bool:
	if _tech_menu == null:
		return false
	for i in _tech_entries.size():
		if _tech_entries[i].ability.display_name == technique_name:
			_tech_selected = i
			_choose_technique()
			return _tech_targeting
	return false


# Points the chosen Technique at enemy `index`. With True Sight, a Perfect Strike icon shows on the
# target when the hit would be one.
func _aim_technique(index: int) -> void:
	_tech_target = index
	_enemy_roster.selected_index = index
	var perfect: = false
	if index >= 0 and config.party.has_power(PartyStats.TRUE_SIGHT):
		perfect = _perfect_roll(_tech_entries[_tech_selected], index)
	_enemy_roster.perfect_index = index if perfect else -1


# The Perfect Strike this Technique would roll against enemy `index`, rolled once per Round. Peek
# deals nothing, so it never strikes perfectly.
func _perfect_roll(entry: UITechniqueMenu.Entry, index: int) -> bool:
	if entry.ally == null:
		return false
	var key: = "%s|%s|%d" % [entry.ally.display_name, entry.ability.display_name, index]
	if not _perfect_rolls.has(key):
		_perfect_rolls[key] = AttackResolver.roll_perfect_strike(entry.ally)
	return _perfect_rolls[key]


# The next enemy still standing from `from` in direction `step`, wrapping round.
func _next_living_enemy(from: int, step: int) -> int:
	var count: = config.enemies.size()
	for i in range(1, count + 1):
		var index: = posmod(from + step*i, count)
		if not config.enemies[index].is_downed():
			return index
	return -1


## Spends the Technique's Tech Points and resolves it. `target_index` is the enemy picked for a
## single-target Technique; the others ignore it.
func use_technique(entry: UITechniqueMenu.Entry, target_index: int = -1) -> void:
	var ally: = entry.ally
	var ability: = entry.ability
	config.party.tech_points -= ability.cost
	_tech_points_ui.refresh(config.party.tech_points)
	close_techniques()

	if ability.display_name == Characters.TECH_PEEK:
		_peek(target_index)
		return

	if ability.display_name == Characters.TECH_OPPORTUNITY:
		_grid.force_next_block(ally.block_types.pick_random())
		_show_board_notice(
			"OPPORTUNITY!", "%s's block comes next" % ally.display_name, Color("5fd4ff"))
		return

	var targets: Array[CombatUnit] = []
	if ability.targets == Ability.Targets.ONE_ENEMY:
		if target_index >= 0 and not config.enemies[target_index].is_downed():
			targets.append(config.enemies[target_index])
	else:
		targets.assign(config.enemies.filter(
			func(enemy: CombatUnit) -> bool: return not enemy.is_downed()))

	# Rapid Fire goes again for every five stacks of Olister's Vicious Aim.
	var volleys: = 1
	if ability.display_name == Characters.TECH_RAPID_FIRE:
		volleys += ally.vicious_aim_stacks / Characters.RAPID_FIRE_STACKS_PER_REPEAT

	# A single-target Technique keeps the Perfect Strike it was aimed with, which True Sight may
	# have shown; spent here, so the next use rolls afresh.
	var aimed_roll: = AttackResolver.ROLL
	if ability.targets == Ability.Targets.ONE_ENEMY and target_index >= 0:
		aimed_roll = 1 if _perfect_roll(entry, target_index) else 0
		_perfect_rolls.erase("%s|%s|%d" % [ally.display_name, ability.display_name, target_index])

	var results: Array[AttackResult] = []
	var total: = 0
	var hits: = 0
	for volley in volleys:
		for target in targets:
			if target.is_downed():
				continue
			var result: = AttackResolver.resolve(
				ally, target, AttackResolver.Kind.TECHNIQUE, config.party.level, 1.0, ability,
				aimed_roll if volley == 0 else AttackResolver.ROLL)
			results.append(result)
			if result.was_dodged:
				continue
			hits += 1
			total += target.take_damage(result.damage)
			_enemy_roster.play_hit(config.enemies.find(target))

	_enemy_roster.refresh()
	if not results.is_empty():
		_show_attack_popup(results, total, _enemy_board_rect)
		_play_impact(results)
		_spawn_attack_fx(results, _enemy_board_rect)

	if ability.display_name == Characters.TECH_EXPLOSIVE_ARROW:
		for i in hits:
			_flare_enemy_block()

	if _get_front_unit(config.enemies) == null:
		_end_battle(true)


# Peek: a thought bubble over the enemy board with what the enemy is thinking.
func _peek(target_index: int) -> void:
	if target_index < 0 or target_index >= config.enemies.size():
		return
	var enemy: = config.enemies[target_index]
	var bubble: = UIMindRead.new()
	bubble.theme = (_grid.get_node("UI") as Control).theme
	add_child(bubble)
	bubble.play(enemy.display_name, MindReading.read(enemy, config.allies), _enemy_board_rect)


# Explosive Arrow's Burn. The enemy board is a scripted picture redrawn every Round, so the burn is
# shown, not kept: a random run of its blocks flares and fades. See DESIGN_ALIGNMENT.md.
func _flare_enemy_block() -> void:
	var board: Node2D = _enemy_board.grid
	var filled: Array[Vector2i] = []
	for x in board.gridWidth:
		for y in range(board.vanishZone, board.gridHeight):
			if board.grid[x][y] != 0:
				filled.append(Vector2i(x, y))
	if filled.is_empty():
		return
	var start: Vector2i = filled.pick_random()
	var side: float = board.spriteSize * _board_scale
	for dx in 4:
		var cell: = start + Vector2i(dx, 0)
		if cell not in filled:
			break
		var flare: = ColorRect.new()
		flare.color = Color(1.0, 0.45, 0.1, 0.75)
		flare.size = Vector2(side, side)
		flare.position = board.to_global(board.cellToLocal(cell)) - flare.size*0.5
		flare.mouse_filter = Control.MOUSE_FILTER_IGNORE
		flare.z_index = 5
		add_child(flare)
		var tween: = flare.create_tween()
		tween.tween_property(flare, "modulate:a", 0.0, 1.4).set_delay(0.6)
		tween.tween_callback(flare.queue_free)
	CombatFX.spawn(self, CombatFX.HIT_SMALL, board.to_global(board.cellToLocal(start)), 60.0, 6)
	# After the damage number has had its moment, which plays over the same board.
	await get_tree().create_timer(1.0).timeout
	_show_board_notice_on("BURNING!", "a block on their board", Color("ff8a3d"), _enemy_board_rect)


func _set_board_paused(paused: bool) -> void:
	_grid.set_physics_process(not paused)
	(_grid.get_node("LockTimer") as Timer).paused = paused


# --- Block effects ------------------------------------------------------------------------------

## Puts Burn, Freeze or Thorns on a random piece on the player's board, or drops Junkdrop's pieces
## onto it, and announces it. Returns false when there was no piece to tag or nowhere to drop.
func apply_block_effect(id: String, tier: int = StatusEffect.TIER_NORMAL) -> bool:
	if id == StatusEffectDefs.JUNKDROP:
		var landed: = _block_effects.drop_junk(tier)
		if landed.is_empty():
			return false
		_grid.refresh()
		for cell in landed:
			CombatFX.spawn(
				self, CombatFX.HIT_SMALL, _grid.to_global(_grid.cellToLocal(cell)), 36.0, 3)
		var pieces: = StatusEffectDefs.get_amount(id, tier)
		_show_board_notice(StatusEffectDefs.get_callout(id),
			"a block fell in" if pieces == 1 else "%d blocks fell in" % pieces,
			Color("c9a36b"))
		return true
	if not _block_effects.apply(id, tier):
		return false
	_grid.refresh()
	_announce_block_effect(id, tier)
	return true


# A clear that took Thorns with it hurts whoever's block made it; one that cracked frozen blocks
# says so, since the line it was in stays and does not attack.
func _on_cells_cleared(removed_tags: Array, cracked: int, block_type: int) -> void:
	var fraction: = BlockEffects.thorns_fraction(removed_tags)
	if fraction > 0.0:
		# A block nobody holds was still cleared by the team; the front ally takes the thorns.
		var victim: = config.find_ally_for_block(block_type)
		if victim == null:
			victim = _get_front_unit(config.allies)
		if victim != null:
			var dealt: = victim.take_damage(maxi(1, roundi(victim.stats.max_hp * fraction)))
			_ally_roster.play_tick(config.allies.find(victim), -dealt)
			_ally_roster.refresh()
			_show_board_notice(
				"THORNS!", "%s takes %d" % [victim.display_name, dealt], Color("4fdc6a"))
			if _get_front_unit(config.allies) == null:
				_end_battle(false)
				return
	if cracked > 0:
		_show_board_notice(
			"CRACKED!", "frozen blocks need one more clear", BlockEffects.FREEZE_TINT)


func _show_burned_away(cells: Array[Vector2i]) -> void:
	for cell in cells:
		CombatFX.spawn(self, CombatFX.HIT_SMALL, _grid.to_global(_grid.cellToLocal(cell)), 40.0, 4)
	_show_board_notice("BURNED AWAY!", "the fire left holes", BlockEffects.BURN_TINT)


func _announce_block_effect(id: String, tier: int) -> void:
	var subtitle: = ""
	match id:
		StatusEffectDefs.BURN:
			subtitle = "clear it within %d rounds" % StatusEffectDefs.get_rounds(id, tier)
		StatusEffectDefs.FREEZE:
			subtitle = "a block needs clearing twice"
		StatusEffectDefs.THORNS:
			subtitle = "clearing it hurts"
	_show_board_notice(StatusEffectDefs.get_callout(id), subtitle,
		Color("ff8a3d") if id == StatusEffectDefs.BURN else
		(BlockEffects.FREEZE_TINT if id == StatusEffectDefs.FREEZE else Color("4fdc6a")))


func _show_board_notice(headline: String, subtitle: String, color: Color) -> void:
	_show_board_notice_on(headline, subtitle, color, _player_board_rect)


# Queued with the player's notices, so call-outs never stack whichever board they are over.
func _show_board_notice_on(headline: String, subtitle: String, color: Color, rect: Rect2) -> void:
	var now: = Time.get_ticks_msec()
	var start: = maxi(now + int(STATUS_POPUP_DELAY*1000.0), _next_notice_msec)
	_next_notice_msec = start + int(NOTICE_GAP*1000.0)
	await get_tree().create_timer((start - now)/1000.0).timeout
	if _is_over or not is_inside_tree():
		return
	var popup: = UICombatPopup.new()
	add_child(popup)
	popup.play_notice(headline, subtitle, color, rect)


# --- Shared ------------------------------------------------------------------------------------

# Applies every attack in order, letting damage spill onto the next unit so one blow can drop more
# than one. Each unit reached is animated.
func _apply_results(
	results: Array[AttackResult],
	units: Array[CombatUnit],
	roster: UIUnitRoster,
	popup_rect: Rect2
) -> void:
	var struck_indices: Array[int] = []
	var total_damage: = 0

	for result in results:
		var remaining: = result.damage
		total_damage += remaining
		while remaining > 0:
			var index: = roster.get_target_index()
			if index < 0:
				break
			var dealt: = units[index].take_damage(remaining)
			if dealt <= 0:
				break
			if index not in struck_indices:
				struck_indices.append(index)
			remaining -= dealt

	for index in struck_indices:
		roster.play_hit(index)

	if not results.is_empty():
		_show_attack_popup(results, total_damage, popup_rect)
		_play_impact(results)
		_spawn_attack_fx(results, popup_rect)


static func _get_front_unit(units: Array[CombatUnit]) -> CombatUnit:
	for unit in units:
		if not unit.is_downed():
			return unit
	return null


func _end_battle(won: bool) -> void:
	if _is_over:
		return
	_is_over = true

	_grid.set_physics_process(false)
	await get_tree().create_timer(END_PAUSE).timeout
	if is_instance_valid(_grid):
		_grid.end_battle(won)


# --- Feedback ----------------------------------------------------------------------------------

# Status call-outs trail the damage number slightly, so the player reads the hit and then what it
# did to them, rather than both at once.
func _announce_status(
	applied: Array[StatusEffect], unit: CombatUnit, rect: Rect2
) -> void:
	if applied.is_empty():
		return

	await get_tree().create_timer(STATUS_POPUP_DELAY).timeout
	if _is_over or not is_inside_tree():
		return

	var popup: = UICombatPopup.new()
	add_child(popup)
	popup.play_status(applied, unit, rect)


# A burst over the board that was struck, matched to the heaviest attack in the batch.
func _spawn_attack_fx(results: Array[AttackResult], rect: Rect2) -> void:
	var heaviest: = AttackResolver.Kind.BASIC
	var landed: = false
	for result in results:
		if not result.was_dodged:
			landed = true
			if result.kind > heaviest:
				heaviest = result.kind
	if not landed:
		return

	var weight: = float(heaviest) / float(AttackResolver.Kind.UNION_ASSAULT)
	# Kept well under the board width and behind the call-out, so it punctuates the hit rather
	# than burying the damage number.
	CombatFX.spawn_for_attack(
		self, heaviest, rect.get_center(), 110.0 + weight*120.0, 14
	)


# Shakes the screen and, for a heavy attack, washes it with colour. Scaled by the weight of the
# attack so a Union Assault reads as an event and a jab does not.
func _play_impact(results: Array[AttackResult]) -> void:
	var heaviest: = AttackResolver.Kind.BASIC
	var landed: = false
	for result in results:
		if not result.was_dodged:
			landed = true
			if result.kind > heaviest:
				heaviest = result.kind
	if not landed:
		return

	var weight: = float(heaviest) / float(AttackResolver.Kind.UNION_ASSAULT)
	_shake_screen(lerpf(SHAKE_MIN, SHAKE_MAX, weight))

	if FLASH_COLORS.has(heaviest):
		# Kept low: the flash covers the rosters and tallies too, so a strong wash makes the whole
		# HUD unreadable for a moment rather than punctuating the hit.
		_flash_screen(FLASH_COLORS[heaviest], 0.06 + weight*0.10)


func _shake_screen(strength: float) -> void:
	var tween: = create_tween()
	var steps: = [
		Vector2(-strength, strength*0.4),
		Vector2(strength*0.8, -strength*0.3),
		Vector2(-strength*0.5, strength*0.2),
		Vector2(strength*0.25, 0.0),
	]
	for offset in steps:
		tween.tween_property(self, "position", offset, 0.035)
	tween.tween_property(self, "position", Vector2.ZERO, 0.04)


func _flash_screen(color: Color, peak_alpha: float) -> void:
	if not is_instance_valid(_flash):
		return
	_flash.color = Color(color.r, color.g, color.b, 0.0)

	var tween: = create_tween()
	tween.tween_property(_flash, "color:a", peak_alpha, 0.05)
	tween.tween_property(_flash, "color:a", 0.0, 0.35).set_trans(Tween.TRANS_CUBIC)


func _show_attack_popup(
	results: Array[AttackResult], total_damage: int, rect: Rect2
) -> void:
	if is_instance_valid(_active_popup):
		_active_popup.queue_free()

	var popup: = UICombatPopup.new()
	add_child(popup)
	popup.play(results, total_damage, rect)
	_active_popup = popup


func _on_grid_battle_finished(won: bool, final_score: int, final_lines: int) -> void:
	finished.emit(won, final_score, final_lines)
