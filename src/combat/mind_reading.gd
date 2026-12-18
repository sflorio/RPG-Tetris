## What Peek reads in an enemy's mind: a thought, then battle tips worked out from the fight itself.
##
## The Psionic Powers note says Peek shows "battle tips or story information". The vault writes no
## thoughts for any enemy, so the lines in THOUGHTS are placeholders in the design's voice; the tips
## come from data the battle already has (the type chart, the enemy's cast countdown), so they are
## always true.
class_name MindReading extends RefCounted

## Placeholder thoughts by enemy name, until the vault writes real ones. Plain sentences: the board
## font draws "..." too small to read.
const THOUGHTS: = {
	"Xeno Drone": "Hive hungers. Break the walls. Feed the hive.",
	"Xeno Stalker": "The small one limps. Take the small one first.",
	"Xeno Watcher": "Seen. Counted. The Orb will know your faces.",
}
const DEFAULT_THOUGHT: = "Static, and under it, fear."


## The reading for `enemy`, a thought first, then up to two tips. `allies` is the team the player
## fights with, so a tip can name who to lean on.
static func read(enemy: CombatUnit, allies: Array[CombatUnit]) -> PackedStringArray:
	var lines: = PackedStringArray()
	lines.append("\"%s\"" % THOUGHTS.get(enemy.display_name, DEFAULT_THOUGHT))

	var type_tip: = _type_tip(enemy, allies)
	if type_tip != "":
		lines.append(type_tip)

	if not enemy.is_downed():
		var rounds: = maxi(enemy.cast_rounds - enemy.cast_progress, 1)
		lines.append("It strikes in %d Round%s." % [rounds, "" if rounds == 1 else "s"])
	return lines


# Which allies hit this enemy harder or softer than normal, by the type chart.
static func _type_tip(enemy: CombatUnit, allies: Array[CombatUnit]) -> String:
	var defend: = enemy.stats.type
	if defend == UnitStats.Type.NONE:
		return ""

	var strong: Array[String] = []
	var weak: Array[String] = []
	for ally in allies:
		if ally.is_downed():
			continue
		var multiplier: = TypeChart.multiplier(ally.stats.type, defend)
		if multiplier > TypeChart.NEUTRAL:
			strong.append(ally.display_name)
		elif multiplier < TypeChart.NEUTRAL:
			weak.append(ally.display_name)

	var type_name: = type_label(defend)
	if not strong.is_empty():
		return "%s: %s hit%s it hard." % [
			type_name, " and ".join(strong), "s" if strong.size() == 1 else ""]
	if not weak.is_empty():
		return "%s: it shrugs off %s." % [type_name, " and ".join(weak)]
	return "%s: nobody here has an edge on it." % type_name


## The display word for a unit Type, e.g. "Xeno".
static func type_label(type: UnitStats.Type) -> String:
	return (UnitStats.Type.keys()[type] as String).capitalize()
