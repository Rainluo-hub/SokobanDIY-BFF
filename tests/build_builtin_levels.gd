extends SceneTree

const LEVELS := [
	{
		"id": "builtin_01", "order": 1, "name": "初来乍到",
		"description": "熟悉移动与推动。把木箱推到青色目标环上即可过关。",
		"rows": [
			"#########",
			"#.......#",
			"#.......#",
			"#...T...#",
			"#...$...#",
			"#..@....#",
			"#.......#",
			"#.......#",
			"#########",
		],
	},
	{
		"id": "builtin_02", "order": 2, "name": "双箱协奏",
		"description": "两个箱子，一上一下。先规划好顺序，再动手推动。",
		"rows": [
			"##########",
			"#........#",
			"#..T.....#",
			"#........#",
			"#..$..$..#",
			"#...@....#",
			"#........#",
			"#.....T..#",
			"##########",
		],
	},
	{
		"id": "builtin_03", "order": 3, "name": "转角奇遇",
		"description": "长长的绕行路线：箱子需要先沿走廊移动，再拐弯上楼。",
		"rows": [
			"##########",
			"#........#",
			"#.T......#",
			"#........#",
			"#...##...#",
			"#...##...#",
			"#......$.#",
			"#...@....#",
			"##########",
		],
	},
	{
		"id": "builtin_04", "order": 4, "name": "四箱小院",
		"description": "四个箱子、四个目标点，可以自由搭配。注意中间的墙柱。",
		"rows": [
			"###########",
			"#.........#",
			"#..T...T..#",
			"#.........#",
			"#..$.#.$..#",
			"#....@....#",
			"#..$.#.$..#",
			"#..T...T..#",
			"###########",
		],
	},
	{
		"id": "builtin_05", "order": 5, "name": "对号入座",
		"description": "开启「对应放置」：编号 1 的箱子只能推进编号 1 的目标环。",
		"matching": true,
		"rows": [
			"##########",
			"#........#",
			"#..T.....#",
			"#........#",
			"#..$.....#",
			"#....@...#",
			"#....$...#",
			"#..T.....#",
			"##########",
		],
		"box_groups": [1, 2],
		"target_groups": [1, 2],
	},
	{
		"id": "builtin_06", "order": 6, "name": "三色工坊",
		"description": "三个编号的箱子各归其位。先看编号，再决定推动顺序。",
		"matching": true,
		"rows": [
			"###########",
			"#.........#",
			"#.T..#..T.#",
			"#.........#",
			"#.$...#...#",
			"#...@..$..#",
			"#.$.......#",
			"#......T..#",
			"###########",
		],
		"box_groups": [1, 2, 3],
		"target_groups": [1, 2, 3],
	},
	{
		"id": "builtin_07", "order": 7, "name": "中庭回廊",
		"description": "穿过中庭的缺口，把箱子送到右侧的角落。",
		"rows": [
			"###########",
			"#....#....#",
			"#.$..$....#",
			"#....#....#",
			"#..T...#.T#",
			"#....#....#",
			"#.$..#....#",
			"#.T..#....#",
			"#....@....#",
			"###########",
		],
	},
	{
		"id": "builtin_08", "order": 8, "name": "双色搭档",
		"description": "4 个箱子、两种颜色，每组 2 个。箱子需要互换区域，仔细安排先后。",
		"matching": true,
		"rows": [
			"###########",
			"#.........#",
			"#..T...T..#",
			"#.........#",
			"#..$...$..#",
			"#....@....#",
			"#..$...$..#",
			"#..T...T..#",
			"###########",
		],
		"box_groups": [1, 2, 2, 1],
		"target_groups": [2, 1, 1, 2],
	},
]

func _build(spec: Dictionary) -> LevelData:
	var rows: Array = spec["rows"]
	var h: int = rows.size()
	var w: int = str(rows[0]).length()
	var tiles: Array = []
	var player := Vector2i(-1, -1)
	var boxes: Array = []
	var targets: Array = []
	for y in h:
		var row := str(rows[y])
		var line := ""
		for x in w:
			var ch := " " if x >= row.length() else row[x]
			if ch == "#":
				line += "#"
			elif ch == " ":
				line += " "
			else:
				line += "."
			if ch == "@":
				player = Vector2i(x, y)
			elif ch == "$":
				boxes.append({"x": x, "y": y, "group": boxes.size() + 1})
			elif ch == "T":
				targets.append({"x": x, "y": y, "group": targets.size() + 1})
		tiles.append(line)
	var bg: Array = spec.get("box_groups", [])
	var tg: Array = spec.get("target_groups", [])
	for i in mini(bg.size(), boxes.size()):
		boxes[i]["group"] = int(bg[i])
	for i in mini(tg.size(), targets.size()):
		targets[i]["group"] = int(tg[i])
	var now := LevelData.now_ms()
	return LevelData.from_dict({
		"id": spec["id"],
		"name": spec["name"],
		"description": spec["description"],
		"width": w, "height": h, "tiles": tiles,
		"player": [player.x, player.y],
		"boxes": boxes, "targets": targets,
		"matching": bool(spec.get("matching", false)),
		"order": int(spec["order"]),
		"created_at": now, "updated_at": now,
		"solvable_hint": 1,
	})

func _init() -> void:
	var out_dir := "res://levels/builtin"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(out_dir))
	for spec in LEVELS:
		var lv := _build(spec)
		var errors := lv.validate()
		print("=== ", spec["id"], " ", spec["name"], " ", lv.width, "x", lv.height, " boxes=", lv.boxes.size(), " matching=", lv.matching)
		if not errors.is_empty():
			print("  INVALID: ", errors)
			continue
		var solver := SokobanSolver.new()
		var res := solver.solve(lv, 12000)
		print("  status=", res["status"], " pushes=", res["pushes"], " h0=", res["initial_heuristic"], " expanded=", res["expanded"], " generated=", res["generated"], " ms=", res["elapsed_ms"], " reason=", res["reason"])
		if res["status"] != "solvable":
			continue
		# 回放验证
		lv.min_pushes = int(res["pushes"])
		lv.solvable_hint = 1
		var gs := GameState.new()
		gs.setup(lv)
		var ok := true
		for mv in res["solution"]:
			var from: Vector2i = mv["from"]
			var dir: Vector2i = mv["dir"]
			# 校验推动序列与求解器一致
			var bi := -1
			for i in gs.boxes.size():
				if gs.boxes[i] == from:
					bi = i
					break
			if bi < 0:
				print("  REPLAY ERROR: no box at ", from)
				ok = false
				break
			var stand := from - dir
			if gs.player != stand:
				print("  REPLAY NOTE: player not at stand; needs walk. box at ", from, " stand ", stand, " player ", gs.player)
				# 仅为了验证最终状态，简单传送人物到站位（把推动序列视为合法即可）
				gs.player = stand
			var r := gs.try_move(dir)
			if not r["moved"] or not r["pushed"]:
				print("  REPLAY ERROR: move failed at ", from, " dir ", dir, " result=", r)
				ok = false
				break
		print("  replay solved=", gs.solved, " pushes=", gs.pushes, " ok=", ok)
		if not gs.solved:
			continue
		if not spec.has("matching"):
			lv.matching = false
		var path := "%s/%s.json" % [out_dir, spec["id"]]
		var f := FileAccess.open(path, FileAccess.WRITE)
		if f == null:
			print("  WRITE ERROR ", path)
			continue
		f.store_string(JSON.stringify(lv.to_dict(), "\t"))
		f.close()
		print("  WROTE ", path)
	quit()
