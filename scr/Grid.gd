extends Node2D

var grid = []
const gridWidth = 10
const gridHeight = 40
const vanishZone = 20
const spriteSize = 32
var gridOffsetX
var gridOffsetY

const dasDelay = 8
const infinityValue = 15

const Piece = preload("res://scr/Piece.gd")
var currentPiece: Piece

const darkMaterial = preload("res://extras/DarkMaterial.tres")

const DropParticle = preload("res://scn/DropParticle.tscn")
const ClearParticle = preload("res://scn/ClearParticle.tscn")
const HoldParticle = preload("res://scn/HoldParticle.tscn")

var timer = 0
var deltaSum = 0
var clearedLines = 0
var dasCounter = 0
var lines = 0
var level = 1
var score = 0
var actions = 0
var prevActions = 0
var speed = 1
var hasSwapped = false

var currentBag
var nextBag

const BORDER_OFFSET = 10
enum Direction {CLOCKWISE, ANTICLOCKWISE}

# --- RPG integration -------------------------------------------------------
## Emitted once when the battle ends. Winning is decided by [TetrisBattle] once every enemy is
## defeated; the board itself only ever ends a battle by topping out or forfeiting.
signal battle_finished(won: bool, final_score: int, final_lines: int)

## Emitted every time a locked piece clears at least one line. `block_type` is the colour index of
## the block that caused the clear (see [BlockTypes]). [TetrisBattle] routes this to whichever
## character that block is assigned to.
signal lines_cleared(count: int, block_type: int)

## Emitted whenever the active block is rotated. Bleed damages the team on every rotation.
signal piece_rotated

## While true the team cannot rotate their active block. Set by the Shocked status effect.
var rotation_locked: bool = false

## Emitted when the player tries to rotate while Shocked. Without this the input simply does
## nothing, which reads as the game being broken rather than as an effect.
signal rotation_blocked

## Emitted after every completed block drop. One drop is one Round in the design's terms, and is
## what status effects, damage-over-time and board timers tick on.
signal round_finished(round_number: int)

## The number of Rounds completed on this board.
var round_number: int = 0

## Level the battle starts at, which sets how fast pieces fall.
@export var start_level: int = 1

## Extra levels of fall speed laid on top of the board's own level, for the design's Pressure
## effect. The board only knows how fast to drop; combat decides when this changes.
var gravity_modifier: int = 0:
	set(value):
		gravity_modifier = value
		_apply_fall_speed()

## Rows of junk blocks stacked at the bottom when combat starts, so the board is never empty.
## Each row has one gap.
@export var junk_rows: int = 0

## Which locked piece each cell came from, so an effect can land on "a block" as the design means
## it: one whole piece. 0 is no piece (empty, or the piece still falling). Junk rows count in fours.
var cellPiece = []

## Whatever combat has put on each cell, or null. Every cell of one piece shares the same
## Dictionary, so changing it changes the whole piece. The board stores tags, moves them with their
## cells and draws them; what a tag means is decided in src/combat/. Keys the board reads:
##   "id"       set by [method tagPiece]
##   "armor"    clears the cell survives: a full line holding one keeps that cell, minus one armor,
##              merged with "on_crack", and the line does not count as cleared (Freeze)
##   "on_crack" Dictionary merged into the cell's own copy of the tag when armor is spent
##   "tint"     Color the block is modulated by
##   "overlay"  Color drawn over the cell
##   "pattern"  "crack" or "spikes", drawn over the cell
##   "label"    short text drawn in the cell, e.g. rounds left
var cellTag = []

var _lastPieceId := 0
var _lastTagId := 0

## Sent when a locked piece completes lines, before [signal lines_cleared]: the tags of every
## tagged cell the clear removed (one entry per cell), how many cells an "armor" tag kept on the
## board, and the colour index of the piece that did it. Sent even when no line counted, since a
## line of frozen cells cracks without clearing.
signal cells_cleared(removed_tags: Array, cracked: int, block_type: int)

var _lastRemovedTags: Array = []
var _lastCracked := 0
var _lastFullLines := 0

var _battle_over := false


# Applies the encounter's starting difficulty. Must run after the grid exists and before the
# first piece spawns.
func _apply_battle_setup() -> void:
	level = maxi(start_level, 1)
	_apply_fall_speed()
	$UI/Level/LevelNumber.text = str(level)

	# Leave headroom above the junk so the first pieces can't top out immediately.
	var rows := clampi(junk_rows, 0, gridHeight - vanishZone - 4)
	for i in rows:
		var y := gridHeight - 1 - i
		var gap := randi() % gridWidth
		# Junk has no pieces of its own; every run of up to four cells counts as one, so a board
		# that is only junk can still take a block effect.
		var run := 0
		for x in gridWidth:
			grid[x][y] = 0 if x == gap else randi_range(1, 7)
			if grid[x][y] == 0:
				run = 0
				continue
			if run % 4 == 0:
				_lastPieceId += 1
			run += 1
			cellPiece[x][y] = _lastPieceId


## Ends the battle from outside the board, used by [TetrisBattle] when every enemy is defeated.
func end_battle(won: bool) -> void:
	_finish_battle(won)


# Ends the battle exactly once and stops the simulation.
func _finish_battle(won: bool) -> void:
	if _battle_over:
		return
	_battle_over = true
	set_physics_process(false)
	$LockTimer.stop()
	battle_finished.emit(won, score, lines)
# ---------------------------------------------------------------------------

# Called when the node enters the scene tree for the first time.
func _ready():
	gridOffsetX = $UI/Border.position.x + BORDER_OFFSET
	gridOffsetY = $UI/Border.position.y - (vanishZone-1)*spriteSize
	grid = MatrixOperations.create2DMatrix(gridWidth, gridHeight, 0)
	cellPiece = MatrixOperations.create2DMatrix(gridWidth, gridHeight, 0)
	cellTag = MatrixOperations.create2DMatrix(gridWidth, gridHeight, null)
	_apply_battle_setup()

	currentBag = newBag()
	nextBag = newBag()
	spawnFromBag()
	$UI/NextPieces.drawPieces(currentBag, nextBag)
	
	drawGrid()
	drawDroppingPoint()

# A bright bar left where a line was, expanding and fading. `intensity` runs 0..1 with the size of
# the clear, so four lines flash far harder than one.
func _spawn_line_flash(row: int, intensity: float) -> void:
	var bar := ColorRect.new()
	bar.color = Color(1.0, 1.0, 1.0, 0.85)
	bar.size = Vector2(gridWidth*spriteSize, spriteSize)
	bar.position = Vector2(gridOffsetX, row*spriteSize + gridOffsetY)
	bar.pivot_offset = bar.size * 0.5
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	# Above the blocks, which are plain Sprite2D children.
	bar.z_index = 3
	add_child(bar)

	# A burst on the row as well as the bar, scaled to the size of the clear.
	CombatFX.spawn(
		self, CombatFX.LINE_CLEAR,
		Vector2(gridOffsetX + gridWidth*spriteSize*0.5, row*spriteSize + gridOffsetY + spriteSize*0.5),
		# Roughly two cells across. Sized off the clear it would overrun the playfield entirely.
		spriteSize * 1.7, 4
	)

	var duration := 0.20 + intensity*0.22
	var tween := create_tween().set_parallel()
	tween.tween_property(bar, "modulate:a", 0.0, duration)
	tween.tween_property(bar, "scale", Vector2(1.0, 1.0 + intensity*2.2), duration)		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tween.chain().tween_callback(bar.queue_free)


## Puts a block of `block_type` at the front of the queue, so it is guaranteed to come next.
## Used by the Haste status effect.
func force_next_block(block_type: int) -> void:
	force_next_shape(Constants.SHAPES[clampi(block_type - 1, 0, Constants.SHAPES.size() - 1)])


## Puts an arbitrary shape at the front of the queue. Used by Infection to push a Xenoblock in;
## the shape is any square matrix, so it rotates and kicks by its box size like anything else.
func force_next_shape(shape: Array) -> void:
	if shape.is_empty():
		return
	var piece = Piece.new()
	piece.shape = shape
	currentBag.push_front(piece)
	$UI/NextPieces.drawPieces(currentBag, nextBag)


## Shows or hides the upcoming blocks. Confusion obscures them.
func set_preview_visible(is_visible: bool) -> void:
	$UI/NextPieces.visible = is_visible


func newBag():
	var bagIndexes = [0,1,2,3,4,5,6]
	var newBagIndexes = bagIndexes.duplicate()
	newBagIndexes.shuffle()
	var bag = []
	while (!newBagIndexes.is_empty()):
		var piece = Piece.new()
		piece.shape = Constants.SHAPES[newBagIndexes.pop_back()]
		bag.append(piece)
	return bag

func drawGrid():
	Utilities.delete_children(self)
	for x in range(gridWidth):
		for y in range(vanishZone-1,gridHeight):
			var circle = Sprite2D.new()
			if (y == vanishZone - 1):
				circle.region_enabled = true
				circle.region_rect = Rect2(0,6,16,10)
				circle.position = Vector2(x*spriteSize + gridOffsetX,y*spriteSize + gridOffsetY + 16)
			else:
				circle.position = Vector2(x*spriteSize + gridOffsetX,y*spriteSize + gridOffsetY)
			circle.texture = BlockTextures.getTextureForColorIndex(grid[x][y])
			circle.scale = Vector2(2,2)
			circle.centered = false
			add_child(circle)
			if cellTag[x][y] != null and grid[x][y] != 0 and y >= vanishZone:
				_drawTag(cellTag[x][y], circle.position, circle)

func addPiece():
	for x in currentPiece.shape.size():
		for y in currentPiece.shape[0].size():
			if currentPiece.shape[x][y] != 0:
				grid[currentPiece.positionInGrid.x+x][currentPiece.positionInGrid.y+y] = currentPiece.shape[x][y]

# Called every frame. 'delta' is the elapsed time since the previous frame.
func _physics_process(delta):
	var sthHappened = false
	# RPG integration: Escape forfeits the battle rather than closing the game.
	if Input.is_action_just_pressed(TetrisControls.ACTION_CANCEL):
		_finish_battle(false)
		return
	if Input.is_action_just_pressed(TetrisControls.ACTION_MOVE_RIGHT):
		if canPieceMoveRight():
			movePieceInGrid(1,0)
			sthHappened = true
			actions += 1
		deltaSum = 0
		dasCounter = 0
	if Input.is_action_just_pressed(TetrisControls.ACTION_MOVE_LEFT):
		if canPieceMoveLeft():
			movePieceInGrid(-1,0)
			sthHappened = true
			actions += 1
		deltaSum = 0
		dasCounter = 0

	deltaSum += delta
	if (deltaSum > 2*delta) && (dasCounter>dasDelay):
		if Input.is_action_pressed(TetrisControls.ACTION_MOVE_RIGHT):
			if canPieceMoveRight():
				movePieceInGrid(1,0)
				sthHappened = true
				actions += 1
		if Input.is_action_pressed(TetrisControls.ACTION_MOVE_LEFT):
			if canPieceMoveLeft():
				movePieceInGrid(-1,0)
				sthHappened = true
				actions += 1
		deltaSum = 0
	dasCounter+=1
	if Input.is_action_pressed(TetrisControls.ACTION_SOFT_DROP):
			if canPieceMoveDown():
				movePieceInGrid(0,1)
				score += 1
				$UI/Score/ScoreNumber.text = str(score)
				sthHappened = true
			actions = 0
	if Input.is_action_just_pressed(TetrisControls.ACTION_HARD_DROP):	
		hardDropPiece()
		afterDrop()
		sthHappened = true
		timer=0
		actions = 0
	if Input.is_action_just_pressed(TetrisControls.ACTION_ROTATE_RIGHT) and rotation_locked:
		rotation_blocked.emit()
	if Input.is_action_just_pressed(TetrisControls.ACTION_ROTATE_LEFT) and rotation_locked:
		rotation_blocked.emit()
	if Input.is_action_just_pressed(TetrisControls.ACTION_ROTATE_RIGHT) and not rotation_locked:
		var kickValues = getPosibleRotation(Direction.CLOCKWISE)
		if kickValues != null:
			rotatePiece(Direction.CLOCKWISE, kickValues)
			piece_rotated.emit()
			sthHappened = true
			actions += 1
	if Input.is_action_just_pressed(TetrisControls.ACTION_ROTATE_LEFT) and not rotation_locked:
		var kickValues = getPosibleRotation(Direction.ANTICLOCKWISE)
		if kickValues != null:
			rotatePiece(Direction.ANTICLOCKWISE, kickValues)
			piece_rotated.emit()
			sthHappened = true
			actions += 1
	if Input.is_action_just_pressed(TetrisControls.ACTION_HOLD):
		if (!hasSwapped):
			deletePieceFromGrid()
			
			#Particle
			var particle = HoldParticle.instantiate()
			particle.setDestination($UI/Hold.position + $UI/Hold.size/2)
			particle.texture = currentPiece.getTextureForPiece()
			add_child(particle)
			particle.emit(Vector2(spriteSize*(currentPiece.positionInGrid.x + currentPiece.getShapeWithoutBorders().size()/2.0) + gridOffsetX ,spriteSize*(currentPiece.positionInGrid.y++ currentPiece.getShapeWithoutBorders()[0].size()/2.0) + gridOffsetY ))
			
			var heldPiece = $UI/Hold.swapPiece(currentPiece)
			if heldPiece:
				currentPiece = heldPiece
				spawnPiece()
			else:
				spawnFromBag()
				
			sthHappened = true
			hasSwapped = true
			actions = 0
	timer += delta
	if timer >= speed:
		if canPieceMoveDown():
			movePieceInGrid(0,1)
			actions=0
			sthHappened = true
		else:
			if $LockTimer.time_left == 0:
				$LockTimer.start()
		timer=0

	if (sthHappened):
		drawGrid()
		drawDroppingPoint()
	
func _on_LockTimer_timeout():
	if (actions > infinityValue) || (prevActions == actions):
		if !canPieceMoveDown():
			afterDrop()
			drawGrid()
			drawDroppingPoint()
	else:
		$LockTimer.start()
		prevActions = actions

func afterDrop():
	# RPG integration: remember which piece just locked before the reference is thrown away, so the
	# damage rules can tell a square clear from a line clear.
	var locked_piece: int = currentPiece.getColorIndex()
	_stampPiece()

	currentPiece = Piece.new()
	var cleared: int = checkAndClearFullLines()

	# RPG integration: report the clear so the battle can turn it into character attacks.
	if _lastFullLines > 0:
		cells_cleared.emit(_lastRemovedTags, _lastCracked, locked_piece)
	if cleared > 0:
		lines_cleared.emit(cleared, locked_piece)

	# One completed drop ends a Round.
	round_number += 1
	round_finished.emit(round_number)

	# RPG integration: topping out loses the battle instead of quitting the game.
	if (checkGameOver()):
		_finish_battle(false)
		return
	spawnFromBag()
	hasSwapped = false


## True when no blocks remain anywhere on the board, i.e. a perfect clear.
func isBoardEmpty() -> bool:
	for x in range(gridWidth):
		for y in range(gridHeight):
			if grid[x][y] != 0:
				return false
	return true

func drawDroppingPoint():
	deletePieceFromGrid()
	var droppingY = currentPiece.positionInGrid.y
	var foundDroppingLine = false

	while (!foundDroppingLine):
		for i in range(0,currentPiece.shape.size()):
			for j in range(currentPiece.shape[0].size()-1,-1,-1):
				if currentPiece.shape[i][j] != 0:
					if droppingY + j +1>=gridHeight:
						foundDroppingLine = true
						droppingY-=1
						break
					if (grid[currentPiece.positionInGrid.x + i][droppingY + j + 1] != 0):
						foundDroppingLine = true
						droppingY-=1
						break
		droppingY+=1
	addPiece()
	
	#draw shape with outline
	if droppingY >= vanishZone:
		for x in currentPiece.shape.size():
			for y in currentPiece.shape[0].size():
				if (currentPiece.shape[x][y] != 0) && (grid[currentPiece.positionInGrid.x + x][droppingY + y] == 0):
					var circle = Sprite2D.new()
					circle.position = Vector2(currentPiece.positionInGrid.x*spriteSize + x*spriteSize + gridOffsetX,droppingY*spriteSize+y*spriteSize + gridOffsetY)
					circle.texture = currentPiece.getTextureForPiece()
					circle.material = darkMaterial
					circle.scale = Vector2(2,2)
					circle.centered = false
					add_child(circle)
	
func hardDropPiece():
	while (canPieceMoveDown()):
		score += 2
		$UI/Score/ScoreNumber.text = str(score)
		movePieceInGrid(0,1)
	var particle = DropParticle.instantiate()
	particle.position.x = gridOffsetX + ((currentPiece.positionInGrid.x + currentPiece.shape.size()/float(2)))* spriteSize
	var pixelPosy = (currentPiece.positionInGrid.y+1)* spriteSize
	particle.position.y = (pixelPosy)/2 + gridOffsetY
	particle.setBoxRanges(Vector2(currentPiece.shape.size()/float(2)* spriteSize, pixelPosy/2 -spriteSize))
	particle.amount = pixelPosy/20
	match currentPiece.getColorIndex():
		1: particle.setColor(Color.RED)
		2: particle.setColor(Color.BLUE)
		3: particle.setColor(Color.YELLOW)
		4: particle.setColor(Color.CYAN)
		5: particle.setColor(Color.GREEN)
		6: particle.setColor(Color.FUCHSIA)
		7: particle.setColor(Color.ORANGE)
	add_child(particle)
	particle.emit()

func checkGameOver():
	for i in range (gridWidth):
		if grid[i][vanishZone-1] != 0:
			return true
	return false

# `scoring` false clears without touching score, lines or level: Junkdrop's lines are not the
# player's.
func checkAndClearFullLines(scoring: bool = true) -> int:
	var cleared = 0
	var cleared_rows: Array[int] = []
	var removed_tags: Array = []
	var cracked := 0
	for y in range(gridHeight):
		var fullLine = true
		for x in range(gridWidth):
			if grid[x][y] == 0:
				fullLine = false
				break;
		if fullLine:
			cleared_rows.append(y)
			# RPG integration: armored cells (Freeze) survive the clear, cracked. A line that kept
			# any of them stays where it is and does not count.
			var kept := 0
			for x in range(gridWidth):
				var tag = cellTag[x][y]
				if tag != null and tag.get("armor", 0) > 0:
					var crackedTag: Dictionary = tag.duplicate()
					crackedTag.armor = tag.armor - 1
					crackedTag.merge(tag.get("on_crack", {}), true)
					cellTag[x][y] = crackedTag
					kept += 1
					continue
				if tag != null:
					removed_tags.append(tag)
				grid[x][y] = 0
				cellPiece[x][y] = 0
				cellTag[x][y] = null
			cracked += kept
			if kept > 0:
				continue
			cleared+=1
			#Move everything down
			for j in range(y,0,-1):
				for i in range(gridWidth):
					if (grid[i][j] == 0) && (grid[i][j-1] != 0):
						grid[i][j] = grid[i][j-1]
						grid[i][j-1] = 0
						cellPiece[i][j] = cellPiece[i][j-1]
						cellPiece[i][j-1] = 0
						cellTag[i][j] = cellTag[i][j-1]
						cellTag[i][j-1] = null
			#Draw clear particle
			var particle = ClearParticle.instantiate()
			particle.position.x = gridOffsetX + spriteSize*gridWidth/2.0
			var pixelPosy = (y)* spriteSize
			particle.position.y = (pixelPosy) + gridOffsetY
			particle.setBoxRange(spriteSize*gridWidth/2.0)
			add_child(particle)
			particle.emit()
	_lastRemovedTags = removed_tags
	_lastCracked = cracked
	_lastFullLines = cleared_rows.size()
	# RPG integration: the board itself reacts to a clear, so a Tetris does not look like a single.
	for row in cleared_rows:
		_spawn_line_flash(row, float(cleared) / 4.0)

	#Scoring
	if cleared != 0 and scoring:
		var newScore
		match (cleared):
			1: newScore=100*level
			2: newScore=300*level
			3: newScore=500*level
			4: newScore=800*level
		score += newScore
		lines += cleared
		$UI/Score/ScoreNumber.text = str(score)
		$UI/Lines/LinesNumber.text = str(lines)
		clearedLines += cleared
		if (clearedLines >= 10):
			clearedLines = clearedLines-10
			level+=1
			_apply_fall_speed()
			$UI/Level/LevelNumber.text = str(level)
	return cleared

## The seconds between gravity steps, from the board's level plus anything combat has added.
func _apply_fall_speed() -> void:
	var effective := maxi(level + gravity_modifier, 1)
	speed = pow(0.8-(effective-1)*0.007, effective-1)


func movePieceInGrid(xMovement, yMovement):
	deletePieceFromGrid()
	#Write new position
	for x in range(0,currentPiece.shape.size()):
		for y in range(0,currentPiece.shape[0].size()):
			if currentPiece.shape[x][y] != 0:
				grid[x+xMovement+currentPiece.positionInGrid.x][y+yMovement+currentPiece.positionInGrid.y] = currentPiece.shape[x][y]
	currentPiece.positionInGrid.x = currentPiece.positionInGrid.x+xMovement
	currentPiece.positionInGrid.y = currentPiece.positionInGrid.y+yMovement
	
func spawnFromBag():
	if (!currentBag):
		currentBag = nextBag.duplicate()
		nextBag = newBag()
	currentPiece = currentBag.pop_front()
	spawnPiece()
	$UI/NextPieces.drawPieces(currentBag, nextBag)

func spawnPiece():
	# Pieces spawn in the hidden rows directly above the visible playfield.
	var spawnTop = vanishZone - 3
	var spawnIn = 1
	var startingX = (gridWidth - currentPiece.shape[0].size())/2
	for i in range(currentPiece.shape.size()):
		# Probe the same row the original did, clamped so a larger Xenoblock box cannot overrun it.
		var probe_row: int = mini(2, currentPiece.shape[i].size() - 1)
		if currentPiece.shape[i][probe_row] != 0 && grid[startingX + i][vanishZone] != 0:
			spawnIn = 0
			break;
	currentPiece.positionInGrid = Vector2(
		(gridWidth - currentPiece.shape[0].size())/2, spawnTop + spawnIn)
	currentPiece.rotationState = 0
	addPiece()

func canPieceMoveDown():
	for i in range(0,currentPiece.shape.size()):
		for j in range(currentPiece.shape[0].size()-1,-1,-1):
			if currentPiece.shape[i][j] != 0:
				if currentPiece.positionInGrid.y + j + 1 >= gridHeight:
					return false
				if grid[currentPiece.positionInGrid.x + i][currentPiece.positionInGrid.y + j + 1] != 0:
					return false
				else: break
	return true
	
func canPieceMoveRight():
	for j in currentPiece.shape[0].size():
		for i in range (currentPiece.shape.size()-1,-1,-1):
			if currentPiece.shape[i][j] != 0:
				if currentPiece.positionInGrid.x + i + 1 >= gridWidth:
					return false
				if grid[currentPiece.positionInGrid.x + i +1][currentPiece.positionInGrid.y + j] != 0:
					return false
				else: break
	return true

func canPieceMoveLeft():
	for j in currentPiece.shape[0].size():
		for i in currentPiece.shape.size():
			if currentPiece.shape[i][j] != 0:
				if currentPiece.positionInGrid.x + i <= 0:
					return false
				if grid[currentPiece.positionInGrid.x + i -1][currentPiece.positionInGrid.y + j] != 0:
					return false
				else: break
	return true

func rotatePiece(direction, kickValues: Vector2):
	deletePieceFromGrid()
	var newShape = MatrixOperations.invert2DMatrix(currentPiece.shape)
	if (direction == Direction.CLOCKWISE):
		newShape = MatrixOperations.swap2DMatrixColumns(newShape)
		currentPiece.rotationState = (currentPiece.rotationState+1)%4
	else:
		newShape = MatrixOperations.swap2DMatrixRows(newShape)
		currentPiece.rotationState = (currentPiece.rotationState+3)%4 # +3 mod 4 goes to the left (0 1<--(2) 3)
	currentPiece.shape = newShape
	currentPiece.positionInGrid += kickValues
	addPiece()

func getPosibleRotation(direction):
	var newShape = MatrixOperations.invert2DMatrix(currentPiece.shape)
	if (direction == Direction.CLOCKWISE):
		newShape = MatrixOperations.swap2DMatrixColumns(newShape)
	else:
		newShape = MatrixOperations.swap2DMatrixRows(newShape)
	
	var rotationState = currentPiece.rotationState
	# rotation state for 0>>1 is the same as 1>>0 but negative, 
	# so if anticlowise we go to the next state (0 to 1) by adding 3 and modding by 4
	if (direction == Direction.ANTICLOCKWISE):
		rotationState = (rotationState+3)%4
	
	var rotationArray
	if (currentPiece.shape.size() == 4): #Check for I and O shapes
		rotationArray = Constants.KICK_TABLE_I[rotationState]
	else:
		rotationArray = Constants.KICK_TABLE[rotationState]
	
	for r in rotationArray.size():
		var kickValues = rotationArray[r]
		if (direction == Direction.ANTICLOCKWISE):
			kickValues = -kickValues
		var newPosition = currentPiece.positionInGrid + kickValues
		var canRotate = true
		deletePieceFromGrid()
		for i in newShape.size():
			for j in newShape[i].size():
				if (newShape[i][j]) != 0:
					#Check borders
					if (newPosition.x + i < 0) || (newPosition.x + i >= gridWidth):
						addPiece()
						canRotate = false
						break
					if (newPosition.y + j + 1 > gridHeight):
						addPiece()
						canRotate = false
						break
					if (grid[newPosition.x + i][newPosition.y + j] != 0):
						addPiece()
						canRotate = false
						break
		addPiece()
		if canRotate:
			return kickValues
	return null

func deletePieceFromGrid():
	#Delete old position
	for x in currentPiece.shape.size():
		for y in currentPiece.shape[0].size():
			if currentPiece.shape[x][y] != 0:
				grid[x+currentPiece.positionInGrid.x][y+currentPiece.positionInGrid.y] = 0
	


# --- RPG integration: per-cell state ----------------------------------------

# Gives the piece that just locked an id of its own, so effects can find it again later.
func _stampPiece() -> void:
	_lastPieceId += 1
	for x in currentPiece.shape.size():
		for y in currentPiece.shape[0].size():
			if currentPiece.shape[x][y] != 0:
				cellPiece[currentPiece.positionInGrid.x + x][currentPiece.positionInGrid.y + y] = _lastPieceId


## Ids of the locked pieces with at least one cell on the visible board. With `untagged_only`,
## only pieces none of whose cells carry a tag.
func getLockedPieces(untagged_only: bool = false) -> Array[int]:
	var ids: Array[int] = []
	var tagged: Array[int] = []
	for x in range(gridWidth):
		for y in range(vanishZone, gridHeight):
			var id: int = cellPiece[x][y]
			if id == 0 or grid[x][y] == 0:
				continue
			if cellTag[x][y] != null and id not in tagged:
				tagged.append(id)
			if id not in ids:
				ids.append(id)
	if untagged_only:
		return ids.filter(func(id: int) -> bool: return id not in tagged)
	return ids


## Puts `tag` on every cell of a locked piece, replacing what was there. Returns the tag's id, or 0
## if the piece has no cells left.
func tagPiece(pieceId: int, tag: Dictionary) -> int:
	_lastTagId += 1
	tag.id = _lastTagId
	var tagged := 0
	for x in range(gridWidth):
		for y in range(gridHeight):
			if cellPiece[x][y] == pieceId and grid[x][y] != 0:
				cellTag[x][y] = tag
				tagged += 1
	return _lastTagId if tagged > 0 else 0


## Every distinct tag on the board, keyed by id. Cracked cells carry their own copy, so one effect
## can be spread over several Dictionaries under the same id; any one of them is returned.
func getTags() -> Dictionary:
	var tags := {}
	for x in range(gridWidth):
		for y in range(gridHeight):
			if cellTag[x][y] != null:
				tags[cellTag[x][y].id] = cellTag[x][y]
	return tags


## Sets `key` to `value` on every cell carrying tag `tagId`, including cracked copies.
func setTagValue(tagId: int, key: String, value) -> void:
	for x in range(gridWidth):
		for y in range(gridHeight):
			if cellTag[x][y] != null and cellTag[x][y].id == tagId:
				cellTag[x][y][key] = value


## Takes tag `tagId` off its cells and leaves the blocks.
func removeTag(tagId: int) -> void:
	for x in range(gridWidth):
		for y in range(gridHeight):
			if cellTag[x][y] != null and cellTag[x][y].id == tagId:
				cellTag[x][y] = null


## Removes every cell carrying tag `tagId`, leaving holes; nothing above falls. Returns the cells
## removed, so effects can be drawn where they were.
func removeTaggedCells(tagId: int) -> Array[Vector2i]:
	var removed: Array[Vector2i] = []
	for x in range(gridWidth):
		for y in range(gridHeight):
			if cellTag[x][y] != null and cellTag[x][y].id == tagId:
				grid[x][y] = 0
				cellPiece[x][y] = 0
				cellTag[x][y] = null
				removed.append(Vector2i(x, y))
	return removed


## Position of a cell's centre in this node's space.
func cellToLocal(cell: Vector2i) -> Vector2:
	return Vector2(gridOffsetX + (cell.x + 0.5)*spriteSize, gridOffsetY + (cell.y + 0.5)*spriteSize)


## Drops `shape` onto the board as though it had been played, for the Junkdrop effect: a random
## rotation and column among those where it lands fully inside the visible playfield, so junk can
## never top the board out by itself. The piece still falling is never landed on or overlapped.
## Lines it completes clear, but report nothing: junk makes no attack and is not a Round. Returns
## the cells it landed on, or an empty array when there was nowhere safe to put it.
func dropJunk(shape: Array) -> Array[Vector2i]:
	var active: Array[Vector2i] = []
	var pieceInGrid: bool = currentPiece != null and currentPiece.shape != null
	if pieceInGrid:
		for x in currentPiece.shape.size():
			for y in currentPiece.shape[0].size():
				if currentPiece.shape[x][y] != 0:
					active.append(Vector2i(currentPiece.positionInGrid.x + x, currentPiece.positionInGrid.y + y))
		deletePieceFromGrid()

	var landings: Array = []
	var rotated := shape
	for turn in 4:
		for left in range(-rotated.size(), gridWidth):
			var cells := _landJunk(rotated, left, active)
			if not cells.is_empty():
				landings.append([rotated, cells])
		rotated = _rotateShape(rotated)

	var placed: Array[Vector2i] = []
	if not landings.is_empty():
		var pick: Array = landings.pick_random()
		_lastPieceId += 1
		for cell: Vector2i in pick[1]:
			grid[cell.x][cell.y] = _colorOf(pick[0])
			cellPiece[cell.x][cell.y] = _lastPieceId
			placed.append(cell)
		checkAndClearFullLines(false)

	if pieceInGrid:
		addPiece()
	return placed


# Where `shape` comes to rest dropped straight down with its box's left edge at column `left`, or
# nothing if it would not fit, would rest above the visible playfield, or would end up inside
# `avoid`. It falls through `avoid` (the falling piece) rather than landing on it, so it can never be
# left floating once that piece moves away.
func _landJunk(shape: Array, left: int, avoid: Array[Vector2i]) -> Array[Vector2i]:
	var offsets: Array[Vector2i] = []
	for x in shape.size():
		for y in shape[0].size():
			if shape[x][y] != 0:
				offsets.append(Vector2i(x, y))
	var top := 0
	if not _junkFits(offsets, left, top):
		return []
	while _junkFits(offsets, left, top + 1):
		top += 1
	var cells: Array[Vector2i] = []
	for offset in offsets:
		var cell := Vector2i(left + offset.x, top + offset.y)
		if cell.y < vanishZone or cell in avoid:
			return []
		cells.append(cell)
	return cells


func _junkFits(offsets: Array[Vector2i], left: int, top: int) -> bool:
	for offset in offsets:
		var cell := Vector2i(left + offset.x, top + offset.y)
		if cell.x < 0 or cell.x >= gridWidth or cell.y < 0 or cell.y >= gridHeight:
			return false
		if grid[cell.x][cell.y] != 0:
			return false
	return true


func _rotateShape(shape: Array) -> Array:
	var n := shape.size()
	var out := []
	for x in n:
		out.append([])
		for y in n:
			out[x].append(shape[y][n - 1 - x])
	return out


func _colorOf(shape: Array) -> int:
	for column in shape:
		for value in column:
			if value != 0:
				return value
	return 1


## Redraws the board after something outside it changed cells.
func refresh() -> void:
	drawGrid()
	if currentPiece != null and currentPiece.shape != null:
		drawDroppingPoint()


# Draws what a tag looks like over one cell, from the keys documented on [member cellTag].
func _drawTag(tag: Dictionary, topLeft: Vector2, block: Sprite2D) -> void:
	if tag.has("tint"):
		block.modulate = tag.tint
	if tag.has("overlay"):
		var cover := ColorRect.new()
		cover.color = tag.overlay
		cover.size = Vector2(spriteSize, spriteSize)
		cover.position = topLeft
		cover.mouse_filter = Control.MOUSE_FILTER_IGNORE
		cover.z_index = 1
		add_child(cover)
	match tag.get("pattern", ""):
		"crack":
			var line := Line2D.new()
			line.width = 2.0
			line.default_color = Color(1, 1, 1, 0.9)
			for p in [Vector2(0.2, 0.1), Vector2(0.45, 0.45), Vector2(0.3, 0.6), Vector2(0.75, 0.9)]:
				line.add_point(topLeft + p*spriteSize)
			line.z_index = 1
			add_child(line)
		"spikes":
			var spikes := Polygon2D.new()
			var side := float(spriteSize)
			var t := side*0.3
			spikes.polygon = PackedVector2Array([
				Vector2(0, 0), Vector2(t, 0), Vector2(0, t),
				Vector2(side, 0), Vector2(side, t), Vector2(side - t, 0),
				Vector2(side, side), Vector2(side - t, side), Vector2(side, side - t),
				Vector2(0, side), Vector2(0, side - t), Vector2(t, side),
			])
			spikes.polygons = [
				PackedInt32Array([0, 1, 2]), PackedInt32Array([3, 4, 5]),
				PackedInt32Array([6, 7, 8]), PackedInt32Array([9, 10, 11]),
			]
			spikes.color = tag.get("pattern_color", Color(0.2, 0.95, 0.35))
			spikes.position = topLeft
			spikes.z_index = 1
			add_child(spikes)
	if tag.has("label"):
		var text := Label.new()
		text.text = str(tag.label)
		text.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		text.add_theme_font_size_override("font_size", 16)
		text.add_theme_color_override("font_outline_color", Color.BLACK)
		text.add_theme_constant_override("outline_size", 6)
		text.mouse_filter = Control.MOUSE_FILTER_IGNORE
		# The board's own readout font; the project default is a pixel font that turns 5 into S.
		text.theme = $UI.theme
		text.z_index = 1
		add_child(text)
		# Centred by hand: a Label grows to its font's height, which with the board's theme is
		# taller than a cell, so its own vertical centring would sit the number on the cell below.
		var height := text.get_minimum_size().y
		text.size = Vector2(spriteSize, height)
		text.position = topLeft + Vector2(0, (spriteSize - height)/2.0)
