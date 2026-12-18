## Burn, Freeze and Thorns: the status effects that sit on blocks rather than on units.
##
## The design puts them on "applied blocks", and Olister's Explosive Arrow applies Burn "to a random
## block". A block in the design is one Tetris piece, so an effect lands on every remaining cell of
## one piece already locked on the board. The board ([code]scr/Grid.gd[/code]) only stores a tag per
## cell and draws it; this class decides what each tag means:
##
## - [b]Burn[/b] counts down once per Round. At zero the piece burns away, leaving holes.
## - [b]Freeze[/b] gives each cell one point of armor: the first clear cracks it instead of removing
##   it, the line it was in stays and does not attack. The design gives Freeze no duration, so it
##   lasts until cleared.
## - [b]Thorns[/b] counts down once per Round and then wears off. Clearing a thorned piece hurts the
##   character whose block made the clear, by a percentage of their max HP per thorned piece.
##
## [b]Junkdrop[/b] is here too, though it leaves no tag: it drops random pieces onto the board, as
## though played, wherever they can land without topping the board out.
class_name BlockEffects extends RefCounted

const EFFECTS: Array[String] = [
	StatusEffectDefs.BURN, StatusEffectDefs.FREEZE, StatusEffectDefs.THORNS,
]

const BURN_TINT: = Color(1.0, 0.62, 0.4)
const BURN_OVERLAY: = Color(1.0, 0.3, 0.0, 0.28)
const FREEZE_TINT: = Color(0.65, 0.85, 1.0)
const FREEZE_OVERLAY: = Color(0.75, 0.92, 1.0, 0.45)
const CRACKED_OVERLAY: = Color(0.75, 0.92, 1.0, 0.18)
const THORNS_TINT: = Color(0.8, 1.0, 0.8)

var _grid: Node2D


func _init(grid: Node2D) -> void:
	_grid = grid


## True for every effect that acts on the board's blocks rather than on a unit, Junkdrop included.
static func is_block_effect(id: String) -> bool:
	return id in EFFECTS or id == StatusEffectDefs.JUNKDROP


## Drops Junkdrop's pieces: one at `-` and normal, two at `+`, each a random standard block. Returns
## every cell they landed on; empty when the board had nowhere safe for any of them.
func drop_junk(tier: int = StatusEffect.TIER_NORMAL) -> Array[Vector2i]:
	var landed: Array[Vector2i] = []
	for i in StatusEffectDefs.get_amount(StatusEffectDefs.JUNKDROP, tier):
		landed.append_array(_grid.dropJunk(Constants.SHAPES.pick_random()))
	return landed


## Puts a block effect on one random piece on the board, preferring pieces that carry nothing yet.
## Returns false when the board has no locked piece to put it on.
func apply(id: String, tier: int = StatusEffect.TIER_NORMAL) -> bool:
	var pieces: Array[int] = _grid.getLockedPieces(true)
	if pieces.is_empty():
		pieces = _grid.getLockedPieces()
	if pieces.is_empty():
		return false
	return _grid.tagPiece(pieces.pick_random(), _build_tag(id, tier)) != 0


## Advances every timed block effect by one Round. Returns the cells that burned away, so the
## battle can show where.
func tick() -> Array[Vector2i]:
	var burned: Array[Vector2i] = []
	var tags: Dictionary = _grid.getTags()
	for tag_id: int in tags:
		var tag: Dictionary = tags[tag_id]
		if not tag.has("rounds"):
			continue
		var rounds: int = tag.rounds - 1
		if rounds > 0:
			_grid.setTagValue(tag_id, "rounds", rounds)
			if tag.has("label"):
				_grid.setTagValue(tag_id, "label", rounds)
		elif tag.effect == StatusEffectDefs.BURN:
			burned.append_array(_grid.removeTaggedCells(tag_id))
		else:
			_grid.removeTag(tag_id)
	return burned


## Thorns damage for a clear, as a fraction of the clearing character's max HP: one hit per thorned
## piece in the clear, however many of its cells were in it.
static func thorns_fraction(removed_tags: Array) -> float:
	var seen: Array[int] = []
	var fraction: = 0.0
	for tag: Dictionary in removed_tags:
		if tag.get("effect") != StatusEffectDefs.THORNS or tag.id in seen:
			continue
		seen.append(tag.id)
		fraction += tag.percent / 100.0
	return fraction


func _build_tag(id: String, tier: int) -> Dictionary:
	var rounds: = StatusEffectDefs.get_rounds(id, tier)
	match id:
		StatusEffectDefs.BURN:
			return {
				"effect": id, "tier": tier, "rounds": rounds, "label": rounds,
				"tint": BURN_TINT, "overlay": BURN_OVERLAY,
			}
		StatusEffectDefs.FREEZE:
			return {
				"effect": id, "tier": tier, "armor": 1,
				"tint": FREEZE_TINT, "overlay": FREEZE_OVERLAY,
				"on_crack": {"overlay": CRACKED_OVERLAY, "pattern": "crack"},
			}
		StatusEffectDefs.THORNS:
			return {
				"effect": id, "tier": tier, "rounds": rounds,
				"percent": StatusEffectDefs.get_percent(id, tier),
				"tint": THORNS_TINT, "pattern": "spikes",
			}
	push_error("BlockEffects: '%s' is not a block effect" % id)
	return {}
