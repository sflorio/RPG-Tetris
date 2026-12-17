extends Cutscene

## Chapter 2 opens on the line that cuts Quinn off: "A HUGE BOOM IS HEARD AND THE BUILDING SHAKES."
## It runs straight off the end of Chapter 1 rather than off anything the player does.
##
## Partway through, the timeline raises `mercs_leave`: "CAPTAIN LEAVES THROUGH FRONT DOOR FOLLOWED
## BY SOLDIERS, PLAYER AND QUINN STAY". The three patrons walk out by the hall's front door while
## Quinn keeps talking, and are gone from the inn from then on.

## The signal in chapter2_boom.dtl the mercenaries leave on.
const LEAVE_SIGNAL: = "mercs_leave"

## {Chapter2Stage} once the boom has played; past it, the mercenaries have already gone.
const STAGE_BOOM: = 1

@export var timeline: DialogicTimeline

## How hard and how long the building shakes.
@export var shake_strength: = 8.0
@export var shake_duration: = 1.1

## The patrons who leave, by gamepiece name, in the order they go: the Captain, then his soldiers.
@export var mercenaries: Array[StringName] = [&"Captain", &"Warrior", &"Medic"]

## The front door in the hall's south wall (tools/build_inn.py FRONT_DOOR), and the floor cell
## inside it that they walk to before stepping through.
@export var front_door: = Vector2i(44, 16)
@export var front_door_inside: = Vector2i(44, 15)

## Seconds between one mercenary setting off and the next, so they file out rather than bunch up.
@export var departure_gap: = 0.6

## Longest a mercenary waits for the way to clear (the player standing in the path) before slipping
## out from where they are.
const BLOCKED_PATIENCE: = 3.0


func _ready() -> void:
	# Cutscene has no _ready of its own; connect straight to the signal.
	FieldEvents.chapter1_finished.connect(run, CONNECT_ONE_SHOT | CONNECT_DEFERRED)

	# A game resumed after the boom must not find them still drinking. Checked once the gamepieces
	# have registered, and again whenever the stage is set from outside a timeline (a load).
	_remove_if_already_gone.call_deferred()
	Dialogic.VAR.variable_changed.connect(
		func _on_variable_changed(info: Dictionary) -> void:
			if info.get("variable") == "Chapter2Stage" and not is_cutscene_in_progress():
				_remove_if_already_gone()
	)


func _execute() -> void:
	await _shake()

	if timeline:
		Dialogic.signal_event.connect(_on_dialogic_signal_event)
		Dialogic.start_timeline(timeline)
		await Dialogic.timeline_ended
		Dialogic.signal_event.disconnect(_on_dialogic_signal_event)


func _on_dialogic_signal_event(argument: Variant) -> void:
	if argument is String and argument == LEAVE_SIGNAL:
		# Not awaited: Quinn's lines carry on while they go.
		_mercenaries_leave()


# The camera is an autoload rather than a child of the field, so the shake is applied to its offset
# and put back afterwards.
func _shake() -> void:
	var elapsed: = 0.0
	while elapsed < shake_duration:
		var falloff: = 1.0 - elapsed/shake_duration
		Camera.offset = Vector2(
			randf_range(-1.0, 1.0), randf_range(-1.0, 1.0)) * shake_strength * falloff
		elapsed += get_process_delta_time()
		await get_tree().process_frame
	Camera.offset = Vector2.ZERO


# --- The mercenaries leaving --------------------------------------------------------------------

func _mercenaries_leave() -> void:
	for merc_name in mercenaries:
		var gp: = GamepieceRegistry.get_gamepiece_by_name(merc_name)
		if gp:
			_walk_out(gp)
			await get_tree().create_timer(departure_gap).timeout


# Moves the gamepiece itself, a cell at a time, rather than through a controller: controllers stand
# still while a cutscene runs, and this one is running. Each step re-paths, so a mercenary goes
# around the player or a comrade rather than through them.
func _walk_out(gp: Gamepiece) -> void:
	# They are leaving; talking to one on the way out would start Chapter 1's conversation again.
	for interaction: Interaction in gp.find_children("*", "Interaction", true, false):
		interaction.is_active = false

	var blocked_for: = 0.0
	while is_instance_valid(gp) and GamepieceRegistry.get_cell(gp) != front_door_inside:
		var here: = GamepieceRegistry.get_cell(gp)
		var path: = Gameboard.pathfinder.get_path_to_cell(here, front_door_inside)
		if path.is_empty() or not Gameboard.pathfinder.can_move_to(path[0]):
			blocked_for += get_process_delta_time()
			if blocked_for > BLOCKED_PATIENCE:
				break
			await get_tree().process_frame
			continue
		blocked_for = 0.0
		await _step(gp, path[0])

	if not is_instance_valid(gp):
		return

	# Through the door. The door cell blocks the gameboard, so the last step is only drawn, never
	# registered -- nobody can be standing in a closed door.
	if GamepieceRegistry.get_cell(gp) == front_door_inside:
		gp.move_to(Gameboard.cell_to_pixel(front_door))
		await gp.arrived
	var fade: = gp.create_tween()
	fade.tween_property(gp, "modulate:a", 0.0, 0.3)
	await fade.finished
	gp.queue_free()


func _step(gp: Gamepiece, cell: Vector2i) -> void:
	GamepieceRegistry.move_gamepiece(gp, cell)
	gp.move_to(Gameboard.cell_to_pixel(cell))
	await gp.arrived


func _remove_if_already_gone() -> void:
	if int(Dialogic.VAR.get_variable("Chapter2Stage", 0)) < STAGE_BOOM:
		return
	for merc_name in mercenaries:
		var gp: = GamepieceRegistry.get_gamepiece_by_name(merc_name)
		if gp:
			gp.queue_free()
