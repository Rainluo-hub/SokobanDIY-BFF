class_name LevelStore
extends RefCounted
## 关卡存储与查询。
## - 示例关卡位于 res://levels/builtin
## - 自制关卡统一存放在同一个 custom_levels 文件夹中，每关一个 JSON 文件：
##   * 编辑器内运行：项目根目录的 custom_levels/（res://custom_levels）
##   * 独立版：优先 user://custom_levels（%APPDATA%\DIY推箱子\custom_levels）；
##     如果系统用户目录不可写（受限沙箱、只读用户配置等），自动改用程序所在目录的
##     custom_levels/（便携位置）；仍不可写时再改用系统临时目录下的 DIY推箱子/custom_levels。
##   * 实际使用的文件夹在首次需要时探测可写性并缓存，主菜单始终显示实际完整路径。

const BUILTIN_DIR := "res://levels/builtin"
const CUSTOM_DIR_DEV := "res://custom_levels"
const CUSTOM_DIR_USER := "user://custom_levels"
const FALLBACK_TEMP_DIR_NAME := "DIY推箱子"

## 测试时可指向临时目录，避免污染真实的自制关卡文件夹。
static var custom_dir_override: String = ""
## 测试钩子：替换候选目录列表（按优先级排列，第一个视为“首选位置”）。
static var custom_dir_candidates_override: Array = []
## 测试钩子：替换“打开文件夹”的系统调用，返回 Godot 错误码（OK / ERR_UNAUTHORIZED 等）。
static var open_folder_hook: Callable = Callable()
static var last_open_error: String = ""
## 最近一次打开文件夹失败发生在哪个阶段："dir"（目录不可用）或 "shell"（调起资源管理器失败）。
static var last_open_stage: String = ""
static var last_load_errors: Array[String] = []
## 最近一次解析目录时实际尝试过的目录（绝对路径）。
static var last_dir_attempts: Array[String] = []

static var _resolved_custom_dir: String = ""
static var _resolved_fallback: bool = false

const SORT_OPTIONS: Array = [
	{"label": "最近修改", "key": "updated_desc"},
	{"label": "最早修改", "key": "updated_asc"},
	{"label": "名称 A→Z", "key": "name_asc"},
	{"label": "名称 Z→A", "key": "name_desc"},
	{"label": "箱子数量", "key": "boxes_desc"},
	{"label": "地图面积", "key": "area_desc"},
]


# ---------------------------------------------------------------------------
# 文件夹
# ---------------------------------------------------------------------------

static func _normalize_dir(path: String) -> String:
	var g := path
	if path.contains("://"):
		g = ProjectSettings.globalize_path(path)
	g = g.replace("\\", "/")
	while g.length() > 3 and g.ends_with("/") and not g.ends_with(":/"):
		g = g.substr(0, g.length() - 1)
	return g


static func get_custom_dir_candidates() -> Array[String]:
	## 按优先级返回候选的自制关卡文件夹（可能包含 res://、user:// 或绝对路径）。
	if not custom_dir_candidates_override.is_empty():
		var overridden: Array[String] = []
		for c in custom_dir_candidates_override:
			overridden.append(str(c))
		return overridden
	var out: Array[String] = []
	if OS.has_feature("template"):
		# 独立版：用户数据目录 → 程序所在目录（便携）→ 系统临时目录。
		out.append(CUSTOM_DIR_USER)
		var exe_dir := OS.get_executable_path().get_base_dir()
		if exe_dir != "":
			out.append(exe_dir.path_join("custom_levels"))
		out.append(OS.get_temp_dir().path_join(FALLBACK_TEMP_DIR_NAME).path_join("custom_levels"))
	else:
		# 源码 / 编辑器运行：项目目录 → 用户数据目录。
		out.append(CUSTOM_DIR_DEV)
		out.append(CUSTOM_DIR_USER)
	return out


static func get_custom_dir() -> String:
	if custom_dir_override != "":
		return custom_dir_override
	if _resolved_custom_dir != "":
		return _resolved_custom_dir
	if OS.has_feature("template"):
		return CUSTOM_DIR_USER
	return CUSTOM_DIR_DEV


static func get_custom_dir_global() -> String:
	## 当前使用（或尚未解析时的首选）自制关卡文件夹的完整路径。
	if custom_dir_override != "":
		return _normalize_dir(custom_dir_override)
	if _resolved_custom_dir != "":
		return _resolved_custom_dir
	var candidates := get_custom_dir_candidates()
	if not candidates.is_empty():
		return _normalize_dir(candidates[0])
	return _normalize_dir(get_custom_dir())


static func _probe_write(global_dir: String) -> bool:
	## 在目录里真正创建、读回并删除一个探测文件；受限环境里仅检查“目录存在”并不可靠。
	var probe := global_dir.path_join(".diy_sokoban_write_test_%d.tmp" % OS.get_process_id())
	var f := FileAccess.open(probe, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string("ok")
	f.close()
	var ok := false
	var rf := FileAccess.open(probe, FileAccess.READ)
	if rf != null:
		ok = rf.get_as_text() == "ok"
		rf.close()
	DirAccess.remove_absolute(probe)
	return ok


static func _prepare_dir(global_dir: String) -> bool:
	## 确保目录存在且确实可写。
	var g := _normalize_dir(global_dir)
	if g == "":
		return false
	if not DirAccess.dir_exists_absolute(g):
		var err := DirAccess.make_dir_recursive_absolute(g)
		if err != OK and not DirAccess.dir_exists_absolute(g):
			return false
	# 某些受限环境里 make_dir_recursive_absolute 可能返回 OK 却没有真正落盘，这里再确认。
	if not DirAccess.dir_exists_absolute(g):
		return false
	return _probe_write(g)


static func ensure_custom_dir() -> bool:
	## 解析并准备当前可用的自制关卡文件夹。成功解析后缓存路径，直到目录失效为止。
	if custom_dir_override != "":
		last_dir_attempts.clear()
		var override_dir := _normalize_dir(custom_dir_override)
		last_dir_attempts.append(override_dir)
		return _prepare_dir(override_dir)
	if _resolved_custom_dir != "" and DirAccess.dir_exists_absolute(_resolved_custom_dir):
		return true
	_resolved_custom_dir = ""
	_resolved_fallback = false
	last_dir_attempts.clear()
	var candidates := get_custom_dir_candidates()
	for i in candidates.size():
		var g := _normalize_dir(candidates[i])
		if g == "" or last_dir_attempts.has(g):
			continue
		last_dir_attempts.append(g)
		if _prepare_dir(g):
			_resolved_custom_dir = g
			_resolved_fallback = i > 0
			return true
	return false


static func reset_custom_dir_resolution() -> void:
	## 测试或切换运行环境时清除目录解析缓存。
	_resolved_custom_dir = ""
	_resolved_fallback = false
	last_dir_attempts.clear()


static func is_custom_dir_fallback() -> bool:
	## 当前是否因为首选目录不可写而改用了备用目录。
	if custom_dir_override != "":
		return false
	return _resolved_fallback


static func dir_failure_message() -> String:
	var tried := "；".join(last_dir_attempts)
	if tried == "":
		tried = get_custom_dir_global()
	return "无法创建可写的自制关卡文件夹（已尝试：%s）" % tried


static func progress_path_for(custom_global: String) -> String:
	## 独立版使用自定义数据目录时，进度文件跟随自制关卡文件夹的父目录存放，
	## 这样便携版 / 临时回退目录下的关卡与通关记录总是一起移动。
	if custom_global == "" or custom_global == _normalize_dir(CUSTOM_DIR_USER):
		return "user://progress.json"
	return custom_global.get_base_dir().path_join("progress.json")


static func get_progress_save_path() -> String:
	## 在 ensure_custom_dir() 之后调用。主位置与开发模式沿用 user://progress.json。
	if custom_dir_override != "":
		return "user://progress.json"
	if not OS.has_feature("template"):
		return "user://progress.json"
	if _resolved_custom_dir == "":
		return "user://progress.json"
	return progress_path_for(_resolved_custom_dir)


static func open_custom_folder() -> bool:
	## 打开当前使用的自制关卡文件夹。
	## 返回 true 仅代表系统已接受“打开文件夹”的请求；失败时 last_open_error 给出原因。
	last_open_error = ""
	last_open_stage = ""
	if not ensure_custom_dir():
		last_open_stage = "dir"
		last_open_error = dir_failure_message()
		return false
	var path := get_custom_dir_global()
	var err: int = OK
	if open_folder_hook.is_valid():
		err = int(open_folder_hook.call(path))
	else:
		err = OS.shell_open(path)
	if err != OK:
		last_open_stage = "shell"
		last_open_error = "系统未能调起文件资源管理器（错误码 %d）。当前运行环境可能限制了程序打开资源管理器。" % err
		return false
	return true


# ---------------------------------------------------------------------------
# 默认命名与时间
# ---------------------------------------------------------------------------

static func default_name() -> String:
	return LevelData.default_name_for_now()


static func default_name_from_timestamp(ts_ms: int) -> String:
	## 以给定系统时间生成「年-月-日-时:分」格式名称。
	if ts_ms <= 0:
		return LevelData.default_name_for_now()
	var bias: int = int(Time.get_time_zone_from_system().get("bias", 0))
	var d := Time.get_datetime_dict_from_unix_time(int(ts_ms / 1000) + bias * 60)
	return "%04d-%02d-%02d-%02d:%02d" % [d["year"], d["month"], d["day"], d["hour"], d["minute"]]


static func format_time(ts_ms: int) -> String:
	if ts_ms <= 0:
		return "—"
	var bias: int = int(Time.get_time_zone_from_system().get("bias", 0))
	var d := Time.get_datetime_dict_from_unix_time(int(ts_ms / 1000) + bias * 60)
	return "%04d-%02d-%02d %02d:%02d" % [d["year"], d["month"], d["day"], d["hour"], d["minute"]]


static func format_time_short(ts_ms: int) -> String:
	if ts_ms <= 0:
		return ""
	var bias: int = int(Time.get_time_zone_from_system().get("bias", 0))
	var d := Time.get_datetime_dict_from_unix_time(int(ts_ms / 1000) + bias * 60)
	return "%04d-%02d-%02d %02d:%02d" % [d["year"], d["month"], d["day"], d["hour"], d["minute"]]


# ---------------------------------------------------------------------------
# 读取
# ---------------------------------------------------------------------------

static func list_builtin() -> Array:
	last_load_errors = []
	var out: Array = []
	var dir := DirAccess.open(BUILTIN_DIR)
	if dir == null:
		last_load_errors.append("找不到示例关卡目录：%s" % BUILTIN_DIR)
		return out
	var files: Array = []
	for f in dir.get_files():
		if f.to_lower().ends_with(".json"):
			files.append(f)
	files.sort()
	for f in files:
		var path: String = BUILTIN_DIR + "/" + str(f)
		var lv := _load_level_file(path, true)
		if lv != null:
			lv.file_name = str(f)
			if lv.id == "":
				lv.id = "builtin_" + str(f).get_basename()
			out.append(lv)
	out.sort_custom(func(a, b):
		if a.order != b.order:
			return a.order < b.order
		return a.name.naturalnocasecmp_to(b.name) < 0
	)
	return out


static func list_custom() -> Array:
	last_load_errors = []
	var out: Array = []
	if not ensure_custom_dir():
		last_load_errors.append(dir_failure_message())
		return out
	var dir := DirAccess.open(get_custom_dir())
	if dir == null:
		last_load_errors.append("无法打开自制关卡文件夹：%s" % get_custom_dir_global())
		return out
	var files: Array = []
	for f in dir.get_files():
		if f.to_lower().ends_with(".json"):
			files.append(f)
	files.sort()
	var seen_ids: Dictionary = {}
	for f in files:
		var path: String = get_custom_dir() + "/" + str(f)
		var lv := _load_level_file(path, false)
		if lv == null:
			continue
		lv.builtin = false
		lv.file_name = str(f)
		if lv.id == "":
			lv.id = "file_" + str(f).get_basename()
		if seen_ids.has(lv.id):
			# 极端情况下（手动复制文件）保证 id 唯一，避免界面选中错乱。
			lv.id = lv.id + "_" + str(f).get_basename().right(4)
		seen_ids[lv.id] = true
		if lv.name.strip_edges() == "":
			lv.name = default_name_from_timestamp(lv.updated_at if lv.updated_at > 0 else LevelData.now_ms())
		out.append(lv)
	return out


static func _load_level_file(path: String, is_builtin: bool) -> LevelData:
	if not FileAccess.file_exists(path):
		last_load_errors.append("文件不存在：%s" % path)
		return null
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		last_load_errors.append("无法读取：%s" % path)
		return null
	var text := f.get_as_text()
	f.close()
	var parsed: Variant = JSON.parse_string(text)
	if not (parsed is Dictionary):
		last_load_errors.append("JSON 格式错误，已跳过：%s" % path)
		return null
	var data: Dictionary = parsed
	if not data.has("width") or not data.has("height") or not data.has("tiles"):
		last_load_errors.append("缺少必要字段，已跳过：%s" % path)
		return null
	if int(data.get("format", 1)) > LevelData.FORMAT_VERSION:
		last_load_errors.append("关卡版本较新，已跳过：%s" % path)
		return null
	var lv := LevelData.from_dict(data)
	lv.builtin = is_builtin
	if lv.created_at <= 0:
		lv.created_at = lv.updated_at if lv.updated_at > 0 else LevelData.now_ms()
	if lv.updated_at <= 0:
		lv.updated_at = lv.created_at
	return lv


# ---------------------------------------------------------------------------
# 写入 / 重命名 / 删除
# ---------------------------------------------------------------------------

static func new_id() -> String:
	var stamp := int(Time.get_unix_time_from_system() * 1000.0)
	for _attempt in 8:
		var rand_part := randi() & 0xFFFFF
		var candidate := "u%x%05x" % [stamp, rand_part]
		if not FileAccess.file_exists(get_custom_dir() + "/" + candidate + ".json"):
			return candidate
	return "u%x" % (randi() & 0x7FFFFFFF)


static func _sanitize_file_part(raw: String) -> String:
	var s := raw.strip_edges()
	for bad in ["<", ">", ":", "\"", "/", "\\", "|", "?", "*"]:
		s = s.replace(bad, "_")
	for i in 32:
		s = s.replace(char(i), " " if i >= 9 else "")
	s = s.strip_edges()
	while s.ends_with("."):
		s = s.substr(0, s.length() - 1)
	if s.length() > 36:
		s = s.substr(0, 36).strip_edges()
	if s == "":
		s = "未命名"
	return s


static func target_file_name(level: LevelData) -> String:
	return _sanitize_file_part(level.name) + "__" + level.id + ".json"


static func level_path(level: LevelData) -> String:
	if level.file_name == "":
		return ""
	return get_custom_dir_global().path_join(level.file_name).replace("\\", "/")


static func save(level: LevelData) -> Dictionary:
	## 保存自制关卡。空名称会使用系统时间「年-月-日-时:分」命名。
	## 返回 { ok, message, path, file_name }。
	if level == null:
		return {"ok": false, "message": "没有可保存的关卡", "path": ""}
	if not ensure_custom_dir():
		return {"ok": false, "message": dir_failure_message(), "path": ""}
	var now := LevelData.now_ms()
	if level.builtin or level.id == "":
		# 复制内置关卡或新关卡：分配新 id，避免覆盖内置关卡。
		level.builtin = false
		level.id = new_id()
		level.file_name = ""
	if level.created_at <= 0:
		level.created_at = now
	level.updated_at = now
	var clean_name := level.name.strip_edges()
	if clean_name == "":
		clean_name = default_name()
	level.name = clean_name
	level.min_pushes = maxi(0, level.min_pushes)

	var new_file := target_file_name(level)
	var old_file := level.file_name
	var dir_global := get_custom_dir_global()
	var target_global := dir_global.path_join(new_file)
	var json_text := JSON.stringify(level.to_dict(), "\t")
	var file := FileAccess.open(target_global, FileAccess.WRITE)
	if file == null:
		return {"ok": false, "message": "无法写入文件：%s" % target_global, "path": ""}
	file.store_string(json_text)
	file.close()
	if old_file != "" and old_file != new_file:
		var old_global := dir_global.path_join(old_file.get_file())
		if FileAccess.file_exists(old_global):
			DirAccess.remove_absolute(old_global)
	level.file_name = new_file
	return {
		"ok": true,
		"message": "已保存到 %s" % target_global,
		"path": target_global,
		"file_name": new_file,
	}


static func rename_level(level: LevelData, new_name: String) -> Dictionary:
	if level == null or level.builtin:
		return {"ok": false, "message": "只能重命名自制关卡", "path": ""}
	var clean := new_name.strip_edges()
	if clean == "":
		clean = default_name()
	level.name = clean
	return save(level)


static func delete_level(level: LevelData) -> Dictionary:
	if level == null or level.builtin:
		return {"ok": false, "message": "只能删除自制关卡"}
	var dir_global := get_custom_dir_global()
	var fname := level.file_name.get_file()
	if fname == "":
		fname = target_file_name(level)
	var global := dir_global.path_join(fname)
	if not FileAccess.file_exists(global):
		return {"ok": false, "message": "关卡文件已不存在：%s" % global}
	var err := DirAccess.remove_absolute(global)
	if err != OK:
		return {"ok": false, "message": "删除文件失败（错误码 %d）" % err}
	level.file_name = ""
	return {"ok": true, "message": "已删除「%s」" % level.name}


static func duplicate_level(level: LevelData) -> LevelData:
	## 复制为新的自制关卡（尚未写入磁盘）。
	var copy := level.clone()
	copy.builtin = false
	copy.id = new_id()
	copy.file_name = ""
	copy.name = level.name + " 副本"
	copy.created_at = LevelData.now_ms()
	copy.updated_at = copy.created_at
	return copy


# ---------------------------------------------------------------------------
# 检索与排序
# ---------------------------------------------------------------------------

static func query(levels: Array, search_text: String, sort_index: int) -> Array:
	var q := search_text.strip_edges().to_lower()
	var out: Array = []
	for lv in levels:
		if not (lv is LevelData):
			continue
		var item: LevelData = lv
		if q == "":
			out.append(item)
			continue
		# 搜索范围：名称、描述、种子（种子本身只含数字和大写字母，to_lower 后统一按小写匹配）
		var hay: String = (item.name + "\n" + item.description + "\n" + item.level_seed + "\n种子 " + item.level_seed).to_lower()
		var ok := true
		for token in q.split(" ", false):
			if not hay.contains(token):
				ok = false
				break
		if ok:
			out.append(item)
	var idx := clampi(sort_index, 0, SORT_OPTIONS.size() - 1)
	out.sort_custom(func(a, b): return _compare_levels(a, b, idx))
	return out


static func _compare_levels(a: LevelData, b: LevelData, sort_index: int) -> bool:
	var key: String = str(SORT_OPTIONS[clampi(sort_index, 0, SORT_OPTIONS.size() - 1)]["key"])
	var cmp := 0
	match key:
		"updated_desc":
			if a.updated_at != b.updated_at:
				return a.updated_at > b.updated_at
		"updated_asc":
			if a.updated_at != b.updated_at:
				return a.updated_at < b.updated_at
		"name_asc":
			cmp = a.name.naturalnocasecmp_to(b.name)
			if cmp != 0:
				return cmp < 0
		"name_desc":
			cmp = a.name.naturalnocasecmp_to(b.name)
			if cmp != 0:
				return cmp > 0
		"boxes_desc":
			if a.boxes.size() != b.boxes.size():
				return a.boxes.size() > b.boxes.size()
		"area_desc":
			var aa := a.width * a.height
			var ab := b.width * b.height
			if aa != ab:
				return aa > ab
		_:
			pass
	# 稳定的次级排序
	if a.builtin != b.builtin:
		return a.builtin
	if a.updated_at != b.updated_at:
		return a.updated_at > b.updated_at
	cmp = a.name.naturalnocasecmp_to(b.name)
	if cmp != 0:
		return cmp < 0
	return a.id < b.id
