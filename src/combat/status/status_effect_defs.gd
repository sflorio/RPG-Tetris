## The status effect table from the design's Status Effects note.
##
## Every effect in the design is listed here, including the ones not wired up yet, so the table is
## the single record of what the game is supposed to have. [method is_implemented] says which ones
## currently do anything.
##
## Burn, Freeze and Thorns sit on pieces on the board rather than on units; [BlockEffects] runs them.
class_name StatusEffectDefs extends RefCounted

# --- Unit effects ---
const SHIELD: = "Shield"
const HASTE: = "Haste"
const RENEW: = "Renew"
const BLIND: = "Blind"
const POISON: = "Poison"
const BLEED: = "Bleed"
const INFECTION: = "Infection"
const STUN: = "Stun"
const HEROISM: = "Heroism"
## Charged is a unit effect, not a board one: the design moved it, and it no longer has anything
## to do with the colour of a block.
const CHARGED: = "Charged"

# --- Board effects ---
const SHOCK: = "Shock"
const CONFUSION: = "Confusion"
const PRESSURE: = "Pressure"
const JUNKDROP: = "Junkdrop"
const BURN: = "Burn"
const FREEZE: = "Freeze"
const THORNS: = "Thorns"

## Keyed by tier: -1 weak, 0 normal, +1 strong.
const DEFS: = {
	SHIELD: {
		"positive": true, "implemented": true, "stacks": {-1: 1, 0: 1, 1: 2},
		"rounds": {-1: 3, 0: 5, 1: 7},
		"note": "Halves incoming damage and consumes a stack. Also times out.",
	},
	HASTE: {
		"positive": true, "implemented": true, "rounds": {-1: 1, 0: 2, 1: 3},
		"note": "This unit's block is guaranteed to come next. Counted in block generations.",
	},
	RENEW: {
		"positive": true, "implemented": true, "rounds": {-1: 3, 0: 5, 1: 7},
		"percent": {-1: 2.0, 0: 2.0, 1: 2.0},
		"note": "Heals 2% of max HP per Round.",
	},
	BLIND: {
		"positive": false, "implemented": true, "rounds": {-1: 1, 0: 2, 1: 3},
		"note": "Hides a third of the board behind fog.",
	},
	POISON: {
		"positive": false, "implemented": true, "rounds": {-1: 3, 0: 5, 1: 7},
		"percent": {-1: 1.0, 0: 2.0, 1: 3.0},
		"note": "Loses a percentage of max HP per Round.",
	},
	BLEED: {
		"positive": false, "implemented": true, "rounds": {-1: 3, 0: 4, 1: 5},
		"percent": {-1: 1.0, 0: 3.0, 1: 5.0},
		"note": "Loses a percentage of current HP each time a block is rotated.",
	},
	INFECTION: {
		"positive": false, "implemented": true, "rounds": {-1: 3, 0: 5, 1: 7},
		"note": "30% chance per infected unit to generate a Xenoblock on that team's board.",
	},
	HEROISM: {
		"positive": true, "implemented": true, "rounds": {-1: 3, 0: 5, 1: 7},
		"note": "Attacks on any line clear that would otherwise attack with nobody.",
	},
	CHARGED: {
		"positive": true, "implemented": true, "rounds": {-1: 3, 0: 5, 1: 7},
		"amount": {-1: 1, 0: 2, 1: 3},
		"note": "Generates Tech Points for the party per line cleared.",
	},
	STUN: {
		"positive": false, "implemented": true, "rounds": {-1: 3, 0: 5, 1: 7},
		"note": "No attacks, Rally Strikes or Techniques. Cleared by clearing a line with "
			+ "this unit's block.",
	},
	SHOCK: {
		"positive": false, "implemented": true, "rounds": {-1: 1, 0: 3, 1: 5},
		"note": "The team cannot rotate their active block.",
	},
	JUNKDROP: {
		"positive": false, "implemented": true, "amount": {-1: 1, 0: 1, 1: 2},
		"note": "Drops this many random blocks onto the board at once. Cannot top it out. The "
			+ "design gives no `-` tier; it drops one, like the normal tier.",
	},
	CONFUSION: {
		"positive": false, "implemented": true, "rounds": {-1: 3, 0: 5, 1: 7},
		"note": "Obscures the block preview.",
	},
	PRESSURE: {
		"positive": false, "implemented": true, "rounds": {-1: 3, 0: 5, 1: 7},
		"note": "Blocks fall faster. The design gives no magnitude, only a duration, so how much "
			+ "faster is a placeholder — see PRESSURE_LEVELS_PER_UNIT.",
	},
	BURN: {
		"positive": false, "implemented": true, "rounds": {-1: 7, 0: 5, 1: 3},
		"note": "A piece on the board burns away after this many Rounds, leaving holes.",
	},
	FREEZE: {
		"positive": false, "implemented": true,
		"note": "A piece must be cleared twice; the first clear cracks it and does not attack. "
			+ "The design gives no duration, so it lasts until cleared.",
	},
	THORNS: {
		"positive": false, "implemented": true, "rounds": {-1: 3, 0: 5, 1: 7},
		"percent": {-1: 5.0, 0: 7.0, 1: 10.0},
		"note": "Clearing a thorned piece costs the clearing character this % of max HP.",
	},
}

## Pairs that cancel each other out, from the design's Compound Effects table. Applying either one
## while the other is active clears both.
const CANCELS: = {
	RENEW: [BLEED, POISON],
	BLEED: [RENEW],
	POISON: [RENEW],
}

## What the player is told when an effect lands, e.g. "BLINDED!".
const CALLOUTS: = {
	SHIELD: "SHIELDED!", HASTE: "HASTED!", RENEW: "RENEWED!",
	BLIND: "BLINDED!", POISON: "POISONED!", BLEED: "BLEEDING!", INFECTION: "INFECTED!",
	STUN: "STUNNED!", HEROISM: "HEROIC!", CHARGED: "CHARGED!",
	SHOCK: "SHOCKED!", CONFUSION: "CONFUSED!", PRESSURE: "PRESSURED!",
	JUNKDROP: "JUNKDROP!", BURN: "BURNING!", FREEZE: "FROZEN!", THORNS: "THORNED!",
}


static func get_callout(id: String) -> String:
	return CALLOUTS.get(id, id.to_upper() + "!")


## Effects that are consumed rather than timed.
const STACK_BASED: Array[String] = [SHIELD]

## Effects measured in block generations rather than Rounds. The design gives Haste a duration in
## "Block generations", so it is spent when it forces a block, not by the Round tick.
const GENERATION_BASED: Array[String] = [HASTE]

## Chance, per infected unit per Round, that Infection pushes a Xenoblock onto that team's board.
const XENOBLOCK_CHANCE: = 0.30

## Levels of fall speed Pressure adds, per afflicted unit. The design gives Pressure a duration but
## no magnitude, so this is a placeholder.
const PRESSURE_LEVELS_PER_UNIT: = 1

## Negative effects an enemy can inflict today. Used to pick one at random when an attack lands.
const ENEMY_INFLICTABLE: Array[String] = [
	POISON, BLEED, BLIND, STUN, SHOCK, CONFUSION, INFECTION, PRESSURE, BURN, FREEZE, THORNS,
	JUNKDROP,
]

## Effects that act on the whole board rather than on one unit's body.
const BOARD_SCOPED: Array[String] = [BLIND, SHOCK, CONFUSION, PRESSURE]


static func exists(id: String) -> bool:
	return DEFS.has(id)


static func is_implemented(id: String) -> bool:
	return DEFS.get(id, {}).get("implemented", false)


static func is_positive(id: String) -> bool:
	return DEFS.get(id, {}).get("positive", false)


static func uses_stacks(id: String) -> bool:
	return id in STACK_BASED


static func uses_generations(id: String) -> bool:
	return id in GENERATION_BASED


static func affects_board(id: String) -> bool:
	return id in BOARD_SCOPED


## Rounds this effect lasts at `tier`.
static func get_rounds(id: String, tier: int) -> int:
	var table: Dictionary = DEFS.get(id, {}).get("rounds", {})
	return table.get(tier, 0)


## Stacks this effect applies at `tier`.
static func get_stacks(id: String, tier: int) -> int:
	var table: Dictionary = DEFS.get(id, {}).get("stacks", {})
	return table.get(tier, 0)


## The magnitude of this effect at `tier`, as a percentage.
static func get_percent(id: String, tier: int) -> float:
	var table: Dictionary = DEFS.get(id, {}).get("percent", {})
	return table.get(tier, 0.0)


## The magnitude of this effect at `tier` as a flat count, for effects the design measures in
## whole units rather than percentages — Charged's Tech Points per line.
static func get_amount(id: String, tier: int) -> int:
	var table: Dictionary = DEFS.get(id, {}).get("amount", {})
	return table.get(tier, 0)


## Builds a ready-to-apply effect at the given tier.
static func build(id: String, tier: int = StatusEffect.TIER_NORMAL) -> StatusEffect:
	return StatusEffect.new(id, tier, get_rounds(id, tier), get_stacks(id, tier))
