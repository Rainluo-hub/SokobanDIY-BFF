extends SceneTree
## 存储与可写目录回退测试（headless）：
## 首选目录不可写时自动改用备用目录、全部候选失败时正确报错、进度文件路径与 ResultStore 自定义路径。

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
	create_timer(60.0).timeout.connect(func() -> void:
		print("!! 测试超时，强制退出")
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


func _write_blocker_file(path: String) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f != null:
		f.store_string("not a directory")
		f.close()


func _run() -> void:
	var tmp_root := ProjectSettings.globalize_path("res://tests/tmp_storage_test").replace("\\", "/")
	_remove_tree(tmp_root)
	DirAccess.make_dir_recursive_absolute(tmp_root)

	var old_override := LevelStore.custom_dir_override
	var old_candidates := LevelStore.custom_dir_candidates_override.duplicate()
	LevelStore.custom_dir_override = ""
	LevelStore.custom_dir_candidates_override = []

	print("== A. 首选目录不可写时自动回退到备用目录 ==")
	var blocked_parent := tmp_root.path_join("blocked_parent")
	_write_blocker_file(blocked_parent)
	var primary := blocked_parent.path_join("custom_levels")
	var fallback := tmp_root.path_join("portable").path_join("custom_levels")
	LevelStore.custom_dir_candidates_override = [primary, fallback]
	LevelStore.reset_custom_dir_resolution()
	check(LevelStore.ensure_custom_dir(), "候选 1 的父路径是文件而无法创建时，继续尝试候选 2 并成功")
	check(LevelStore.get_custom_dir_global() == fallback, "解析结果为备用目录：%s" % LevelStore.get_custom_dir_global())
	check(LevelStore.is_custom_dir_fallback(), "is_custom_dir_fallback() 标记为备用位置")
	check(DirAccess.dir_exists_absolute(fallback), "备用目录已真实创建")
	check(LevelStore.last_dir_attempts.size() == 2 and LevelStore.last_dir_attempts[0] == primary.replace("\\", "/") and LevelStore.last_dir_attempts[1] == fallback, "记录了两条候选的尝试顺序")
	check(not FileAccess.file_exists(fallback.path_join(".diy_sokoban_write_test_%d.tmp" % OS.get_process_id())), "写入探测文件已清理")

	var lv := LevelData.create_template()
	lv.name = "回退保存测试"
	lv.description = "保存到备用目录"
	var res: Dictionary = LevelStore.save(lv)
	check(bool(res.get("ok", false)), "回退目录下 LevelStore.save 成功（%s）" % str(res.get("message", "")))
	var saved_path := str(res.get("path", ""))
	check(saved_path.begins_with(fallback + "/") and FileAccess.file_exists(saved_path), "关卡文件写入备用目录：%s" % saved_path)
	check(lv.file_name != "" and saved_path.get_file() == lv.file_name, "保存后记录文件名")
	var listed := LevelStore.list_custom()
	check(listed.size() == 1 and listed[0].name == "回退保存测试" and not listed[0].builtin, "list_custom 能从备用目录读回关卡")
	check(LevelStore.get_custom_dir_global() == fallback, "再次调用仍稳定解析到备用目录")

	var fallback_progress := fallback.get_base_dir().path_join("progress.json")
	check(LevelStore.progress_path_for(fallback) == fallback_progress, "备用目录的进度文件位于其父目录：%s" % fallback_progress)
	check(LevelStore.progress_path_for(LevelStore._normalize_dir(LevelStore.CUSTOM_DIR_USER)) == "user://progress.json", "默认用户目录仍使用 user://progress.json")
	check(LevelStore.progress_path_for("") == "user://progress.json", "空目录参数回退为 user://progress.json")

	print("== B. ResultStore 自定义 save_path ==")
	var rs := ResultStore.new()
	check(rs.save_path == ResultStore.SAVE_PATH and rs.save_path == "user://progress.json", "ResultStore 默认路径保持不变")
	rs.save_path = fallback_progress
	check(rs.save_data(), "ResultStore 可写入自定义进度路径")
	rs.record_attempt(lv.id)
	var rr: Dictionary = rs.record_clear(lv.id, 3, 7, 1500)
	check(bool(rr.get("first_clear", false)), "首次通关记录成功")
	var ls := ResultStore.new()
	ls.save_path = fallback_progress
	ls.load_data()
	var rec: Dictionary = ls.get_level(lv.id)
	check(int(rec.get("attempts", 0)) == 1 and int(rec.get("clears", 0)) == 1, "自定义路径的进度可重新读取（尝试 1 次、通关 1 次）")
	check(int(rec.get("best_pushes", 0)) == 3 and int(rec.get("best_moves", 0)) == 7 and int(rec.get("best_time_ms", 0)) == 1500, "最佳成绩字段完整写入并读回")
	check(FileAccess.file_exists(fallback_progress), "进度文件确实位于备用目录旁：%s" % fallback_progress)

	var del: Dictionary = LevelStore.delete_level(lv)
	check(bool(del.get("ok", false)) and not FileAccess.file_exists(saved_path), "备用目录中的关卡可删除，文件同步移除")
	check(LevelStore.list_custom().is_empty(), "删除后备用目录列表为空")

	print("== C. 全部候选目录都不可写 ==")
	var blocked_parent2 := tmp_root.path_join("blocked_parent2")
	_write_blocker_file(blocked_parent2)
	LevelStore.custom_dir_candidates_override = [blocked_parent.path_join("other"), blocked_parent2.path_join("custom_levels")]
	LevelStore.reset_custom_dir_resolution()
	check(not LevelStore.ensure_custom_dir(), "所有候选都无法创建时 ensure_custom_dir 返回 false")
	check(not LevelStore.is_custom_dir_fallback(), "失败时不会标记为备用位置")
	check(LevelStore.last_dir_attempts.size() == 2, "失败时同样记录尝试过的候选")
	check(LevelStore.dir_failure_message().contains("已尝试") and LevelStore.dir_failure_message().contains("blocked_parent2"), "失败信息包含已尝试的目录")
	var fail_save: Dictionary = LevelStore.save(LevelData.create_template())
	check(not bool(fail_save.get("ok", true)) and str(fail_save.get("message", "")).contains("已尝试"), "全部失败时保存返回 ok=false 且说明原因")
	LevelStore.last_load_errors.clear()
	var none := LevelStore.list_custom()
	check(none.is_empty() and LevelStore.last_load_errors.size() == 1 and LevelStore.last_load_errors[0].contains("已尝试"), "全部失败时读取返回空列表并记录错误")

	print("== D. 测试覆盖目录与恢复 ==")
	LevelStore.custom_dir_candidates_override = []
	var override_dir := tmp_root.path_join("override").path_join("custom_levels")
	LevelStore.custom_dir_override = override_dir
	LevelStore.reset_custom_dir_resolution()
	check(LevelStore.ensure_custom_dir(), "custom_dir_override 指向的目录可创建")
	check(LevelStore.get_custom_dir_global() == override_dir and not LevelStore.is_custom_dir_fallback(), "覆盖目录优先于自动候选，且不标记为备用")
	var ov_lv := LevelData.create_template()
	ov_lv.name = "覆盖目录测试"
	var ov_res: Dictionary = LevelStore.save(ov_lv)
	check(bool(ov_res.get("ok", false)) and str(ov_res.get("path", "")).begins_with(override_dir + "/"), "保存仍写入 custom_dir_override 指定的目录")
	LevelStore.custom_dir_override = old_override
	LevelStore.custom_dir_candidates_override = old_candidates
	LevelStore.reset_custom_dir_resolution()

	print("")
	print("========== 存储回退测试结果：%d 通过，%d 失败 ==========" % [passes, failures.size()])
	for f in failures:
		print("  [FAILED] " + f)
	_remove_tree(tmp_root)
	quit(1 if failures.size() > 0 else 0)
