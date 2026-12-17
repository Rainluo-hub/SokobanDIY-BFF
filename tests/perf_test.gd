extends SceneTree
## 求解器正确性 + 性能边界验证（不进入正式发布内容）


func _initialize() -> void:
	print("========== 求解器性能与边界验证 ==========")
	_test_builtins()
	_test_64x64(false)
	_test_64x64(true)
	_test_unsolvable_hard()
	_test_timeout_and_scale()
	_test_solution_replay()
	print("========== 性能验证结束 ==========")
	quit(0)


func _builtin(id: String) -> LevelData:
	for lv in LevelStore.list_builtin():
		if lv.id == id:
			return lv
	return null


func _test_builtins() -> void:
	print("\n[1] 8 个示例关卡")
	for id in ["builtin_01", "builtin_02", "builtin_03", "builtin_04", "builtin_05", "builtin_06", "builtin_07", "builtin_08"]:
		var lv := _builtin(id)
		var solver := SokobanSolver.new()
		var t0 := Time.get_ticks_usec()
		var res := solver.solve(lv, 6000)
		var ms := (Time.get_ticks_usec() - t0) / 1000.0
		print("  %s %-10s matching=%s status=%s pushes=%d expanded=%d gen=%d time=%.1fms" % [id, lv.name, str(lv.matching), str(res.get("status")), int(res.get("pushes", 0)), int(res.get("expanded", 0)), int(res.get("generated", 0)), ms])


func _make_64() -> LevelData:
	var lv := LevelData.new(64, 64, LevelData.WALL)
	for y in range(1, 63):
		for x in range(1, 63):
			lv.set_tile(x, y, LevelData.FLOOR)
	lv.player = Vector2i(2, 31)
	for i in 12:
		lv.add_box(Vector2i(5 + i, 20), i + 1)
		lv.add_target(Vector2i(45 + i, 42), 12 - i)
	return lv


func _test_64x64(matching: bool) -> void:
	var lv := _make_64()
	lv.matching = matching
	if not lv.validate().is_empty():
		print("  64x64 validate errors: ", lv.validate())
		return
	var solver := SokobanSolver.new()
	var t0 := Time.get_ticks_usec()
	var res := solver.solve(lv, 6000)
	var ms := (Time.get_ticks_usec() - t0) / 1000.0
	print("  [2] 64x64 matching=%s: status=%s pushes=%d expanded=%d gen=%d time=%.0fms reason=%s" % [str(matching), str(res.get("status")), int(res.get("pushes", 0)), int(res.get("expanded", 0)), int(res.get("generated", 0)), ms, str(res.get("reason", ""))])


func _test_unsolvable_hard() -> void:
	# 箱子能沿上排移动，但无法拐入目标点，静态距离有限，必须穷举证明无解
	var rows := ["#######", "#.b...#", "#.###.#", "#...t.#", "#######"]
	var lv := LevelData.new(7, 5, LevelData.WALL)
	for y in 5:
		for x in 7:
			if rows[y][x] != "#":
				lv.set_tile(x, y, LevelData.FLOOR)
	lv.player = Vector2i(1, 1)
	lv.add_box(Vector2i(2, 1), 1)
	lv.add_target(Vector2i(4, 3), 1)
	if not lv.validate().is_empty():
		print("  [3] validate errors: ", lv.validate())
		return
	var solver := SokobanSolver.new()
	var t0 := Time.get_ticks_usec()
	var res := solver.solve(lv, 6000)
	var ms := (Time.get_ticks_usec() - t0) / 1000.0
	print("  [3] hard-unsolvable: status=%s time=%.1fms expanded=%d gen=%d reason=%s" % [str(res.get("status")), ms, int(res.get("expanded", 0)), int(res.get("generated", 0)), str(res.get("reason", ""))])


func _test_timeout_and_scale() -> void:
	var lv := LevelData.new(20, 20, LevelData.FLOOR)
	lv.player = Vector2i(0, 0)
	for i in 7:
		lv.add_box(Vector2i(2 + i * 2, 5), i + 1)
		lv.add_target(Vector2i(2 + i * 2, 14), i + 1)
	lv.matching = false
	var solver := SokobanSolver.new()
	var t0 := Time.get_ticks_usec()
	var res := solver.solve(lv, 500)
	var ms := (Time.get_ticks_usec() - t0) / 1000.0
	print("  [4] timeout test (limit 500ms): status=%s time=%.0fms expanded=%d reason=%s" % [str(res.get("status")), ms, int(res.get("expanded", 0)), str(res.get("reason", ""))])

	var big := LevelData.new(20, 20, LevelData.FLOOR)
	big.player = Vector2i(0, 0)
	for i in 129:
		big.add_box(Vector2i(i % 19, 2 + i / 19), i + 1)
		big.add_target(Vector2i(i % 19, 10 + i / 19), i + 1)
	t0 = Time.get_ticks_usec()
	res = solver.solve(big, 6000)
	ms = (Time.get_ticks_usec() - t0) / 1000.0
	print("  [5] 129 targets: status=%s time=%.1fms reason=%s" % [str(res.get("status")), ms, str(res.get("reason", ""))])


func _test_solution_replay() -> void:
	# 重放求解器给出的推动序列，校验每一步合法并最终完成
	for id in ["builtin_01", "builtin_05", "builtin_06", "builtin_08"]:
		var lv := _builtin(id)
		var solver := SokobanSolver.new()
		var res := solver.solve(lv, 6000)
		if str(res.get("status")) != SokobanSolver.STATUS_SOLVABLE:
			print("  [6] %s not solvable" % id)
			continue
		var st := GameState.new(lv)
		var ok := true
		for step in res["solution"]:
			# 将人物走到可推动位置：按方向反推站位，尝试移动
			var dir: Vector2i = step["dir"]
			var from: Vector2i = step["from"]
			var stand := from - dir
			if not _walk_to(st, stand):
				ok = false
				break
			var ev := st.try_move(dir)
			if not bool(ev.get("moved", false)) or not bool(ev.get("pushed", false)):
				ok = false
				break
		print("  [6] replay %s: pushes=%d ok=%s solved=%s" % [id, res["solution"].size(), str(ok), str(st.solved)])


func _walk_to(st: GameState, goal: Vector2i) -> bool:
	# 只在当前可通行且无箱子的格子上 BFS，然后逐步 try_move
	if not st.is_passable(goal) or st.has_box_at(goal):
		return false
	var prev: Dictionary = {st.player: st.player}
	var q: Array[Vector2i] = [st.player]
	var dirs: Array[Vector2i] = [Vector2i(-1, 0), Vector2i(1, 0), Vector2i(0, -1), Vector2i(0, 1)]
	var head := 0
	while head < q.size():
		var c := q[head]
		head += 1
		if c == goal:
			break
		for d in dirs:
			var n := c + d
			if not prev.has(n) and st.is_passable(n) and not st.has_box_at(n):
				prev[n] = c
				q.append(n)
	if not prev.has(goal):
		return false
	var path: Array[Vector2i] = []
	var cur := goal
	while cur != st.player:
		path.append(cur)
		cur = prev[cur]
	path.reverse()
	for p in path:
		var d := p - st.player
		var ev := st.try_move(d)
		if not bool(ev.get("moved", false)) or bool(ev.get("pushed", false)):
			return false
	return st.player == goal
