class_name RandomLevelGenerator
extends RefCounted
## 随机关卡生成器。
##
## 种子格式固定为 8 位数字或大写字母（0-9、A-Z）。同一版本下，相同种子必然生成
## 完全相同的地图、箱子、目标点、人物位置和「对应放置」设置。
##
## 生成算法：先构造“全部箱子都在目标点上”的已通关状态，再随机执行反向拉箱
## （每次把箱子朝玩家方向拉一格，同时人物后退一格）。每一步反向拉箱都严格对应
## 一个合法的正向推箱，因此最终得到的初始局面一定可解；开启「对应放置」时，
## 每个箱子也必然能回到自己编号对应的目标点。整个生成过程不调用求解器，耗时
## 通常在 1 毫秒左右。

const SEED_LENGTH := 8
const SEED_ALPHABET := "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ"
const MAX_ATTEMPTS := 24
const MIN_WIDTH := 8
const MAX_WIDTH := 11
const MIN_HEIGHT := 8
const MAX_HEIGHT := 11
const MIN_BOXES := 2
const MAX_BOXES := 5
const MIN_FLOOR_CELLS := 20
const MAX_PILLAR_CLUSTERS := 4
const MATCHING_CHANCE := 0.35
const ATTEMPT_SEED_STEP := 0x9E3779B1
const DIRS: Array[Vector2i] = [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]
const PILLAR_SHAPES: Array = [
	[[0, 0]],
	[[0, 0], [1, 0]],
	[[0, 0], [0, 1]],
	[[0, 0], [1, 0], [0, 1], [1, 1]],
	[[0, 0], [1, 0], [2, 0]],
	[[0, 0], [0, 1], [0, 2]],
	[[0, 0], [1, 0], [1, 1], [2, 1]],
	[[0, 0], [0, 1], [1, 1], [1, 2]],
]


# ---------------------------------------------------------------------------
# 种子工具
# ---------------------------------------------------------------------------

static func normalize_seed(raw: String) -> String:
	## 供输入框使用：转大写并只保留 0-9、A-Z，最多取前 8 位。
	var out := ""
	for i in raw.length():
		var ch := raw[i].to_upper()
		if SEED_ALPHABET.find(ch) >= 0:
			out += ch
			if out.length() == SEED_LENGTH:
				break
	return out


static func is_valid_seed(raw: String) -> bool:
	## 严格校验：必须恰好 8 位，且只包含数字或大写字母。
	if raw.length() != SEED_LENGTH:
		return false
	for i in raw.length():
		if SEED_ALPHABET.find(raw[i]) < 0:
			return false
	return true


static func random_seed() -> String:
	## 生成一个新的随机种子（可能重复，但 36^8 种组合下碰撞概率极低）。
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	var out := ""
	for _i in SEED_LENGTH:
		out += SEED_ALPHABET[rng.randi_range(0, SEED_ALPHABET.length() - 1)]
	return out


static func seed_to_number(raw: String) -> int:
	## 把 8 位 36 进制种子转成整数（36^8 ≈ 2.82e12，远小于 64 位整数上限）。
	var value := 0
	for i in raw.length():
		value = value * SEED_ALPHABET.length() + SEED_ALPHABET.find(raw[i])
	return value


# ---------------------------------------------------------------------------
# 生成入口
# ---------------------------------------------------------------------------

static func generate(seed_text: String) -> LevelData:
	## 由种子生成关卡。种子非法时返回 null；合法种子始终返回可解且完整的关卡。
	if not is_valid_seed(seed_text):
		return null
	var base := seed_to_number(seed_text)
	var best: LevelData = null
	var best_pushes := 0
	for attempt in MAX_ATTEMPTS:
		var rng := _rng_for_attempt(base, attempt)
		var result := _build_attempt(seed_text, rng)
		if result.is_empty():
			continue
		var lv: LevelData = result["level"]
		var pushes := int(result["pushes"])
		var target := int(result["target_pushes"])
		if pushes >= target:
			return lv
		# 反向拉箱提前卡住时保留走得最远的一次，所有尝试都失败时仍可返回一个可解关卡。
		if pushes > best_pushes:
			best = lv
			best_pushes = pushes
	if best != null:
		return best
	# 理论上到不了这里；保留一个手工验证过的静态后备关卡，保证任何合法种子都不会失败。
	return _fallback_level(seed_text)


static func _rng_for_attempt(base_value: int, attempt: int) -> RandomNumberGenerator:
	var rng := RandomNumberGenerator.new()
	rng.seed = base_value + attempt * ATTEMPT_SEED_STEP
	return rng


# ---------------------------------------------------------------------------
# 单次尝试
# ---------------------------------------------------------------------------

static func _build_attempt(seed_text: String, rng: RandomNumberGenerator) -> Dictionary:
	var width := rng.randi_range(MIN_WIDTH, MAX_WIDTH)
	var height := rng.randi_range(MIN_HEIGHT, MAX_HEIGHT)
	var level := LevelData.new(width, height, LevelData.WALL)
	for y in range(1, height - 1):
		for x in range(1, width - 1):
			level.set_tile_value(x, y, LevelData.FLOOR)

	_carve_pillars(level, rng)
	var floor_cells := _floor_cells(level)
	if floor_cells.size() < MIN_FLOOR_CELLS:
		return {}
	var max_boxes := clampi(floor_cells.size() / 10, MIN_BOXES, MAX_BOXES)
	var box_count := rng.randi_range(MIN_BOXES, max_boxes)
	var matching := rng.randf() < MATCHING_CHANCE
	var target_pushes := rng.randi_range(8, 14) + (box_count - 2) * 2
	return _compose_level(level, rng, seed_text, box_count, target_pushes, matching, floor_cells)


static func _carve_pillars(level: LevelData, rng: RandomNumberGenerator) -> void:
	## 在房间内部随机放置 1–4 组墙柱；每次放置后检查剩余地板仍连通且数量足够。
	var width := level.width
	var height := level.height
	var interior := (width - 2) * (height - 2)
	var min_floor := maxi(MIN_FLOOR_CELLS, int(float(interior) * 0.55))
	var clusters := rng.randi_range(1, MAX_PILLAR_CLUSTERS)
	for _i in clusters:
		var shape: Array = PILLAR_SHAPES[rng.randi_range(0, PILLAR_SHAPES.size() - 1)]
		var shape_w := 0
		var shape_h := 0
		for cell in shape:
			shape_w = maxi(shape_w, int(cell[0]) + 1)
			shape_h = maxi(shape_h, int(cell[1]) + 1)
		if shape_w > width - 2 or shape_h > height - 2:
			continue
		var ox := rng.randi_range(1, width - 1 - shape_w)
		var oy := rng.randi_range(1, height - 1 - shape_h)
		var cells: Array[Vector2i] = []
		var fits := true
		for cell in shape:
			var p := Vector2i(ox + int(cell[0]), oy + int(cell[1]))
			if level.get_tile(p.x, p.y) != LevelData.FLOOR:
				fits = false
				break
			cells.append(p)
		if not fits:
			continue
		for p in cells:
			level.set_tile_value(p.x, p.y, LevelData.WALL)
		var remaining := _floor_cells(level).size()
		if remaining < min_floor or not _floor_connected(level):
			for p in cells:
				level.set_tile_value(p.x, p.y, LevelData.FLOOR)


static func _compose_level(level: LevelData, rng: RandomNumberGenerator, seed_text: String, box_count: int, target_pushes: int, matching: bool, floor_cells: Array) -> Dictionary:
	## 选目标点 → 选人物起点 → 反向拉箱 → 写回箱子初始位置和人物位置。
	# 目标点优先选至少有两个相邻地板的格子，避免一放上去就彻底动不了的死角。
	var candidates: Array = []
	for p in floor_cells:
		var neighbors := 0
		for d in DIRS:
			if level.get_tile(p.x + d.x, p.y + d.y) == LevelData.FLOOR:
				neighbors += 1
		if neighbors >= 2:
			candidates.append(p)
	if candidates.size() < box_count:
		candidates = floor_cells.duplicate()
	_fisher_yates(candidates, rng)
	var targets: Array = candidates.slice(0, box_count)
	targets.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		if a.y != b.y:
			return a.y < b.y
		return a.x < b.x
	)

	# 箱子一开始全部放在目标点上（已通关状态），每个箱子记录自己对应的目标编号。
	var boxes_pos: Array = []
	for t in targets:
		boxes_pos.append(t)
	var occupied_cells: Dictionary = {}
	for b in boxes_pos:
		occupied_cells[b] = true
	var free_cells: Array = []
	for p in floor_cells:
		if not occupied_cells.has(p):
			free_cells.append(p)
	if free_cells.is_empty():
		return {}
	var player_pos: Vector2i = free_cells[rng.randi_range(0, free_cells.size() - 1)]

	var pushes_done := 0
	var last_box := -1
	var last_from := Vector2i(-1, -1)
	for _step in target_pushes:
		var moves := _legal_pull_moves(level, boxes_pos, player_pos)
		if moves.is_empty():
			break
		# 尽量不立刻把同一个箱子拉回原位，避免无意义的两步循环。
		var choices: Array = []
		for mv in moves:
			if int(mv["box"]) == last_box and mv["to"] == last_from:
				continue
			choices.append(mv)
		if choices.is_empty():
			choices = moves
		var chosen: Dictionary = choices[rng.randi_range(0, choices.size() - 1)]
		var bi := int(chosen["box"])
		last_box = bi
		last_from = boxes_pos[bi]
		boxes_pos[bi] = chosen["to"]
		player_pos = chosen["player"]
		pushes_done += 1

	if pushes_done <= 0:
		return {}

	for i in targets.size():
		level.targets.append({"pos": targets[i], "group": i + 1})
	level.matching = false
	# 箱子按编号对应各自出发的目标点，之后无论怎么拉都保留编号。
	for i in boxes_pos.size():
		level.boxes.append({"pos": boxes_pos[i], "group": i + 1})
	if matching:
		level.set_matching(true)

	# 人物起点可以在当前可达区域内任意挑选，不必紧贴最后一个被拉的箱子。
	var reachable := _reachable_cells(level, boxes_pos, player_pos)
	var final_boxes: Dictionary = {}
	for b in boxes_pos:
		final_boxes[b] = true
	var reachable_free: Array = []
	for y in level.height:
		for x in level.width:
			var p := Vector2i(x, y)
			if reachable[y * level.width + x] != 0 and not final_boxes.has(p):
				reachable_free.append(p)
	if reachable_free.is_empty():
		return {}
	level.player = reachable_free[rng.randi_range(0, reachable_free.size() - 1)]
	level.level_seed = seed_text

	if _is_solved(level) or not level.validate().is_empty():
		return {}
	return {"level": level, "pushes": pushes_done, "target_pushes": target_pushes}


static func _is_solved(level: LevelData) -> bool:
	for t in level.targets:
		var bi := level.box_index_at(t["pos"].x, t["pos"].y)
		if bi < 0:
			return false
		if level.matching and int(level.boxes[bi]["group"]) != int(t["group"]):
			return false
	return level.boxes.size() == level.targets.size()


# ---------------------------------------------------------------------------
# 反向拉箱与地图工具
# ---------------------------------------------------------------------------

static func _reachable_cells(level: LevelData, boxes_pos: Array, start: Vector2i) -> PackedByteArray:
	## 从人物当前位置出发、避开箱子的四方向可达区域。
	var width := level.width
	var height := level.height
	var visited := PackedByteArray()
	visited.resize(width * height)
	visited.fill(0)
	if not level.in_bounds(start.x, start.y) or level.get_tile(start.x, start.y) != LevelData.FLOOR:
		return visited
	var occupied := PackedByteArray()
	occupied.resize(width * height)
	occupied.fill(0)
	for b in boxes_pos:
		occupied[b.y * width + b.x] = 1
	visited[start.y * width + start.x] = 1
	var queue: Array[int] = [start.y * width + start.x]
	var head := 0
	while head < queue.size():
		var idx := queue[head]
		head += 1
		var x := idx % width
		var y := idx / width
		for d in DIRS:
			var nx := x + d.x
			var ny := y + d.y
			if nx < 0 or ny < 0 or nx >= width or ny >= height:
				continue
			var ni := ny * width + nx
			if visited[ni] != 0 or occupied[ni] != 0:
				continue
			if level.get_tile(nx, ny) != LevelData.FLOOR:
				continue
			visited[ni] = 1
			queue.append(ni)
	return visited


static func _legal_pull_moves(level: LevelData, boxes_pos: Array, player_pos: Vector2i) -> Array:
	## 反向拉箱合法条件：
	## 箱子在 Y，方向 d 表示把箱子从 Y 拉到 X=Y+d，人物移动到 P=X+d。
	## 要求 X 在人物当前可达区域内（人物能走到箱子要去的格子），且 P 是空地板。
	var width := level.width
	var height := level.height
	var reachable := _reachable_cells(level, boxes_pos, player_pos)
	var occupied := PackedByteArray()
	occupied.resize(width * height)
	occupied.fill(0)
	for b in boxes_pos:
		occupied[b.y * width + b.x] = 1
	var moves: Array = []
	for bi in boxes_pos.size():
		var y: Vector2i = boxes_pos[bi]
		for d in DIRS:
			var x := y + d
			var p := x + d
			if not level.in_bounds(x.x, x.y) or level.get_tile(x.x, x.y) != LevelData.FLOOR:
				continue
			if occupied[x.y * width + x.x] != 0 or reachable[x.y * width + x.x] == 0:
				continue
			if not level.in_bounds(p.x, p.y) or level.get_tile(p.x, p.y) != LevelData.FLOOR:
				continue
			if occupied[p.y * width + p.x] != 0:
				continue
			moves.append({"box": bi, "to": x, "player": p})
	return moves


static func _floor_cells(level: LevelData) -> Array:
	var out: Array = []
	for y in level.height:
		for x in level.width:
			if level.get_tile(x, y) == LevelData.FLOOR:
				out.append(Vector2i(x, y))
	return out


static func _floor_connected(level: LevelData) -> bool:
	var total := 0
	var start := Vector2i(-1, -1)
	for y in level.height:
		for x in level.width:
			if level.get_tile(x, y) == LevelData.FLOOR:
				total += 1
				if start.x < 0:
					start = Vector2i(x, y)
	if total <= 1:
		return total == 1
	var width := level.width
	var height := level.height
	var visited := PackedByteArray()
	visited.resize(width * height)
	visited.fill(0)
	visited[start.y * width + start.x] = 1
	var queue: Array[int] = [start.y * width + start.x]
	var head := 0
	var seen := 1
	while head < queue.size():
		var idx := queue[head]
		head += 1
		var x := idx % width
		var y := idx / width
		for d in DIRS:
			var nx := x + d.x
			var ny := y + d.y
			if nx < 0 or ny < 0 or nx >= width or ny >= height:
				continue
			var ni := ny * width + nx
			if visited[ni] != 0 or level.get_tile(nx, ny) != LevelData.FLOOR:
				continue
			visited[ni] = 1
			seen += 1
			queue.append(ni)
	return seen == total


static func _fisher_yates(arr: Array, rng: RandomNumberGenerator) -> void:
	for i in range(arr.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var tmp: Variant = arr[i]
		arr[i] = arr[j]
		arr[j] = tmp


# ---------------------------------------------------------------------------
# 静态后备关卡（所有随机尝试都异常时的保底，手工验证可解）
# ---------------------------------------------------------------------------

static func _fallback_level(seed_text: String) -> LevelData:
	var level := LevelData.new(9, 9, LevelData.WALL)
	for y in range(1, 8):
		for x in range(1, 8):
			level.set_tile_value(x, y, LevelData.FLOOR)
	level.targets = [
		{"pos": Vector2i(3, 4), "group": 1},
		{"pos": Vector2i(5, 4), "group": 2},
	]
	level.boxes = [
		{"pos": Vector2i(2, 6), "group": 1},
		{"pos": Vector2i(4, 6), "group": 2},
	]
	level.player = Vector2i(2, 7)
	level.set_matching(true)
	level.level_seed = seed_text
	return level
