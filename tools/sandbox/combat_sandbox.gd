## Opens a Tetris battle directly, skipping the overworld, so combat can be run, screenshotted and
## debugged on its own. Development only: nothing in the game references this scene.
##
##     python tools/godot.py shot res://tools/sandbox/combat_sandbox.tscn -f 120
##     python tools/godot.py run res://tools/sandbox/combat_sandbox.tscn -- --effect=Blind
##
## User arguments (after `--`):
##     --arena=res://path/to/arena.tscn   the encounter; defaults to the town's first test arena
##     --effect=Name[:tier]                status effect on the first ally, e.g. Blind or Poison:1.
##                                         Repeatable. Tier is -1, 0 (default) or 1. Burn, Freeze
##                                         and Thorns go on a random piece on the board instead.
##     --tech=open | --tech=Name           open the Techniques menu, or use the named Technique on
##                                         the first enemy and print TP and enemy HP before and
##                                         after. Repeatable; each waits half a second.
##
## Built the same way Combat builds one ([method Combat._setup_tetris_combat]), minus the
## transition, music and results dialog.
extends CanvasLayer

const DEFAULT_ARENA: = "res://overworld/maps/town/battles/test_combat_arena.tscn"


func _ready() -> void:
	var arena_path: = DEFAULT_ARENA
	var effects: Array[String] = []
	var techs: Array[String] = []
	var perfect_chance: = -1.0
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--arena="):
			arena_path = arg.trim_prefix("--arena=")
		elif arg.begins_with("--effect="):
			effects.append(arg.trim_prefix("--effect="))
		elif arg.begins_with("--tech="):
			techs.append(arg.trim_prefix("--tech="))
		elif arg.begins_with("--psc="):
			perfect_chance = float(arg.trim_prefix("--psc="))
		elif arg.begins_with("--power="):
			_unlock_power(arg.trim_prefix("--power="))

	var battle: = TetrisBattle.new()
	battle.config = TetrisBattleConfig.from_arena(load(arena_path) as PackedScene, Party.stats)

	# Every ally's Perfect Strike Chance, as a percentage: --psc=100 makes True Sight's icon certain.
	if perfect_chance >= 0.0:
		for ally in battle.config.allies:
			ally.stats.perfect_strike_chance = perfect_chance

	# Before add_child: the battle reads board effects once when it enters the tree. Block effects
	# need the board to exist, so they wait until after.
	var block_effects: Array[Array] = []
	for spec in effects:
		var parts: = spec.split(":")
		if not StatusEffectDefs.exists(parts[0]):
			push_error("combat_sandbox: no status effect named '%s'" % parts[0])
			continue
		var tier: = int(parts[1]) if parts.size() > 1 else 0
		if BlockEffects.is_block_effect(parts[0]):
			block_effects.append([parts[0], tier])
		else:
			battle.config.allies[0].apply_effect(parts[0], tier)

	add_child(battle)
	for pair in block_effects:
		if not battle.apply_block_effect(pair[0], pair[1]):
			push_error("combat_sandbox: no piece on the board for %s" % pair[0])

	for tech in techs:
		await get_tree().create_timer(0.5).timeout
		_run_technique(battle, tech)

	var results: Array = await battle.finished
	print("combat_sandbox: finished, player victory = ", results[0])


func _run_technique(battle: TetrisBattle, tech: String) -> void:
	if tech == "open":
		battle.open_techniques()
		return
	# "aim:Name" opens the menu and aims that Technique at the first enemy, without using it: how
	# to see True Sight's icon.
	if tech.begins_with("aim:"):
		battle.open_techniques()
		battle.aim_technique(tech.trim_prefix("aim:"))
		return
	for entry in battle.list_techniques():
		if entry.ability.display_name != tech:
			continue
		if entry.blocked_reason != "":
			print("combat_sandbox: %s blocked: %s" % [tech, entry.blocked_reason])
			return
		var tp_before: = battle.config.party.tech_points
		var hp_before: = _enemy_hp(battle)
		battle.use_technique(entry, 0)
		print("combat_sandbox: %s by %s, TP %d -> %d, enemy HP %s -> %s" % [
			tech, entry.ally.display_name if entry.ally != null else "You", tp_before,
			battle.config.party.tech_points,
			hp_before, _enemy_hp(battle)])
		return
	push_error("combat_sandbox: no Technique named '%s'" % tech)


# Unlocks a Psionic Power for this run, by name ("True Sight") or "all".
func _unlock_power(power: String) -> void:
	var known: = [
		PartyStats.HP_SIGHT, PartyStats.TP_SIGHT, PartyStats.FUTURE_SIGHT, PartyStats.PEEK,
		PartyStats.PSYCHOMETRY, PartyStats.MINDREAD, PartyStats.TRUE_SIGHT, PartyStats.THIRD_EYE,
	]
	if power == "all":
		for each in known:
			Party.stats.unlock_power(each)
	elif power in known:
		Party.stats.unlock_power(power)
	else:
		push_error("combat_sandbox: no Psionic Power named '%s'" % power)


func _enemy_hp(battle: TetrisBattle) -> Array:
	return battle.config.enemies.map(func(enemy: CombatUnit) -> int: return enemy.hp)
