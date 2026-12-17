extends SceneTree
## 端到端自动化测试（headless）：主菜单、检索排序、备用目录提示、编辑器绘制 / 撤销 / 尺寸 / 自动检测 / 保存 / 自动命名 / 无解提示 / 保存失败弹窗、游玩通关。

var failures: Array[String] = []
var passes: int = 0

func check(cond: bool, msg: String) -> void:
	if cond:
		passes += 1
		print("  [PASS] " + msg)
	else:
		failures.append(msg)
		print("  [FAIL] " + msg)


func _find_modal(host: Node) -> ModalDialog:
	for c in host.get_children():
		if c is ModalDialog and not c.is_queued_for_deletion():
			return c
	return null


func _modal_finish(host: Node, action: String, text: String = "") -> bool:
	var m := _find_modal(host)
	if m == null:
		return false
	m._finish(action, text)
	return true


func _collect_texts(node: Node) -> String:
	var out := ""
	if node is Label:
		out += (node as Label).text + "\n"
	for c in node.get_children():
		out += _collect_texts(c)
	return out


func _initialize() -> void:
	create_timer(120.0).timeout.connect(func() -> void:
		print("!! 测试超时（可能因脚本错误提前中止），强制退出")
		quit(2)
	)
	_run.call_deferred()


func _remove_tree(path: String) -> void:
	if not DirAccess.dir_exists_absolute(path):
		return
	var dir := DirAccess.open(path)
	if dir == null:
		return
	for f in dir.get_files():
		dir.remove(f)
	for d in dir.get_directories():
		_remove_tree(path.path_join(d))
	dir.remove("")


func _wait_check(editor, timeout_ms: int = 8000) -> String:
	var start := Time.get_ticks_msec()
	while Time.get_ticks_msec() - start < timeout_ms:
		await process_frame
		if not editor._pending_check and editor._solve_thread == null and editor._check_state != "checking" and editor._check_state != "idle":
			return editor._check_state
	await create_timer(0.1).timeout
	return editor._check_state


func _custom_files(dir_path: String) -> Array:
	var out: Array = []
	if not DirAccess.dir_exists_absolute(dir_path):
		return out
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return out
	for f in dir.get_files():
		if f.ends_with(".json"):
			out.append(f)
	out.sort()
	return out


func _run() -> void:
	var tmp_dir := ProjectSettings.globalize_path("res://tests/tmp_custom_levels")
	_remove_tree(tmp_dir)
	LevelStore.custom_dir_override = tmp_dir

	print("== 1. 启动主菜单 ==")
	var scene: PackedScene = load("res://scenes/main.tscn")
	var app = scene.instantiate()
	root.add_child(app)
	await process_frame
	await process_frame
	check(app != null, "主场景实例化成功")
	check(app._menu.visible and not app._game.visible and not app._editor.visible, "启动时显示主菜单，游玩/编辑器隐藏")
	check(app.all_levels.size() == 8, "加载 8 个示例关卡（实际 %d）" % app.all_levels.size())
	var all_builtin_ok := true
	var ids := {}
	for lv in app.all_levels:
		if not lv.builtin or lv.solvable_hint != 1 or not lv.validate().is_empty():
			all_builtin_ok = false
		if ids.has(lv.id):
			all_builtin_ok = false
		ids[lv.id] = true
	check(all_builtin_ok, "示例关卡均为自制外、有解标记、配置完整、id 唯一")
	check(app._menu._count_label.text == "8 个结果", "菜单结果计数显示 8 个结果（实际：%s）" % app._menu._count_label.text)
	var expected_dir := LevelStore.get_custom_dir_global()
	check(app._menu._folder_path_edit.text == expected_dir, "菜单显示的文件夹路径为统一自制文件夹（%s）" % app._menu._folder_path_edit.text)

	print("== 1b. 备用目录提示 ==")
	var menu_blocker := tmp_dir + "_menu_blocker_file"
	var mbf := FileAccess.open(menu_blocker, FileAccess.WRITE)
	mbf.store_string("not a directory")
	mbf.close()
	var prev_candidates: Array = LevelStore.custom_dir_candidates_override
	LevelStore.custom_dir_override = ""
	LevelStore.custom_dir_candidates_override = [menu_blocker + "/custom_levels", tmp_dir]
	app._menu.enter()
	await process_frame
	check(app._menu._folder_path_edit.text == tmp_dir and app._menu._folder_label.text.contains("备用"), "回退到备用目录时菜单显示实际路径并标注“备用”（%s / %s）" % [app._menu._folder_path_edit.text, app._menu._folder_label.text])
	LevelStore.custom_dir_candidates_override = prev_candidates
	LevelStore.custom_dir_override = tmp_dir
	app._menu.enter()
	await process_frame
	check(app._menu._folder_path_edit.text == tmp_dir and not app._menu._folder_label.text.contains("备用"), "使用正常目录时菜单不显示“备用”标记（%s）" % app._menu._folder_label.text)
	DirAccess.remove_absolute(menu_blocker)

	print("== 1c. 打开文件夹：失败弹窗 / 复制路径 / 重试 / 成功提示 ==")
	var prev_open_hook: Callable = LevelStore.open_folder_hook
	LevelStore.open_folder_hook = func(_p: String) -> int: return ERR_UNAUTHORIZED
	check(not LevelStore.open_custom_folder(), "系统调用失败时 open_custom_folder 返回 false")
	check(LevelStore.last_open_stage == "shell" and LevelStore.last_open_error.contains(str(ERR_UNAUTHORIZED)), "记录失败阶段与系统错误码（%s）" % LevelStore.last_open_error)
	app._menu._open_folder()
	await process_frame
	var open_modal := _find_modal(app._menu)
	check(open_modal != null, "系统无法打开文件夹时弹出提示框，而不是静默失败")
	var open_text := _collect_texts(open_modal) if open_modal != null else ""
	check(open_text.contains("无法自动打开自制关卡文件夹") and open_text.contains(tmp_dir), "弹窗说明失败原因并展示完整文件夹路径")
	check(open_text.contains("复制路径") and open_text.contains("错误码"), "弹窗提供复制路径按钮并显示系统错误码")
	check(not app._menu._toast_label.text.begins_with("已打开") and app._menu._toast_label.text.contains("未能打开文件夹"), "失败时底部提示不再误报“已打开”")
	if _modal_finish(app._menu, "retry"):
		await process_frame
		await process_frame
		check(_find_modal(app._menu) != null, "点击“重试”仍失败时重新弹出提示框")
		_modal_finish(app._menu, "copy")
		await process_frame
		await process_frame
	else:
		check(false, "点击“重试”关闭失败提示框")
	check(_find_modal(app._menu) == null, "选择“复制路径”后失败弹窗关闭")
	check(app._menu._toast_label.text.contains("已复制文件夹路径"), "选择“复制路径”后提示已复制路径")
	LevelStore.open_folder_hook = func(_p: String) -> int: return OK
	app._menu._open_folder()
	await process_frame
	check(_find_modal(app._menu) == null, "系统调用成功时不弹出失败提示")
	check(app._menu._toast_label.text.begins_with("已打开自制关卡文件夹"), "系统调用成功时提示已打开文件夹")
	LevelStore.open_folder_hook = prev_open_hook

	print("== 2. 编辑器：新关卡 + 自动检测 + 撤销重做 + 尺寸 ==")
	app.show_editor()
	await process_frame
	await process_frame
	var ed = app._editor
	check(ed.visible and not app._menu.visible, "show_editor 切换到编辑器")
	check(ed._level != null and ed._level.width == 9 and ed._level.height == 9, "新关卡使用 9×9 模板")
	check(ed._name_edit.text == "", "新关卡名称为空")
	check(ed._matching_check != null, "“对应放置”复选框存在")
	var st: String = await _wait_check(ed)
	check(st == ed.CHECK_SOLVABLE, "模板关卡自动检测为可解（状态：%s，推动：%s）" % [st, str(ed._level.min_pushes)])
	check(ed._level.solvable_hint == 1 and ed._level.min_pushes == 2, "检测结论写回 solvable_hint=1、min_pushes=2（实际 %d / %d）" % [ed._level.solvable_hint, ed._level.min_pushes])
	check(ed._check_big != null and ed._check_big.text == "✓ 可解", "检测面板大字显示“✓ 可解”（实际：%s）" % (ed._check_big.text if ed._check_big != null else "null"))

	# 墙工具拖动 + 撤销/重做
	ed._select_tool(BoardView.TOOL_WALL)
	ed._on_cell_pressed(Vector2i(1, 1), MOUSE_BUTTON_LEFT)
	ed._on_cell_drag(Vector2i(1, 2))
	ed._on_stroke_ended()
	check(ed._level.get_tile(1, 1) == LevelData.WALL and ed._level.get_tile(1, 2) == LevelData.WALL, "墙工具拖动连续绘制生效")
	check(ed._undo_stack.size() == 1, "一次拖动笔画只入栈一步撤销")
	ed._do_undo()
	check(ed._level.get_tile(1, 1) == LevelData.FLOOR and ed._level.get_tile(1, 2) == LevelData.FLOOR, "撤销恢复地形")
	ed._do_redo()
	check(ed._level.get_tile(1, 1) == LevelData.WALL and ed._level.get_tile(1, 2) == LevelData.WALL, "重做恢复地形")
	# 地板 / 虚空 / 橡皮擦（此时 (1,1) 为墙）
	ed._select_tool(BoardView.TOOL_ERASER)
	ed._on_cell_pressed(Vector2i(1, 1), MOUSE_BUTTON_LEFT)
	check(ed._level.get_tile(1, 1) == LevelData.WALL, "橡皮擦不会擦除墙")
	ed._select_tool(BoardView.TOOL_FLOOR)
	ed._on_cell_pressed(Vector2i(0, 0), MOUSE_BUTTON_LEFT)
	ed._on_stroke_ended()
	check(ed._level.get_tile(0, 0) == LevelData.FLOOR, "地板工具可把墙改为地板")
	ed._do_undo()
	check(ed._level.get_tile(0, 0) == LevelData.WALL, "撤销恢复墙")
	# 右键擦除箱子
	ed._on_cell_pressed(Vector2i(3, 4), MOUSE_BUTTON_RIGHT)
	check(not ed._level.has_box_at(3, 4), "右键擦除箱子")
	ed._do_undo()
	check(ed._level.has_box_at(3, 4), "撤销恢复箱子")
	# 尺寸调整：放大 → 验证尺寸；缩小会裁掉目标点（弹确认）
	ed._width_stepper.set_value(12, false)
	ed._height_stepper.set_value(12, false)
	ed._on_apply_size_pressed()
	await process_frame
	check(ed._level.width == 12 and ed._level.height == 12, "尺寸调整为 12×12 生效")
	check(ed._level.validate().is_empty(), "放大后配置仍完整")
	# 缩小到 4×4 会裁掉目标点 (5,4) → 弹确认
	ed._width_stepper.set_value(4, false)
	ed._height_stepper.set_value(4, false)
	ed._on_apply_size_pressed()
	await process_frame
	check(ed._has_modal(), "缩小且裁掉物件时弹出确认框")
	_modal_finish(ed, "confirm")
	await process_frame
	await process_frame
	check(ed._level.width == 4 and ed._level.height == 4 and ed._level.targets.is_empty(), "确认后 4×4 生效且目标点被裁掉")
	ed._do_undo()
	check(ed._level.width == 12 and ed._level.height == 12 and ed._level.targets.size() == 1, "撤销恢复 12×12 与目标点")
	# 匹配开关
	ed._matching_check.button_pressed = true
	await process_frame
	check(ed._level.matching, "勾选“对应放置”写入关卡数据")
	ed._matching_check.button_pressed = false
	await process_frame
	check(not ed._level.matching, "取消“对应放置”写入关卡数据")

	print("== 3. 编辑器：无解检测与保存拦截 ==")
	# 重新进入新关卡，搭建一个无解局面：箱子在角落 (1,1)，目标在 (2,2)
	app.show_editor()
	await process_frame
	await process_frame
	st = await _wait_check(ed)
	check(st == ed.CHECK_SOLVABLE, "重进新关卡后模板再次判定为可解")
	ed._select_tool(BoardView.TOOL_ERASER)
	ed._on_cell_pressed(Vector2i(3, 4), MOUSE_BUTTON_LEFT)  # 擦掉箱子
	ed._on_cell_pressed(Vector2i(5, 4), MOUSE_BUTTON_LEFT)  # 擦掉目标
	ed._select_tool(BoardView.TOOL_BOX)
	ed._on_cell_pressed(Vector2i(1, 1), MOUSE_BUTTON_LEFT)
	ed._select_tool(BoardView.TOOL_TARGET)
	ed._on_cell_pressed(Vector2i(2, 2), MOUSE_BUTTON_LEFT)
	st = await _wait_check(ed)
	check(st == ed.CHECK_UNSOLVABLE, "角落箱子无解局面被自动检测为无解（状态：%s，原因：%s）" % [st, str(ed._check_result.get("reason", ""))])
	check(ed._level.solvable_hint == 0, "无解结论写回 solvable_hint=0")
	check(ed._check_big.text == "✗ 无解", "检测面板大字显示“✗ 无解”（实际：%s）" % ed._check_big.text)
	var files_before := _custom_files(tmp_dir)
	ed._name_edit.text = "无解测试关卡"
	ed._on_name_changed("无解测试关卡")
	ed._on_save_pressed()
	await process_frame
	check(ed._has_modal(), "无解时点击保存会弹出“当前关卡无解”提示")
	check(_custom_files(tmp_dir).size() == files_before.size(), "无解关卡未被写入磁盘")
	_modal_finish(ed, "ok")
	await process_frame
	await process_frame
	ed._on_test_play_pressed()
	await process_frame
	check(ed._has_modal(), "无解时点击试玩同样被拦截并提示")
	_modal_finish(ed, "ok")
	await process_frame
	await process_frame
	# 把目标移到箱子原位（1,1）：箱子已被擦；重新摆一个可解局面验证由无解→可解
	ed._select_tool(BoardView.TOOL_ERASER)
	ed._on_cell_pressed(Vector2i(1, 1), MOUSE_BUTTON_LEFT)
	ed._on_cell_pressed(Vector2i(2, 2), MOUSE_BUTTON_LEFT)
	ed._select_tool(BoardView.TOOL_BOX)
	ed._on_cell_pressed(Vector2i(3, 4), MOUSE_BUTTON_LEFT)
	ed._select_tool(BoardView.TOOL_TARGET)
	ed._on_cell_pressed(Vector2i(5, 4), MOUSE_BUTTON_LEFT)
	st = await _wait_check(ed)
	check(st == ed.CHECK_SOLVABLE, "调整后可解（状态：%s）" % st)

	print("== 4. 编辑器：保存、自动命名、重命名 ==")
	ed._name_edit.text = "测试关卡一"
	ed._on_name_changed("测试关卡一")
	ed._desc_edit.text = "用于自动化的测试描述"
	ed._on_description_changed()
	ed._on_save_pressed()
	st = await _wait_check(ed)
	await process_frame
	check(not ed._has_modal(), "可解关卡保存无阻断弹窗")
	check(ed._level.name == "测试关卡一" and not ed._is_new and not ed._dirty, "保存成功并更新编辑器状态")
	var files1 := _custom_files(tmp_dir)
	check(files1.size() == 1, "自制关卡文件夹中出现 1 个 JSON 文件（实际 %d）" % files1.size())
	check(files1.size() == 1 and String(files1[0]).begins_with("测试关卡一__"), "文件名以关卡名开头并置于统一文件夹")
	check(app.all_levels.size() == 9, "保存后内存关卡列表刷新为 9 个")
	# 再次进入编辑器修改名称再保存：旧文件被替换（重命名）
	app.show_editor(ed._level, false)
	await process_frame
	await process_frame
	st = await _wait_check(ed)
	ed._name_edit.text = "测试关卡一·改名"
	ed._on_name_changed("测试关卡一·改名")
	ed._on_save_pressed()
	st = await _wait_check(ed)
	await process_frame
	var files2 := _custom_files(tmp_dir)
	check(files2.size() == 1 and String(files2[0]).begins_with("测试关卡一·改名__"), "编辑器内重命名后旧文件被删除、只保留新文件")
	# 新关卡留空名称 → 自动“年-月-日-时:分”
	var t_before := LevelStore.default_name()
	app.show_editor()
	await process_frame
	await process_frame
	st = await _wait_check(ed)
	var t_after := LevelStore.default_name()
	ed._on_save_pressed()
	st = await _wait_check(ed)
	await process_frame
	check(not ed._has_modal(), "空名称新关卡保存成功")
	var auto_name: String = ed._level.name
	var re := RegEx.new()
	re.compile("^\\d{4}-\\d{2}-\\d{2}-\\d{2}:\\d{2}$")
	check(re.search(auto_name) != null, "空名称使用“年-月-日-时:分”格式（实际：%s）" % auto_name)
	check(auto_name == t_before or auto_name == t_after or (auto_name >= t_before and auto_name <= t_after), "自动名称与系统时间一致（%s ~ %s）" % [t_before, t_after])
	check(ed._name_edit.text == auto_name, "保存后名称输入框回填自动名称")
	check(_custom_files(tmp_dir).size() == 2, "统一文件夹内现有 2 个自制关卡文件")

	print("== 4b. 保存失败：专用错误弹窗，不误报“配置不完整” ==")
	var blocker := tmp_dir + "_blocker_file"
	var bf := FileAccess.open(blocker, FileAccess.WRITE)
	bf.store_string("not a directory")
	bf.close()
	var prev_override: String = LevelStore.custom_dir_override
	LevelStore.custom_dir_override = blocker + "/custom_levels"
	ed._name_edit.text = "保存失败回归测试"
	ed._on_name_changed("保存失败回归测试")
	ed._on_save_pressed()
	await process_frame
	var fail_modal := _find_modal(ed)
	check(fail_modal != null, "可解关卡保存失败时弹出错误提示框")
	var fail_text := _collect_texts(fail_modal) if fail_modal != null else ""
	check(fail_text.contains("保存失败") and fail_text.contains("无法创建可写的自制关卡文件夹"), "弹窗标题与内容直接说明保存失败原因（%s）" % fail_text.strip_edges().replace("\n", " | ").substr(0, 90))
	check(not fail_text.contains("关卡配置不完整") and not fail_text.contains("请补全"), "保存失败不再误报为“关卡配置不完整”")
	check(fail_text.contains("已尝试"), "保存失败弹窗列出尝试过的目录")
	_modal_finish(ed, "ok")
	await process_frame
	await process_frame
	LevelStore.custom_dir_override = prev_override
	DirAccess.remove_absolute(blocker)
	check(ed._level.name == "保存失败回归测试" and ed._dirty, "保存失败后关卡仍保持未保存状态")
	check(_custom_files(tmp_dir).size() == 2, "保存失败不会在统一文件夹留下半成品文件")
	check(LevelStore.list_custom().size() == 2, "恢复可写目录后仍能从统一文件夹读回 2 个关卡")

	print("== 5. 检索、排序、重命名、复制、删除（存储与菜单 UI） ==")
	# 第三个自制关卡：名称/描述用于检索与排序
	var extra := LevelData.create_template()
	extra.id = LevelStore.new_id()
	extra.name = "仓库新星"
	extra.description = "带有 zzzfindme 关键词的测试关卡"
	extra.builtin = false
	extra.file_name = ""
	var save_res: Dictionary = LevelStore.save(extra)
	check(bool(save_res.get("ok", false)), "直接通过 LevelStore 保存第三个自制关卡")
	check(_custom_files(tmp_dir).size() == 3, "统一文件夹内现有 3 个自制关卡文件")
	app.reload_levels()
	app._menu.enter()
	await process_frame
	# 关键词检索
	app._menu._search_edit.text = "zzzfindme"
	app._menu._refresh_list()
	await process_frame
	check(app._menu._current_list.size() == 1 and app._menu._current_list[0].name == "仓库新星", "按描述关键词检索得到唯一匹配（%d 个）" % app._menu._current_list.size())
	# 大小写不敏感
	app._menu._search_edit.text = "ZZZFINDME"
	app._menu._refresh_list()
	check(app._menu._current_list.size() == 1, "检索大小写不敏感")
	# 多关键词 AND
	app._menu._search_edit.text = "zzzfindme 不存在的词"
	app._menu._refresh_list()
	check(app._menu._current_list.is_empty(), "多关键词需同时匹配（空结果）")
	# 按名称检索
	app._menu._search_edit.text = "测试关卡一"
	app._menu._refresh_list()
	check(app._menu._current_list.size() == 1 and app._menu._current_list[0].name.contains("测试关卡一"), "按名称关键词检索命中自制关卡")
	# 清空检索与排序
	app._menu._search_edit.text = ""
	app._menu._refresh_list()
	check(app._menu._current_list.size() == 11, "清空搜索后显示全部 11 个关卡（实际 %d）" % app._menu._current_list.size())
	for i in LevelStore.SORT_OPTIONS.size():
		app._menu._sort_option.select(i)
		app._menu._refresh_list()
		var sorted_names: Array = []
		for lv in app._menu._current_list:
			sorted_names.append(lv.name)
		if i == 2:
			var expect: Array = sorted_names.duplicate()
			expect.sort_custom(func(a, b): return String(a).naturalnocasecmp_to(String(b)) < 0)
			check(sorted_names == expect, "按名称 A→Z 排序正确（前 3：%s）" % str(sorted_names.slice(0, 3)))
		if i == 3:
			var expect2: Array = sorted_names.duplicate()
			expect2.sort_custom(func(a, b): return String(a).naturalnocasecmp_to(String(b)) > 0)
			check(sorted_names == expect2, "按名称 Z→A 排序正确（前 3：%s）" % str(sorted_names.slice(0, 3)))
		if i == 4:
			var boxes_ok := true
			for k in range(1, app._menu._current_list.size()):
				if app._menu._current_list[k - 1].boxes.size() < app._menu._current_list[k].boxes.size():
					boxes_ok = false
			check(boxes_ok, "按箱子数量降序排序正确")
		if i == 5:
			var area_ok := true
			for k in range(1, app._menu._current_list.size()):
				var pa: int = app._menu._current_list[k - 1].width * app._menu._current_list[k - 1].height
				var pb: int = app._menu._current_list[k].width * app._menu._current_list[k].height
				if pa < pb:
					area_ok = false
			check(area_ok, "按地图面积降序排序正确")
	app._menu._sort_option.select(0)
	app._menu._refresh_list()
	# 仅看自制
	app._menu._only_custom_check.button_pressed = true
	await process_frame
	check(app._menu._current_list.size() == 3, "“仅看自制”筛选出 3 个自制关卡（实际 %d）" % app._menu._current_list.size())
	app._menu._only_custom_check.button_pressed = false
	await process_frame
	# 仅看未通关
	app._menu._only_uncleared_check.button_pressed = true
	await process_frame
	check(app._menu._current_list.size() == 11, "“仅看未通关”初始显示全部")
	app._menu._only_uncleared_check.button_pressed = false
	await process_frame
	# 重命名（存储层）
	var target_lv: LevelData = null
	for lv in app.all_levels:
		if lv.id == extra.id:
			target_lv = lv
	check(target_lv != null, "在关卡列表中定位到第三个自制关卡")
	var rr: Dictionary = LevelStore.rename_level(target_lv, "仓库新星·改")
	check(bool(rr.get("ok", false)) and target_lv.name == "仓库新星·改", "重命名自制关卡成功")
	var files3 := _custom_files(tmp_dir)
	var renamed_ok := files3.size() == 3
	var found_new := false
	for f in files3:
		if String(f).begins_with("仓库新星·改__"):
			found_new = true
		if String(f).begins_with("仓库新星__"):
			renamed_ok = false
	check(renamed_ok and found_new, "重命名后旧文件替换、文件总数不变")
	# 复制
	var dup: LevelData = LevelStore.duplicate_level(target_lv)
	check(not dup.builtin and dup.id != target_lv.id and dup.file_name == "" and dup.name == target_lv.name + " 副本", "复制关卡生成独立的新自制关卡对象")
	# 删除
	var dr: Dictionary = LevelStore.delete_level(target_lv)
	check(bool(dr.get("ok", false)) and _custom_files(tmp_dir).size() == 2, "删除自制关卡后文件从统一文件夹移除")
	app._menu._reload_and_refresh("")
	await process_frame
	check(app.all_levels.size() == 10, "删除后主菜单列表刷新为 10 个关卡（实际 %d）" % app.all_levels.size())
	# 通过主菜单按钮进入编辑器（示例关卡应复制）
	app._menu._on_edit(app.all_levels[0])
	await process_frame
	await process_frame
	check(ed.visible and ed._level.builtin == false and ed._is_new and ed._level.name.ends_with(" 副本"), "从示例关卡进入编辑器时自动复制为自制关卡")
	st = await _wait_check(ed)
	check(st == ed.CHECK_SOLVABLE, "复制的示例关卡判定为可解")
	# 未保存修改返回会弹确认；选择“不保存”
	ed._on_cell_pressed(Vector2i(1, 1), MOUSE_BUTTON_LEFT)  # 墙工具（默认）落一笔
	ed._on_stroke_ended()
	check(ed._dirty, "编辑后 dirty 标记生效")
	ed._on_back_pressed()
	await process_frame
	check(ed._has_modal(), "有未保存修改时返回弹出确认")
	_modal_finish(ed, "discard")
	await process_frame
	await process_frame
	check(app._menu.visible and not ed.visible, "选择“不保存”返回主菜单")

	print("== 6. 游玩：通关、进度、下一关、试玩入口 ==")
	var lv1: LevelData = null
	for lv in app.all_levels:
		if lv.id == "builtin_01":
			lv1 = lv
	check(lv1 != null, "定位到示例关卡 1")
	var play_idx: int = app._menu._current_list.find(lv1)
	check(play_idx >= 0, "在菜单当前列表中找到示例关卡 1（下标 %d）" % play_idx)
	var attempts_before := int(app.results.get_level("builtin_01").get("attempts", 0))
	app._menu._on_play(lv1, play_idx)
	await process_frame
	await process_frame
	var gs = app._game
	check(gs.visible and gs._state != null, "进入游玩界面并创建 GameState")
	check(gs._title_label.text == "初来乍到", "游玩界面标题为关卡名（实际：%s）" % gs._title_label.text)
	gs._move(Vector2i(1, 0))
	gs._move(Vector2i(0, -1))
	check(gs._state.pushes == 1 and gs._state.steps == 2, "通关步骤正确（推动 1、步数 2；实际 %d / %d）" % [gs._state.pushes, gs._state.steps])
	check(gs._solved, "推箱子上目标后判定通关")
	var rec: Dictionary = app.results.get_level("builtin_01")
	check(int(rec.get("clears", 0)) >= 1 and int(rec.get("best_pushes", 0)) == 1, "通关记录写入进度（clears=%d，best_pushes=%d）" % [int(rec.get("clears", 0)), int(rec.get("best_pushes", 0))])
	check(int(rec.get("attempts", 0)) == attempts_before + 1, "进入游玩时记录一次尝试")
	await create_timer(0.55).timeout
	await process_frame
	check(gs._modal != null and is_instance_valid(gs._modal), "通关后弹出通关对话框")
	if gs._modal != null:
		gs._modal._finish("retry", "")
	await process_frame
	await process_frame
	check(not gs._solved and gs._state.pushes == 0, "“再玩一次”重置关卡")
	# 上一关/下一关导航（示例关卡 1 位于当前列表末尾，先测“上一关”，再测“下一关”回到它）
	var prev_name: String = app._menu._current_list[play_idx - 1].name if play_idx > 0 else ""
	gs._goto_offset(-1)
	await process_frame
	await process_frame
	check(prev_name != "" and gs._title_label.text == prev_name, "“上一关”切换到列表中的上一关「%s」（实际：%s）" % [prev_name, gs._title_label.text])
	gs._goto_offset(1)
	await process_frame
	await process_frame
	check(gs._title_label.text == "初来乍到", "“下一关”切换回列表中的下一关「初来乍到」（实际：%s）" % gs._title_label.text)
	# 从游玩界面进入编辑器：自制关卡存在 → 继续编辑；示例关卡 → 复制
	app.open_in_editor(gs._level)
	await process_frame
	await process_frame
	check(ed.visible and ed._level.name.ends_with(" 副本") and ed._is_new, "游玩示例关卡点击编辑 → 复制为新关卡")
	# 返回不保存
	ed._on_back_pressed()
	await process_frame
	if ed._has_modal():
		_modal_finish(ed, "discard")
	await process_frame
	await process_frame
	# 菜单：自定义关卡“编辑”直接继续编辑（非复制）
	var custom_lv: LevelData = null
	for lv in app.all_levels:
		if not lv.builtin:
			custom_lv = lv
			break
	check(custom_lv != null, "存在自制关卡")
	if custom_lv != null:
		app.open_in_editor(custom_lv)
		await process_frame
		await process_frame
		check(ed.visible and ed._is_new == false and ed._level.id == custom_lv.id and ed._level.name == custom_lv.name, "编辑自制关卡直接继续编辑（不复制、不重命名）")
		st = await _wait_check(ed)
		ed._on_back_pressed()
		await process_frame
		if ed._has_modal():
			_modal_finish(ed, "discard")
		await process_frame
		await process_frame

	print("== 7. 菜单重命名/删除弹窗流程 ==")
	app.show_menu()
	await process_frame
	custom_lv = null
	for lv in app.all_levels:
		if not lv.builtin:
			custom_lv = lv
			break
	check(custom_lv != null, "定位到一个自制关卡用于菜单操作")
	if custom_lv != null:
		var cid: String = custom_lv.id
		app._menu._on_rename(custom_lv)
		await process_frame
		check(_find_modal(app._menu) != null, "点击重命名弹出输入框")
		_modal_finish(app._menu, "ok", "菜单重命名后的关卡")
		await process_frame
		await process_frame
		var renamed: LevelData = null
		for lv in app.all_levels:
			if lv.id == cid:
				renamed = lv
		check(renamed != null and renamed.name == "菜单重命名后的关卡", "菜单重命名生效（实际：%s）" % (renamed.name if renamed != null else "null"))
		var before_del: int = app.all_levels.size()
		app._menu._on_delete(renamed)
		await process_frame
		check(_find_modal(app._menu) != null, "点击删除弹出确认框")
		_modal_finish(app._menu, "delete")
		await process_frame
		await process_frame
		check(app.all_levels.size() == before_del - 1, "菜单删除后关卡列表减少 1（%d → %d）" % [before_del, app.all_levels.size()])
		check(_custom_files(tmp_dir).size() == 1, "菜单删除同步移除统一文件夹里的文件")
	print("== 7b. 随机关卡：种子输入、复现、撤销、随机生成、保存与检索 ==")
	var gen_a: LevelData = RandomLevelGenerator.generate("AB12CD34")
	var gen_b: LevelData = RandomLevelGenerator.generate("AB12CD34")
	check(gen_a != null and gen_b != null and gen_a.to_dict() == gen_b.to_dict(), "相同种子直接生成完全相同的关卡")
	check(RandomLevelGenerator.generate("bad") == null and RandomLevelGenerator.generate("AB12CD3") == null and RandomLevelGenerator.generate("AB12CD3!") == null, "非法种子不生成关卡（返回 null）")
	check(RandomLevelGenerator.normalize_seed("ab-12 cd34xyz") == "AB12CD34" and RandomLevelGenerator.is_valid_seed("AB12CD34") and not RandomLevelGenerator.is_valid_seed("ab12cd34"), "种子规范化与严格校验（8 位数字或大写字母）")
	app.show_editor()
	await process_frame
	await process_frame
	check(ed.visible and ed._seed_edit != null and ed._seed_edit.text == "" and ed._level.level_seed == "", "新建关卡默认无种子，并显示种子输入框")
	# 输入过滤：小写自动转大写、非法字符丢弃、最多 8 位
	ed._on_seed_text_changed("ab-12cd34xyz")
	check(ed._seed_edit.text == "AB12CD34", "种子输入自动转大写、过滤非法字符并截取前 8 位（实际：%s）" % ed._seed_edit.text)
	ed._seed_edit.text = "ab12cd34"
	ed._on_seed_generate_pressed()
	await process_frame
	check(ed._seed_edit.text == "AB12CD34" and ed._level.level_seed == "AB12CD34" and ed._seed_edit.text == ed._level.level_seed, "按种子生成后关卡记录同一种子（实际：%s）" % ed._level.level_seed)
	check(ed._dirty and ed._level.width >= 8 and ed._level.width <= 11 and ed._level.height >= 8 and ed._level.height <= 11 and ed._level.boxes.size() >= 2, "生成的关卡尺寸合理、箱子数量正确且标记为未保存修改")
	var ui_generated: LevelData = ed._level.clone()
	st = await _wait_check(ed)
	check(st == ed.CHECK_SOLVABLE, "种子生成的关卡自动检测为可解（状态：%s）" % st)
	var direct_gen: LevelData = RandomLevelGenerator.generate("AB12CD34")
	var same_map := direct_gen != null and ui_generated.width == direct_gen.width and ui_generated.height == direct_gen.height and ui_generated.tiles == direct_gen.tiles and ui_generated.player == direct_gen.player and ui_generated.boxes == direct_gen.boxes and ui_generated.targets == direct_gen.targets and ui_generated.matching == direct_gen.matching and ui_generated.level_seed == direct_gen.level_seed
	check(same_map, "编辑器生成结果与按种子直接生成的结果完全一致")
	# 非法种子不替换当前关卡
	var before_bad: LevelData = ed._level.clone()
	ed._seed_edit.text = "XYZ"
	ed._on_seed_generate_pressed()
	await process_frame
	check(ed._level.level_seed == before_bad.level_seed and ed._level.tiles == before_bad.tiles and ed._level.boxes == before_bad.boxes, "种子不足 8 位时不会替换当前关卡")
	check(ed._toast_label.text.contains("8 位"), "种子不合法时给出明确提示（实际：%s）" % ed._toast_label.text)
	# 撤销 / 重做生成
	ed._do_undo()
	await process_frame
	check(ed._level.level_seed == "" and ed._seed_edit.text == "" and ed._level.width == 9 and ed._level.boxes.size() == 1, "撤销生成操作后恢复原地图与空种子，并同步输入框")
	await _wait_check(ed)
	ed._do_redo()
	await process_frame
	check(ed._level.level_seed == "AB12CD34" and ed._seed_edit.text == "AB12CD34" and ed._level.boxes == ui_generated.boxes, "重做生成操作后恢复种子与生成地图")
	st = await _wait_check(ed)
	# 生成后手动修改应清除种子（避免种子与实际地图不一致），撤销可恢复
	var new_matching: bool = not bool(ed._level.matching)
	ed._matching_check.set_pressed_no_signal(new_matching)
	ed._on_matching_toggled(new_matching)
	await process_frame
	check(ed._level.level_seed == "" and ed._seed_edit.text == "", "生成后手动修改地图会自动清除种子，保证种子与当前地图一致")
	await _wait_check(ed)
	ed._do_undo()
	await process_frame
	check(ed._level.level_seed == "AB12CD34" and ed._seed_edit.text == "AB12CD34" and ed._level.boxes == ui_generated.boxes, "撤销手动修改后种子与生成地图一并恢复")
	st = await _wait_check(ed)
	# 随机生成按钮
	ed._seed_random_btn.pressed.emit()
	await process_frame
	var random_seed_text: String = ed._level.level_seed
	check(RandomLevelGenerator.is_valid_seed(random_seed_text) and ed._seed_edit.text == random_seed_text, "“随机生成新关卡”产生合法 8 位种子并同步到输入框（%s）" % random_seed_text)
	check(ed._level.validate().is_empty() and ed._level.boxes.size() >= 2, "随机生成按钮生成的关卡配置完整")
	st = await _wait_check(ed)
	check(st == ed.CHECK_SOLVABLE, "随机生成按钮生成的关卡自动检测为可解（状态：%s）" % st)
	# 保存并检查 JSON 中的 seed
	ed._name_edit.text = "种子复现测试"
	ed._on_name_changed("种子复现测试")
	var files_before_seed := _custom_files(tmp_dir).size()
	ed._request_save()
	await process_frame
	await process_frame
	check(not ed._is_new and not ed._dirty and ed._level.file_name != "", "种子生成的关卡可正常保存")
	check(_custom_files(tmp_dir).size() == files_before_seed + 1, "保存后统一文件夹新增一个关卡文件")
	var saved_path: String = LevelStore.level_path(ed._level)
	var saved_data: Dictionary = {}
	if FileAccess.file_exists(saved_path):
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(saved_path))
		if parsed is Dictionary:
			saved_data = parsed
	check(str(saved_data.get("seed", "")) == random_seed_text, "关卡 JSON 文件中保存了对应的 seed 字段（%s）" % str(saved_data.get("seed", "")))
	var saved_id: String = ed._level.id
	var saved_level: LevelData = ed._level.clone()
	ed._on_back_pressed()
	await process_frame
	await process_frame
	check(app._menu.visible, "保存后返回主菜单")
	# 主菜单可检索种子，并显示种子徽章
	app._menu._search_edit.text = random_seed_text
	app._menu._refresh_list()
	await process_frame
	var found_by_seed := false
	for lv in app._menu._current_list:
		if lv.id == saved_id:
			found_by_seed = true
	check(found_by_seed, "主菜单用种子检索能查到对应自制关卡（结果 %d 个）" % app._menu._current_list.size())
	check(_collect_texts(app._menu).contains("种子 " + random_seed_text), "主菜单关卡卡片显示种子徽章")
	app._menu._search_edit.text = ""
	app._menu._refresh_list()
	await process_frame
	# 用保存后的种子在新编辑器中复现
	app.show_editor()
	await process_frame
	await process_frame
	ed._seed_edit.text = random_seed_text
	ed._on_seed_generate_pressed()
	await process_frame
	var reproduced_ok: bool = ed._level.level_seed == saved_level.level_seed and ed._level.width == saved_level.width and ed._level.height == saved_level.height and ed._level.tiles == saved_level.tiles and ed._level.player == saved_level.player and ed._level.boxes == saved_level.boxes and ed._level.targets == saved_level.targets and ed._level.matching == saved_level.matching
	check(reproduced_ok, "在新关卡中输入保存的种子，可完整复现同一关卡")
	st = await _wait_check(ed)
	check(st == ed.CHECK_SOLVABLE, "按保存的种子复现的关卡可解（状态：%s）" % st)
	app.show_menu()
	await process_frame
	await process_frame

	print("== 8. 示例关卡整体验证（求解器逐个验证） ==")
	for lv in LevelStore.list_builtin():
		var solver := SokobanSolver.new()
		var res: Dictionary = solver.solve(lv, 15000)
		check(str(res.get("status", "")) == SokobanSolver.STATUS_SOLVABLE and int(res.get("pushes", 0)) == lv.min_pushes, "示例关卡「%s」可解，推动 %d 次（记录 min_pushes=%d）" % [lv.name, int(res.get("pushes", 0)), lv.min_pushes])

	print("")
	print("========== 测试结果：%d 通过，%d 失败 ==========" % [passes, failures.size()])
	for f in failures:
		print("  [FAILED] " + f)
	LevelStore.custom_dir_override = ""
	_remove_tree(tmp_dir)
	quit(1 if failures.size() > 0 else 0)
