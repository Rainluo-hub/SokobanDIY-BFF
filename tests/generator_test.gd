extends SceneTree
## 随机关卡生成器自动化测试（headless）：
## 种子工具函数、种子格式校验、确定性复现、JSON 种子往返、生成关卡的完整性与可解性。

var failures: Array[String] = []
var passes: int = 0


func check(cond: bool, msg: String) -> void:
	if cond:
		passes += 1
		print("  [PASS] " + msg)
	else:
		failures.append(msg)
		print("  [FAIL] " + msg)


func _initialize() -> void:
	create_timer(120.0).timeout.connect(func() -> void:
		print("!! 测试超时，强制退出")
		quit(2)
	)
	_run.call_deferred()


func _map_signature(lv: LevelData) -> String:
	return "%d|%d|%s|%s|%s|%s|%s" % [
		lv.width, lv.height, str(lv.tiles), str(lv.player),
		var_to_str(lv.boxes), var_to_str(lv.targets), str(lv.matching),
	]


func _run() -> void:
	print("== 1. 种子工具函数 ==")
	check(RandomLevelGenerator.SEED_LENGTH == 8 and RandomLevelGenerator.SEED_ALPHABET == "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ", "种子固定为 8 位，字符集为 0-9 与 A-Z")
	check(RandomLevelGenerator.normalize_seed("ab-12 cd34xyz") == "AB12CD34", "输入规范化：小写转大写、过滤非法字符、截取前 8 位")
	check(RandomLevelGenerator.normalize_seed("") == "" and RandomLevelGenerator.normalize_seed("一二三四五六七八") == "", "空串与无合法字符的输入规范化为空")
	check(RandomLevelGenerator.normalize_seed("000000000") == "00000000" and RandomLevelGenerator.normalize_seed("zzzzzzzz") == "ZZZZZZZZ", "规范化最多保留 8 位并正确转大写")
	check(RandomLevelGenerator.is_valid_seed("00000000") and RandomLevelGenerator.is_valid_seed("ZZZZZZZZ") and RandomLevelGenerator.is_valid_seed("AB12CD34"), "合法的 8 位数字/大写字母种子通过校验")
	var bad_seeds: Array = ["", "AB12CD3", "AB12CD345", "ab12cd34", "AB12CD3!", "AB12CD3 ", "AB12CD3四", "ABCDEFGHI"]
	var bad_ok := true
	for s in bad_seeds:
		if RandomLevelGenerator.is_valid_seed(s):
			bad_ok = false
	check(bad_ok, "长度不为 8、含小写、符号、空格或中文的种子均不合法（%d 组）" % bad_seeds.size())
	check(RandomLevelGenerator.seed_to_number("00000000") == 0 and RandomLevelGenerator.seed_to_number("00000001") == 1 and RandomLevelGenerator.seed_to_number("0000000Z") == 35 and RandomLevelGenerator.seed_to_number("00000010") == 36, "36 进制种子数值转换正确")
	check(RandomLevelGenerator.seed_to_number("AB12CD34") == RandomLevelGenerator.seed_to_number("AB12CD34"), "种子数值转换确定")
	var random_ok := true
	var random_seen := {}
	for _i in 40:
		var rs: String = RandomLevelGenerator.random_seed()
		if not RandomLevelGenerator.is_valid_seed(rs):
			random_ok = false
		random_seen[rs] = true
	check(random_ok and random_seen.size() >= 38, "随机种子均为合法 8 位种子且几乎不重复（40 次中 %d 个不同）" % random_seen.size())
	var invalid_all_null := true
	for s in bad_seeds:
		if RandomLevelGenerator.generate(s) != null:
			invalid_all_null = false
	check(invalid_all_null, "非法种子调用生成返回 null")

	print("== 2. 已知种子：确定性、结构完整、可解、种子往返 ==")
	var known_seeds: Array = ["00000000", "00000001", "0000000Z", "00000010", "0000000A", "AAAAAAAA", "ZZZZZZZZ", "AB12CD34", "12345678", "0Z0Z0Z0Z", "A1B2C3D4", "99999999", "HELLO123", "SOKOBAN1", "QWEASDZX", "11223344"]
	var known_ok := true
	var signatures := {}
	var matching_true := 0
	var matching_false := 0
	var min_box_count := 99
	var max_box_count := 0
	var failed_seed := ""
	for seed_text in known_seeds:
		var a: LevelData = RandomLevelGenerator.generate(seed_text)
		var b: LevelData = RandomLevelGenerator.generate(seed_text)
		if a == null or b == null:
			known_ok = false
			failed_seed = str(seed_text)
			break
		if a.to_dict() != b.to_dict() or _map_signature(a) != _map_signature(b):
			known_ok = false
			failed_seed = str(seed_text) + " (不确定)"
			break
		if not a.validate().is_empty() or a.level_seed != seed_text or a.width < 8 or a.width > 11 or a.height < 8 or a.height > 11 or a.boxes.size() < 2 or a.boxes.size() != a.targets.size() or a.boxes.size() > 5:
			known_ok = false
			failed_seed = str(seed_text) + " (结构)"
			break
		var restored: LevelData = LevelData.from_dict(a.to_dict())
		if restored.level_seed != seed_text or _map_signature(restored) != _map_signature(a):
			known_ok = false
			failed_seed = str(seed_text) + " (往返)"
			break
		var solver := SokobanSolver.new()
		var res: Dictionary = solver.solve(a, 8000)
		if str(res.get("status", "")) != SokobanSolver.STATUS_SOLVABLE or int(res.get("pushes", 0)) < 1:
			known_ok = false
			failed_seed = str(seed_text) + " (求解:" + str(res.get("status", "")) + ")"
			break
		signatures[_map_signature(a)] = true
		if a.matching:
			matching_true += 1
		else:
			matching_false += 1
		min_box_count = mini(min_box_count, a.boxes.size())
		max_box_count = maxi(max_box_count, a.boxes.size())
	check(known_ok, "16 个已知种子均确定性复现、结构完整、JSON 往返保留种子、求解器判定可解" + ("" if failed_seed == "" else "（失败：" + failed_seed + "）"))
	check(signatures.size() == known_seeds.size(), "16 个不同种子生成 16 张不同的地图（实际 %d）" % signatures.size())
	check(matching_true > 0 and matching_false > 0, "生成结果同时覆盖「对应放置」开/关两种模式（开 %d，关 %d）" % [matching_true, matching_false])
	check(min_box_count >= 2 and max_box_count <= 5, "箱子数量均在 2–5 之间（%d–%d）" % [min_box_count, max_box_count])

	print("== 3. 大规模种子抽样：全部生成合法且可解 ==")
	var total := 300
	var generated_ok := 0
	var valid_ok := 0
	var solvable := 0
	var unsolvable := 0
	var other_solver := 0
	var unique_maps := {}
	var sizes := {}
	var box_hist := {}
	var matching_count := 0
	var gen_total_usec := 0
	var gen_max_usec := 0
	var solve_max_ms := 0
	var push_total := 0
	var push_min := 9999
	var push_max := 0
	var first_bad := ""
	for i in total:
		var seed_text := str(10000000 + i)
		var t0 := Time.get_ticks_usec()
		var lv: LevelData = RandomLevelGenerator.generate(seed_text)
		var elapsed := Time.get_ticks_usec() - t0
		gen_total_usec += elapsed
		gen_max_usec = maxi(gen_max_usec, elapsed)
		if lv == null or lv.level_seed != seed_text:
			if first_bad == "":
				first_bad = seed_text + " 生成失败"
			continue
		generated_ok += 1
		if lv.validate().is_empty():
			valid_ok += 1
		elif first_bad == "":
			first_bad = seed_text + " 配置无效：" + ";".join(lv.validate())
		var sign := _map_signature(lv)
		unique_maps[sign] = true
		sizes["%dx%d" % [lv.width, lv.height]] = true
		box_hist[lv.boxes.size()] = int(box_hist.get(lv.boxes.size(), 0)) + 1
		if lv.matching:
			matching_count += 1
		var s0 := Time.get_ticks_msec()
		var solver := SokobanSolver.new()
		var res: Dictionary = solver.solve(lv, 8000)
		solve_max_ms = maxi(solve_max_ms, Time.get_ticks_msec() - s0)
		var status := str(res.get("status", ""))
		if status == SokobanSolver.STATUS_SOLVABLE:
			solvable += 1
			var pushes := int(res.get("pushes", 0))
			push_total += pushes
			push_min = mini(push_min, pushes)
			push_max = maxi(push_max, pushes)
		elif status == SokobanSolver.STATUS_UNSOLVABLE:
			unsolvable += 1
			if first_bad == "":
				first_bad = seed_text + " 被判无解"
		else:
			other_solver += 1
			if first_bad == "":
				first_bad = seed_text + " 求解状态：" + status
	check(generated_ok == total and valid_ok == total, "%d 个种子全部成功生成且配置完整（生成 %d，有效 %d）%s" % [total, generated_ok, valid_ok, "" if first_bad == "" else "，首个异常：" + first_bad])
	check(solvable == total and unsolvable == 0 and other_solver == 0, "%d 个种子生成的关卡经求解器验证全部可解（可解 %d，无解 %d，其他 %d）" % [total, solvable, unsolvable, other_solver])
	check(unique_maps.size() >= total - 2, "随机种子生成的地图几乎不重复（%d/%d 张不同）" % [unique_maps.size(), total])
	check(matching_count > 10 and matching_count < total - 10, "「对应放置」开/关分布合理（开 %d / 共 %d）" % [matching_count, total])
	var all_sizes_8_to_11 := true
	for w in range(8, 12):
		for h in range(8, 12):
			if not sizes.has("%dx%d" % [w, h]):
				all_sizes_8_to_11 = false
	check(all_sizes_8_to_11, "地图尺寸覆盖 8–11 的全部 16 种组合（实际 %d 种）" % sizes.size())
	var boxes_ok := true
	for k in box_hist:
		if int(k) < 2 or int(k) > 5:
			boxes_ok = false
	check(boxes_ok and box_hist.size() >= 3, "箱子数量分布合理：%s" % str(box_hist))
	print("  [INFO] 平均生成 %.3f ms（最大 %.3f ms），平均最少推动 %.1f（范围 %d–%d），单次求解最大 %d ms" % [
		float(gen_total_usec) / float(total) / 1000.0, float(gen_max_usec) / 1000.0,
		float(push_total) / float(maxi(1, solvable)), push_min, push_max, solve_max_ms,
	])

	print("== 4. LevelData 种子字段校验与旧关卡兼容 ==")
	var old_dict: Dictionary = RandomLevelGenerator.generate("ABCD1234").to_dict()
	old_dict.erase("seed")
	var old_lv: LevelData = LevelData.from_dict(old_dict)
	check(old_lv.level_seed == "" and old_lv.validate().is_empty(), "旧关卡（无 seed 字段）读取后种子为空且校验通过")
	var bad_lv := LevelData.from_dict(old_dict)
	bad_lv.level_seed = "abc"
	check(not bad_lv.validate().is_empty(), "关卡对象中的非法种子会被 validate() 检出")
	var good_lv: LevelData = RandomLevelGenerator.generate("TESTSEED")
	var json_text := JSON.stringify(good_lv.to_dict())
	var json_parsed: Variant = JSON.parse_string(json_text)
	var json_lv: LevelData = LevelData.from_dict(json_parsed if json_parsed is Dictionary else {})
	check(json_lv.level_seed == "TESTSEED" and json_lv.boxes.size() == good_lv.boxes.size() and json_lv.tiles == good_lv.tiles and json_lv.player == good_lv.player, "种子经 JSON 文本序列化/反序列化后完整保留")

	print("")
	print("========== 测试结果：%d 通过，%d 失败 ==========" % [passes, failures.size()])
	for f in failures:
		print("  [FAILED] " + f)
	quit(1 if failures.size() > 0 else 0)
