class_name GameState
extends RefCounted
## 一局推箱子的纯逻辑状态，不依赖任何界面节点。
## 支持普通模式（任意箱子进任意目标点）与对应模式（箱子只能进同编号目标点）。

const VOID := LevelData.VOID
const FLOOR := LevelData.FLOOR
const WALL := LevelData.WALL

var width: int = 0
var height: int = 0
var tiles: PackedByteArray = PackedByteArray()
var matching: bool = false
var start_player: Vector2i = Vector2i(-1, -1)
var player: Vector2i = Vector2i(-1, -1)
var boxes: Array[Vector2i] = []
var box_groups: PackedInt32Array = PackedInt32Array()
var targets: Array[Vector2i] = []
var target_groups: PackedInt32Array = PackedInt32Array()

var steps: int = 0
var pushes: int = 0
var solved: bool = false
var history: Array = []

var _start_boxes: Array[Vector2i] = []
var _box_lookup: Dictionary = {}    # Vector2i -> box index
var _target_lookup: Dictionary = {} # Vector2i -> target index


func _init(source: LevelData = null) -> void:
	if source != null:
		setup(source)


func setup(source: LevelData) -> void:
	width = source.width
	height = source.height
	tiles = source.tiles.duplicate()
	matching = source.matching
	start_player = source.player
	boxes.clear()
	box_groups.clear()
	targets.clear()
	target_groups.clear()
	for b in source.boxes:
		boxes.append(b["pos"])
		box_groups.append(int(b["group"]))
	for t in source.targets:
		targets.append(t["pos"])
		target_groups.append(int(t["group"]))
	_start_boxes = boxes.duplicate()
	reset()


func reset() -> void:
	player = start_player
	boxes = _start_boxes.duplicate()
	steps = 0
	pushes = 0
	history.clear()
	_rebuild_lookups()
	solved = compute_solved()


func _rebuild_lookups() -> void:
	_box_lookup.clear()
	for i in boxes.size():
		_box_lookup[boxes[i]] = i
	_target_lookup.clear()
	for i in targets.size():
		_target_lookup[targets[i]] = i


func in_bounds(p: Vector2i) -> bool:
	return p.x >= 0 and p.y >= 0 and p.x < width and p.y < height


func tile_at(p: Vector2i) -> int:
	if not in_bounds(p):
		return VOID
	return tiles[p.y * width + p.x]


func is_passable(p: Vector2i) -> bool:
	return tile_at(p) == FLOOR


func box_index_at(p: Vector2i) -> int:
	return int(_box_lookup.get(p, -1))


func has_box_at(p: Vector2i) -> bool:
	return _box_lookup.has(p)


func has_target_at(p: Vector2i) -> bool:
	return _target_lookup.has(p)


func target_index_at(p: Vector2i) -> int:
	return int(_target_lookup.get(p, -1))


func box_satisfied(box_index: int) -> bool:
	## 某箱子当前是否压在它「应该进入」的目标点上。
	if box_index < 0 or box_index >= boxes.size():
		return false
	var ti := target_index_at(boxes[box_index])
	if ti < 0:
		return false
	if matching:
		return box_groups[box_index] == target_groups[ti]
	return true


func compute_solved() -> bool:
	if boxes.size() != targets.size() or targets.is_empty():
		return false
	for i in targets.size():
		var bi := box_index_at(targets[i])
		if bi < 0:
			return false
		if matching and box_groups[bi] != target_groups[i]:
			return false
	return true


func try_move(dir: Vector2i) -> Dictionary:
	## 尝试向 dir 移动一步。返回事件信息供界面使用。
	var result := {"moved": false, "pushed": false, "box_index": -1, "box_from": Vector2i.ZERO, "box_to": Vector2i.ZERO, "solved": solved}
	if dir == Vector2i.ZERO:
		return result
	var next := player + dir
	if not is_passable(next):
		return result
	var bi := box_index_at(next)
	var old_player := player
	if bi >= 0:
		var beyond := next + dir
		if not is_passable(beyond) or has_box_at(beyond):
			return result
		# 记录撤销信息
		history.append({"player": old_player, "box_index": bi, "box_from": next, "box_to": beyond})
		_box_lookup.erase(next)
		_box_lookup[beyond] = bi
		boxes[bi] = beyond
		player = next
		steps += 1
		pushes += 1
		solved = compute_solved()
		result["moved"] = true
		result["pushed"] = true
		result["box_index"] = bi
		result["box_from"] = next
		result["box_to"] = beyond
		result["solved"] = solved
		return result
	history.append({"player": old_player, "box_index": -1, "box_from": Vector2i.ZERO, "box_to": Vector2i.ZERO})
	player = next
	steps += 1
	result["moved"] = true
	result["solved"] = solved
	return result


func undo() -> bool:
	if history.is_empty():
		return false
	var entry: Dictionary = history.pop_back()
	var bi: int = entry["box_index"]
	if bi >= 0:
		var box_from: Vector2i = entry["box_from"]
		var box_to: Vector2i = entry["box_to"]
		_box_lookup.erase(box_to)
		_box_lookup[box_from] = bi
		boxes[bi] = box_from
		pushes = maxi(0, pushes - 1)
	player = entry["player"]
	steps = maxi(0, steps - 1)
	solved = compute_solved()
	return true


func can_undo() -> bool:
	return not history.is_empty()
