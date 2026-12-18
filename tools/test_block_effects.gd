## Plays Burn, Freeze, Thorns and Junkdrop through on a real board, headless, and checks what is left.
## Run: godot --headless --path . --script res://tools/test_block_effects.gd
## Prints one line per check and exits 1 if any failed.
##
## A screenshot shows the effects are drawn; this shows they behave: a burning piece burns away
## after its Rounds, a frozen line cracks and stays before clearing for real, and a thorned piece
## reports its damage when cleared.
extends SceneTree

const BOARD_SCENE: = "res://scn/Main.tscn"
const BOTTOM: = 39

var _failed: = 0
var _grid: Node2D


func _initialize() -> void:
	TetrisControls.apply()
	var board: Node2D = (load(BOARD_SCENE) as PackedScene).instantiate()
	_grid = board.get_node("Grid")
	root.add_child(board)
	_run.call_deferred()


func _run() -> void:
	# The board builds its grid in _ready, which runs once the tree starts its first frame.
	await process_frame
	_grid.set_physics_process(false)
	_grid.get_node("LockTimer").stop()

	_test_freeze()
	_test_burn()
	_test_thorns()
	_test_junkdrop()

	print("test_block_effects: %s" % ("FAILED %d" % _failed if _failed else "all passed"))
	# Freed before quitting, or the engine reports the board's resources as leaked.
	_grid.get_parent().free()
	await process_frame
	quit(1 if _failed else 0)


func _test_freeze() -> void:
	_empty_board()
	# Bottom row full: cells 0-3 are one piece, the rest another.
	_fill_row(BOTTOM, [0, 1, 2, 3], 100)
	_fill_row(BOTTOM, [4, 5, 6, 7, 8, 9], 101)
	var effects: = BlockEffects.new(_grid)
	_grid.tagPiece(100, effects._build_tag(StatusEffectDefs.FREEZE, 0))

	var cleared: int = _grid.checkAndClearFullLines()
	_check("freeze: first clear does not count", cleared == 0)
	_check("freeze: cracked count reported", _grid._lastCracked == 4)
	_check("freeze: frozen cells stay", _row_filled(BOTTOM) == [0, 1, 2, 3])
	_check("freeze: cells are now cracked",
		_grid.cellTag[0][BOTTOM].get("pattern") == "crack" and _grid.cellTag[0][BOTTOM].armor == 0)

	_fill_row(BOTTOM, [4, 5, 6, 7, 8, 9], 102)
	cleared = _grid.checkAndClearFullLines()
	_check("freeze: second clear counts", cleared == 1)
	_check("freeze: row empty after second clear", _row_filled(BOTTOM).is_empty())


func _test_burn() -> void:
	_empty_board()
	_fill_row(BOTTOM, [0, 1, 2, 3], 200)
	_fill_row(BOTTOM - 1, [5], 201)
	var effects: = BlockEffects.new(_grid)
	# Burn+ burns for 3 Rounds. Only one untagged piece is offered first, so pick deterministically.
	var tag_id: int = _grid.tagPiece(200, effects._build_tag(StatusEffectDefs.BURN, 1))
	_check("burn: tagged", tag_id != 0)
	_check("burn: after 1 round still there", effects.tick().is_empty())
	_check("burn: label counts down", _grid.cellTag[0][BOTTOM].label == 2)
	effects.tick()
	var burned: = effects.tick()
	_check("burn: burns away after 3 rounds", burned.size() == 4)
	_check("burn: leaves holes, nothing falls", _row_filled(BOTTOM).is_empty()
		and _row_filled(BOTTOM - 1) == [5])


func _test_thorns() -> void:
	_empty_board()
	_fill_row(BOTTOM, [0, 1, 2, 3], 300)
	_fill_row(BOTTOM, [4, 5, 6, 7, 8, 9], 301)
	var effects: = BlockEffects.new(_grid)
	_grid.tagPiece(300, effects._build_tag(StatusEffectDefs.THORNS, 0))
	_grid.checkAndClearFullLines()
	var fraction: = BlockEffects.thorns_fraction(_grid._lastRemovedTags)
	_check("thorns: one piece is 7%% of max HP (got %.2f)" % fraction, is_equal_approx(fraction, 0.07))

	_fill_row(BOTTOM, [0, 1], 310)
	_grid.tagPiece(310, effects._build_tag(StatusEffectDefs.THORNS, 0))
	for i in 5:
		effects.tick()
	_check("thorns: wears off after 5 rounds", _grid.cellTag[0][BOTTOM] == null)


func _test_junkdrop() -> void:
	_empty_board()
	var effects: = BlockEffects.new(_grid)
	# The piece still falling is in the grid; junk must not land on or inside it.
	var active: = _active_cells()
	var landed: = effects.drop_junk(0)
	_check("junkdrop: one block of four cells", landed.size() == 4)
	_check("junkdrop: lands on the floor", landed.any(func(c: Vector2i) -> bool: return c.y == BOTTOM))
	_check("junkdrop: never inside the falling piece",
		landed.all(func(c: Vector2i) -> bool: return c not in active))
	_check("junkdrop: falling piece still drawn in the grid",
		active.all(func(c: Vector2i) -> bool: return _grid.grid[c.x][c.y] != 0))
	_check("junkdrop: lands as a piece effects can target", _grid.getLockedPieces().size() == 1)

	_empty_board()
	_check("junkdrop+: two blocks", effects.drop_junk(1).size() == 8)

	# The visible playfield full but for one cell: nothing fits without poking above it, which
	# would top the board out.
	# Without a falling piece here: the fill below would overwrite its cells, and lifting it out of
	# the grid would then open a hole the real game never has.
	var falling: Array = _grid.currentPiece.shape
	_grid.currentPiece.shape = null
	_empty_board()
	for y in range(_grid.vanishZone, _grid.gridHeight):
		_fill_row(y, [0, 1, 2, 3, 4, 5, 6, 7, 8], 400 + y)
		if y > _grid.vanishZone:
			_fill_row(y, [9], 400 + y)
	var before: = _count_filled()
	_check("junkdrop: never tops out the board", effects.drop_junk(0).is_empty()
		and _count_filled() == before)
	_grid.currentPiece.shape = falling

	# Nine columns of the bottom row full: an I block standing in the gap completes it. That line
	# clears quietly, adding nothing to the lines count, and the rest of the I drops into place.
	var lines_before: int = _grid.lines
	var completed: = false
	for i in 200:
		_empty_board()
		_fill_row(BOTTOM, [0, 1, 2, 3, 4, 5, 6, 7, 8], 500)
		_grid.dropJunk(Constants.SHAPES[0])
		if _row_filled(BOTTOM) == [9]:
			completed = true
			break
	_check("junkdrop: a line it completes clears", completed)
	_check("junkdrop: and scores no lines", _grid.lines == lines_before)


# --- Helpers ---

func _empty_board() -> void:
	for x in _grid.gridWidth:
		for y in _grid.gridHeight:
			_grid.grid[x][y] = 0
			_grid.cellPiece[x][y] = 0
			_grid.cellTag[x][y] = null


func _fill_row(y: int, xs: Array, piece_id: int) -> void:
	for x: int in xs:
		_grid.grid[x][y] = 1
		_grid.cellPiece[x][y] = piece_id


func _active_cells() -> Array[Vector2i]:
	var cells: Array[Vector2i] = []
	var piece = _grid.currentPiece
	for x in piece.shape.size():
		for y in piece.shape[0].size():
			if piece.shape[x][y] != 0:
				cells.append(Vector2i(piece.positionInGrid.x + x, piece.positionInGrid.y + y))
	return cells


func _count_filled() -> int:
	var n: = 0
	for x in _grid.gridWidth:
		for y in _grid.gridHeight:
			if _grid.grid[x][y] != 0:
				n += 1
	return n


func _row_filled(y: int) -> Array:
	var xs: = []
	for x in _grid.gridWidth:
		if _grid.grid[x][y] != 0:
			xs.append(x)
	return xs


func _check(label: String, ok: bool) -> void:
	print("  %s  %s" % ["ok  " if ok else "FAIL", label])
	if not ok:
		_failed += 1
