extends SceneTree
## 随机小棋盘上把求解器与朴素 BFS 对拍，验证启发式 / 死锁剪枝 / 延迟校正的可采纳性正确。

const DIRS: Array[Vector2i] = [Vector2i(-1, 0), Vector2i(1, 0), Vector2i(0, -1), Vector2i(0, 1)]


func _initialize() -> void:
	var rng := RandomNumberGenerator.new()
	var seed_value := 20261217
	var trials := 800
	for arg in OS.get_cmdline_user_args():
		if str(arg).begins_with("--seed="):
			seed_value = int(str(arg).trim_prefix("--seed="))
		elif str(arg).begins_with("--trials="):
			trials = int(str(arg).trim_prefix("--trials="))
	rng.seed = seed_value
	var mismatch := 0
	var solvable := 0
	var unsolvable := 0
	var timeout := 0
	for t in trials:
		var lv := _random_level(rng)
		var bf := _brute(lv)
		var solver := SokobanSolver.new()
		var res := solver.solve(lv, 3000)
		var st := str(res.get("status", ""))
		if st == SokobanSolver.STATUS_TIMEOUT:
			timeout += 1
			continue
		var got := st == SokobanSolver.STATUS_SOLVABLE
		if got != bf:
			mismatch += 1
			print("!! MISMATCH trial=%d solver=%s brute=%s" % [t, st, str(bf)])
			print("  width=%d height=%d matching=%s player=%s" % [lv.width, lv.height, str(lv.matching), str(lv.player)])
			print("  rows=%s" % str(lv.tiles_to_rows()))
			print("  boxes=%s" % str(lv.boxes))
			print("  targets=%s" % str(lv.targets))
			print("  solver reason=%s" % str(res.get("reason", "")))
			if mismatch >= 5:
				break
		if bf:
			solvable += 1
		else:
			unsolvable += 1
	print("fuzz 完成：trials=%d 可解=%d 无解=%d 超时=%d 不一致=%d" % [trials, solvable, unsolvable, timeout, mismatch])
	quit(0 if mismatch == 0 else 1)


func _random_level(rng: RandomNumberGenerator) -> LevelData:
	var w := rng.randi_range(3, 7)
	var h := rng.randi_range(3, 7)
	var lv := LevelData.new(w, h, LevelData.FLOOR)
	for y in h:
		for x in w:
			if rng.randf() < 0.28:
				lv.set_tile(x, y, LevelData.WALL)
	var floors: Array[Vector2i] = []
	for y in h:
		for x in w:
			if lv.get_tile(x, y) == LevelData.FLOOR:
				floors.append(Vector2i(x, y))
	if floors.size() < 3:
		return _random_level(rng)
	floors.shuffle()
	var max_boxes := mini(3, (floors.size() - 1) / 2)
	if max_boxes < 1:
		return _random_level(rng)
	var box_count := rng.randi_range(1, max_boxes)
	var matching := rng.randf() < 0.5
	var group_count := rng.randi_range(1, 2)
	var groups: Array[int] = []
	for i in box_count:
		groups.append(rng.randi_range(1, group_count) if matching else 1)
	var target_groups := groups.duplicate()
	target_groups.shuffle()
	lv.matching = matching
	for i in box_count:
		lv.add_box(floors[i], groups[i])
	for i in box_count:
		lv.add_target(floors[box_count + i], target_groups[i])
	lv.player = floors[box_count * 2]
	return lv


func _brute(lv: LevelData) -> bool:
	var w := lv.width
	var h := lv.height
	var matching := lv.matching
	var target_map: Dictionary = {}
	for t in lv.targets:
		target_map[(t["pos"] as Vector2i).y * w + (t["pos"] as Vector2i).x] = int(t["group"]) if matching else 0
	var init_boxes: Array = []
	for b in lv.boxes:
		var p: Vector2i = b["pos"]
		init_boxes.append([p.y * w + p.x, int(b["group"]) if matching else 0])
	init_boxes.sort_custom(func(a, b): return a[0] < b[0])
	var start_player := lv.player.y * w + lv.player.x
	var start_key := _key(init_boxes) + "|" + str(start_player)
	var queue: Array = [{"boxes": init_boxes, "player": start_player}]
	var seen: Dictionary = {start_key: true}
	var head := 0
	var steps := [Vector2i(-1, 0), Vector2i(1, 0), Vector2i(0, -1), Vector2i(0, 1)]
	while head < queue.size():
		var cur: Dictionary = queue[head]
		head += 1
		var boxes: Array = cur["boxes"]
		var player: int = cur["player"]
		if _is_goal(boxes, target_map):
			return true
		var box_at: Dictionary = {}
		for b in boxes:
			box_at[int(b[0])] = true
		# 人物可达区域
		var reach: Dictionary = {player: true}
		var rq: Array = [player]
		var rh := 0
		while rh < rq.size():
			var c: int = rq[rh]
			rh += 1
			var cx := c % w
			var cy := c / w
			for d in steps:
				var nx: int = cx + d.x
				var ny: int = cy + d.y
				if nx < 0 or ny < 0 or nx >= w or ny >= h:
					continue
				var nc: int = ny * w + nx
				if not reach.has(nc) and not box_at.has(nc) and lv.get_tile(nx, ny) == LevelData.FLOOR:
					reach[nc] = true
					rq.append(nc)
		for i in boxes.size():
			var c: int = int(boxes[i][0])
			var g: int = int(boxes[i][1])
			var cx := c % w
			var cy := c / w
			for d in steps:
				var dx: int = cx + d.x
				var dy: int = cy + d.y
				var sx: int = cx - d.x
				var sy: int = cy - d.y
				if dx < 0 or dy < 0 or dx >= w or dy >= h or sx < 0 or sy < 0 or sx >= w or sy >= h:
					continue
				var dest := dy * w + dx
				var stand := sy * w + sx
				if lv.get_tile(dx, dy) != LevelData.FLOOR or lv.get_tile(sx, sy) != LevelData.FLOOR:
					continue
				if box_at.has(dest) or box_at.has(stand) or not reach.has(stand):
					continue
				var nb: Array = boxes.duplicate(true)
				nb[i][0] = dest
				nb.sort_custom(func(a, b): return a[0] < b[0])
				var nk := _key(nb) + "|" + str(c)
				if not seen.has(nk):
					seen[nk] = true
					queue.append({"boxes": nb, "player": c})
	return false


func _key(boxes: Array) -> String:
	var parts := PackedStringArray()
	for b in boxes:
		parts.append("%d:%d" % [int(b[0]), int(b[1])])
	return ",".join(parts)


func _is_goal(boxes: Array, target_map: Dictionary) -> bool:
	if boxes.size() != target_map.size():
		return false
	for b in boxes:
		var cell: int = int(b[0])
		if not target_map.has(cell):
			return false
		if int(target_map[cell]) != int(b[1]):
			return false
	return true
