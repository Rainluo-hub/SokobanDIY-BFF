class_name LevelData
extends RefCounted
## 推箱子关卡数据模型。
## 网格内保存 虚空 / 地板 / 墙 三种地形；箱子与目标点各自带一个配对编号（group）。
## 关闭「对应放置」时编号不参与判定；开启后，箱子只能进入相同编号的目标点。

const VOID := 0
const FLOOR := 1
const WALL := 2
const MAX_SIZE := 64
const FORMAT_VERSION := 1
const SEED_LENGTH := 8
const SEED_ALPHABET := "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ"

var id: String = ""
var name: String = ""
var description: String = ""
var level_seed: String = ""  # 随机关卡种子；手工关卡为空字符串
var builtin: bool = false
var order: int = 0
var file_name: String = ""
var width: int = 9
var height: int = 9
var tiles: PackedByteArray = PackedByteArray()
var player: Vector2i = Vector2i(-1, -1)
var boxes: Array = []    # [{ "pos": Vector2i, "group": int }]
var targets: Array = []  # [{ "pos": Vector2i, "group": int }]
var matching: bool = false
var created_at: int = 0
var updated_at: int = 0
var min_pushes: int = 0      # 0 表示未知
var solvable_hint: int = -1  # -1 未知, 0 已检测为无解, 1 已检测为可解


func _init(w: int = 9, h: int = 9, fill_tile: int = FLOOR) -> void:
	width = clampi(w, 1, MAX_SIZE)
	height = clampi(h, 1, MAX_SIZE)
	tiles.resize(width * height)
	tiles.fill(fill_tile)


# ---------------------------------------------------------------------------
# 系统时间与默认命名
# ---------------------------------------------------------------------------

static func now_ms() -> int:
	return int(Time.get_unix_time_from_system() * 1000.0)


static func default_name_for_now() -> String:
	## 未命名关卡默认名称：年-月-日-时:分（系统本地时间）。
	var d := Time.get_datetime_dict_from_system(false)
	return "%04d-%02d-%02d-%02d:%02d" % [d["year"], d["month"], d["day"], d["hour"], d["minute"]]


static func is_valid_seed_format(value: String) -> bool:
	## 种子格式：恰好 8 位数字或大写字母（0-9、A-Z）。
	if value.length() != SEED_LENGTH:
		return false
	for i in value.length():
		if SEED_ALPHABET.find(value[i]) < 0:
			return false
	return true


# ---------------------------------------------------------------------------
# 基础查询
# ---------------------------------------------------------------------------

func tile_array_size() -> int:
	return width * height


func in_bounds(x: int, y: int) -> bool:
	return x >= 0 and y >= 0 and x < width and y < height


func get_tile(x: int, y: int) -> int:
	if not in_bounds(x, y):
		return VOID
	return tiles[y * width + x]


func set_tile_value(x: int, y: int, value: int) -> void:
	if not in_bounds(x, y):
		return
	tiles[y * width + x] = clampi(value, 0, 2)


func is_walkable(x: int, y: int) -> bool:
	return get_tile(x, y) == FLOOR


func box_index_at(x: int, y: int) -> int:
	for i in boxes.size():
		var p: Vector2i = boxes[i]["pos"]
		if p.x == x and p.y == y:
			return i
	return -1


func target_index_at(x: int, y: int) -> int:
	for i in targets.size():
		var p: Vector2i = targets[i]["pos"]
		if p.x == x and p.y == y:
			return i
	return -1


func has_box_at(x: int, y: int) -> bool:
	return box_index_at(x, y) >= 0


func has_target_at(x: int, y: int) -> bool:
	return target_index_at(x, y) >= 0


func box_group_at(x: int, y: int) -> int:
	var i := box_index_at(x, y)
	return int(boxes[i]["group"]) if i >= 0 else 0


func target_group_at(x: int, y: int) -> int:
	var i := target_index_at(x, y)
	return int(targets[i]["group"]) if i >= 0 else 0


func used_groups() -> Array:
	var seen: Dictionary = {}
	for b in boxes:
		seen[int(b["group"])] = true
	for t in targets:
		seen[int(t["group"])] = true
	var out: Array = seen.keys()
	out.sort()
	return out


func group_counts() -> Dictionary:
	## 返回 { group: { "boxes": n, "targets": m } }
	var out: Dictionary = {}
	for b in boxes:
		var g := int(b["group"])
		if not out.has(g):
			out[g] = {"boxes": 0, "targets": 0}
		out[g]["boxes"] += 1
	for t in targets:
		var g := int(t["group"])
		if not out.has(g):
			out[g] = {"boxes": 0, "targets": 0}
		out[g]["targets"] += 1
	return out


# ---------------------------------------------------------------------------
# 编辑操作
# ---------------------------------------------------------------------------

func set_tile(x: int, y: int, value: int) -> void:
	## 修改地形；变为墙/虚空时清除该格上的对象。
	if not in_bounds(x, y):
		return
	set_tile_value(x, y, value)
	if value == WALL or value == VOID:
		_clear_objects_at(Vector2i(x, y))


func _clear_objects_at(pos: Vector2i) -> void:
	remove_box_at(pos)
	remove_target_at(pos)
	if player == pos:
		player = Vector2i(-1, -1)


func add_box(pos: Vector2i, group: int = -1) -> bool:
	if not in_bounds(pos.x, pos.y) or box_index_at(pos.x, pos.y) >= 0:
		return false
	if group <= 0:
		group = boxes.size() + 1
	boxes.append({"pos": pos, "group": maxi(1, group)})
	return true


func remove_box_at(pos: Vector2i) -> bool:
	var i := box_index_at(pos.x, pos.y)
	if i < 0:
		return false
	boxes.remove_at(i)
	return true


func add_target(pos: Vector2i, group: int = -1) -> bool:
	if not in_bounds(pos.x, pos.y) or target_index_at(pos.x, pos.y) >= 0:
		return false
	if group <= 0:
		group = targets.size() + 1
	targets.append({"pos": pos, "group": maxi(1, group)})
	return true


func remove_target_at(pos: Vector2i) -> bool:
	var i := target_index_at(pos.x, pos.y)
	if i < 0:
		return false
	targets.remove_at(i)
	return true


func groups_balanced() -> bool:
	## 每个编号都同时拥有箱子与目标点，且数量相等。
	var bc: Dictionary = {}
	var tc: Dictionary = {}
	for b in boxes:
		var g := int(b["group"])
		if g <= 0:
			return false
		bc[g] = int(bc.get(g, 0)) + 1
	for t in targets:
		var g := int(t["group"])
		if g <= 0:
			return false
		tc[g] = int(tc.get(g, 0)) + 1
	if bc.size() != tc.size():
		return false
	for g in bc:
		if int(tc.get(g, -1)) != int(bc[g]):
			return false
	return true


func reindex_groups() -> void:
	## 按放置顺序重新编号：第 i 个箱子与第 i 个目标点配对（编号从 1 开始）。
	for i in boxes.size():
		boxes[i]["group"] = i + 1
	for i in targets.size():
		targets[i]["group"] = i + 1


func set_matching(enabled: bool) -> void:
	if enabled == matching:
		return
	if enabled and not groups_balanced():
		reindex_groups()
	matching = enabled


func resize_map(new_w: int, new_h: int) -> Dictionary:
	## 以左上角为锚点调整尺寸。缩小会裁掉越界对象，扩展区域默认是虚空。
	new_w = clampi(new_w, 1, MAX_SIZE)
	new_h = clampi(new_h, 1, MAX_SIZE)
	if new_w == width and new_h == height:
		return {"boxes_removed": 0, "targets_removed": 0, "player_removed": false, "changed": false}
	var old_tiles := tiles
	var old_w := width
	var old_h := height
	var new_tiles := PackedByteArray()
	new_tiles.resize(new_w * new_h)
	new_tiles.fill(VOID)
	for y in mini(old_h, new_h):
		for x in mini(old_w, new_w):
			new_tiles[y * new_w + x] = old_tiles[y * old_w + x]
	width = new_w
	height = new_h
	tiles = new_tiles

	var boxes_removed := 0
	var kept_boxes: Array = []
	for b in boxes:
		var p: Vector2i = b["pos"]
		if in_bounds(p.x, p.y) and _is_floor(p.x, p.y):
			kept_boxes.append(b)
		else:
			boxes_removed += 1
	boxes = kept_boxes

	var targets_removed := 0
	var kept_targets: Array = []
	for t in targets:
		var p: Vector2i = t["pos"]
		if in_bounds(p.x, p.y) and _is_floor(p.x, p.y):
			kept_targets.append(t)
		else:
			targets_removed += 1
	targets = kept_targets

	var player_removed := false
	if player.x >= 0:
		if not in_bounds(player.x, player.y) or not _is_floor(player.x, player.y):
			player = Vector2i(-1, -1)
			player_removed = true
	return {
		"boxes_removed": boxes_removed,
		"targets_removed": targets_removed,
		"player_removed": player_removed,
		"changed": true,
	}


func _is_floor(x: int, y: int) -> bool:
	return in_bounds(x, y) and tiles[y * width + x] == FLOOR


func copy_map_from(other: LevelData) -> void:
	width = other.width
	height = other.height
	tiles = other.tiles.duplicate()
	player = other.player
	boxes = other.boxes.duplicate(true)
	targets = other.targets.duplicate(true)
	matching = other.matching
	level_seed = other.level_seed


func clone() -> LevelData:
	## 完整深拷贝（供编辑器撤销、求解线程快照使用）。
	var copy := LevelData.new(1, 1, VOID)
	copy.id = id
	copy.name = name
	copy.description = description
	copy.builtin = builtin
	copy.order = order
	copy.file_name = file_name
	copy.width = width
	copy.height = height
	copy.tiles = tiles.duplicate()
	copy.player = player
	copy.boxes = boxes.duplicate(true)
	copy.targets = targets.duplicate(true)
	copy.matching = matching
	copy.level_seed = level_seed
	copy.created_at = created_at
	copy.updated_at = updated_at
	copy.min_pushes = min_pushes
	copy.solvable_hint = solvable_hint
	return copy


# ---------------------------------------------------------------------------
# 校验
# ---------------------------------------------------------------------------

func validate() -> PackedStringArray:
	## 返回面向玩家的中文错误列表；空数组表示配置完整有效。
	var errors := PackedStringArray()
	if width < 1 or height < 1 or width > MAX_SIZE or height > MAX_SIZE:
		errors.append("地图尺寸必须在 1×1 到 64×64 之间")
		return errors
	if tiles.size() != width * height:
		errors.append("地图数据损坏：格子数量与尺寸不一致")
		return errors

	# 人物
	if player.x < 0:
		errors.append("还没有放置人物初始位置")
	elif not in_bounds(player.x, player.y):
		errors.append("人物初始位置超出了地图范围")
	elif get_tile(player.x, player.y) != FLOOR:
		errors.append("人物必须站在地板上（不能在墙或虚空中）")

	# 箱子
	if boxes.is_empty():
		errors.append("至少需要放置一个箱子")
	var box_cells: Dictionary = {}
	for i in boxes.size():
		var p: Vector2i = boxes[i]["pos"]
		if not in_bounds(p.x, p.y):
			errors.append("第 %d 个箱子的位置超出了地图范围" % (i + 1))
			continue
		if get_tile(p.x, p.y) != FLOOR:
			errors.append("第 %d 个箱子必须在可通行的地板上" % (i + 1))
		if box_cells.has(p):
			errors.append("有多个箱子放在了同一格（%d, %d）" % [p.x, p.y])
		box_cells[p] = true
		if p == player:
			errors.append("人物与箱子不能在同一格（%d, %d）" % [p.x, p.y])
		if matching and int(boxes[i]["group"]) <= 0:
			errors.append("箱子的配对编号必须大于 0")

	# 目标点
	if targets.is_empty():
		errors.append("至少需要放置一个目标点")
	var target_cells: Dictionary = {}
	for i in targets.size():
		var p: Vector2i = targets[i]["pos"]
		if not in_bounds(p.x, p.y):
			errors.append("第 %d 个目标点的位置超出了地图范围" % (i + 1))
			continue
		if get_tile(p.x, p.y) != FLOOR:
			errors.append("第 %d 个目标点必须在可通行的地板上" % (i + 1))
		if target_cells.has(p):
			errors.append("有多个目标点放在了同一格（%d, %d）" % [p.x, p.y])
		target_cells[p] = true
		if matching and int(targets[i]["group"]) <= 0:
			errors.append("目标点的配对编号必须大于 0")

	if not boxes.is_empty() and not targets.is_empty() and boxes.size() != targets.size():
		errors.append("箱子数量（%d）与目标点数量（%d）不一致，必须一一对应" % [boxes.size(), targets.size()])

	# 种子（空字符串表示非随机关卡；非空必须符合 8 位 0-9/A-Z 格式）
	if level_seed != "" and not is_valid_seed_format(level_seed):
		errors.append("种子必须是 8 位数字或大写字母（0-9、A-Z）")

	# 配对编号
	if matching:
		var counts := group_counts()
		var groups: Array = counts.keys()
		groups.sort()
		for g in groups:
			var nb := int(counts[g]["boxes"])
			var nt := int(counts[g]["targets"])
			if nb != nt:
				errors.append("编号 %d 的配对不完整：箱子 %d 个，目标点 %d 个（应相等）" % [g, nb, nt])
			if nb == 0:
				errors.append("编号 %d 只有目标点，缺少对应的箱子" % g)
			if nt == 0:
				errors.append("编号 %d 只有箱子，缺少对应的目标点" % g)
	return errors


# ---------------------------------------------------------------------------
# 序列化
# ---------------------------------------------------------------------------

func tiles_to_rows() -> PackedStringArray:
	var rows := PackedStringArray()
	for y in height:
		var row := ""
		for x in width:
			match tiles[y * width + x]:
				FLOOR:
					row += "."
				WALL:
					row += "#"
				_:
					row += " "
		rows.append(row)
	return rows


func to_dict() -> Dictionary:
	var rows := tiles_to_rows()
	var box_list: Array = []
	for b in boxes:
		var p: Vector2i = b["pos"]
		box_list.append({"x": p.x, "y": p.y, "group": int(b["group"])})
	var target_list: Array = []
	for t in targets:
		var p: Vector2i = t["pos"]
		target_list.append({"x": p.x, "y": p.y, "group": int(t["group"])})
	return {
		"format": FORMAT_VERSION,
		"id": id,
		"name": name,
		"description": description,
		"seed": level_seed,
		"width": width,
		"height": height,
		"tiles": Array(rows),
		"player": [player.x, player.y],
		"boxes": box_list,
		"targets": target_list,
		"matching": matching,
		"created_at": created_at,
		"updated_at": updated_at,
		"min_pushes": min_pushes,
		"solvable_hint": solvable_hint,
		"order": order,
	}


static func from_dict(data: Dictionary) -> LevelData:
	var lv := LevelData.new(1, 1, VOID)
	lv.id = str(data.get("id", ""))
	lv.name = str(data.get("name", ""))
	lv.description = str(data.get("description", ""))
	lv.level_seed = str(data.get("seed", ""))
	lv.builtin = bool(data.get("builtin", false))
	lv.order = int(data.get("order", 0))
	lv.width = clampi(int(data.get("width", 9)), 1, MAX_SIZE)
	lv.height = clampi(int(data.get("height", 9)), 1, MAX_SIZE)
	lv.tiles.resize(lv.width * lv.height)
	lv.tiles.fill(VOID)

	var rows_value: Variant = data.get("tiles", [])
	if rows_value is Array:
		for y in lv.height:
			var row := ""
			if y < (rows_value as Array).size():
				row = str(rows_value[y])
			for x in lv.width:
				var ch := " "
				if x < row.length():
					ch = row[x]
				var value := VOID
				match ch:
					".", "1":
						value = FLOOR
					"#", "2":
						value = WALL
					_:
						value = VOID
				lv.tiles[y * lv.width + x] = value

	var pv: Variant = data.get("player", [-1, -1])
	if pv is Array and (pv as Array).size() >= 2:
		var px := int(pv[0])
		var py := int(pv[1])
		if lv.in_bounds(px, py):
			lv.player = Vector2i(px, py)
		else:
			lv.player = Vector2i(-1, -1)
	else:
		lv.player = Vector2i(-1, -1)

	lv.boxes = _parse_objects(data.get("boxes", []), lv.width, lv.height)
	lv.targets = _parse_objects(data.get("targets", []), lv.width, lv.height)
	lv.matching = bool(data.get("matching", false))
	lv.created_at = int(data.get("created_at", 0))
	lv.updated_at = int(data.get("updated_at", 0))
	lv.min_pushes = maxi(0, int(data.get("min_pushes", 0)))
	lv.solvable_hint = clampi(int(data.get("solvable_hint", -1)), -1, 1)
	return lv


static func _parse_objects(raw: Variant, w: int, h: int) -> Array:
	var out: Array = []
	if not (raw is Array):
		return out
	for item in (raw as Array):
		var ix := -1
		var iy := -1
		var group := 1
		if item is Dictionary:
			ix = int(item.get("x", -1))
			iy = int(item.get("y", -1))
			group = maxi(1, int(item.get("group", 1)))
		elif item is Array and (item as Array).size() >= 2:
			ix = int(item[0])
			iy = int(item[1])
			if (item as Array).size() >= 3:
				group = maxi(1, int(item[2]))
		if ix >= 0 and iy >= 0 and ix < w and iy < h:
			out.append({"pos": Vector2i(ix, iy), "group": group})
	return out


# ---------------------------------------------------------------------------
# 工厂方法
# ---------------------------------------------------------------------------

static func create_template() -> LevelData:
	## 新建关卡时使用的小型示例模板，玩家可以在此基础上自由改写或擦除。
	var rows := [
		"#########",
		"#.......#",
		"#.......#",
		"#..@....#",
		"#..B.T..#",
		"#.......#",
		"#.......#",
		"#.......#",
		"#########",
	]
	var lv := LevelData.from_dict({
		"width": 9,
		"height": 9,
		"tiles": _template_tiles(rows),
		"player": [3, 3],
		"boxes": [{"x": 3, "y": 4, "group": 1}],
		"targets": [{"x": 5, "y": 4, "group": 1}],
		"matching": false,
	})
	lv.solvable_hint = 1
	lv.min_pushes = 2
	return lv


static func _template_tiles(rows: Array) -> Array:
	var out: Array = []
	for r in rows:
		var line := ""
		for i in str(r).length():
			match str(r)[i]:
				"#":
					line += "#"
				" ":
					line += " "
				_:
					line += "."
		out.append(line)
	return out
