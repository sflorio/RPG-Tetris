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
		for x in gridWidth:
			grid[x][y] = 0 if x == gap else randi_range(1, 7)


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

	currentPiece = Piece.new()
	var cleared: int = checkAndClearFullLines()

	# RPG integration: report the clear so the battle can turn it into character attacks.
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

func checkAndClearFullLines() -> int:
	var cleared = 0
	var cleared_rows: Array[int] = []
	for y in range(gridHeight):
		var fullLine = true
		for x in range(gridWidth):
			if grid[x][y] == 0:
				fullLine = false
				break;
		if fullLine:
			cleared+=1
			cleared_rows.append(y)
			#Clear line
			for x in range(gridWidth):
				grid[x][y] = 0
			#Move everything down
			for j in range(y,0,-1):
				for i in range(gridWidth):
					if (grid[i][j] == 0) && (grid[i][j-1] != 0):
						grid[i][j] = grid[i][j-1]
						grid[i][j-1] = 0
			#Draw clear particle
			var particle = ClearParticle.instantiate()
			particle.position.x = gridOffsetX + spriteSize*gridWidth/2.0
			var pixelPosy = (y)* spriteSize
			particle.position.y = (pixelPosy) + gridOffsetY
			particle.setBoxRange(spriteSize*gridWidth/2.0)
			add_child(particle)
			particle.emit()
	# RPG integration: the board itself reacts to a clear, so a Tetris does not look like a single.
	for row in cleared_rows:
		_spawn_line_flash(row, float(cleared) / 4.0)

	#Scoring
	if cleared != 0:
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
	
