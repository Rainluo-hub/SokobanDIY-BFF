class_name ResultStore
extends RefCounted
## 游玩进度与最佳成绩（默认保存于 user://progress.json，不写入关卡文件夹）。
## 独立版回退到便携 / 临时关卡文件夹时，App 会把 save_path 指向该文件夹旁的 progress.json。
## 每个关卡记录：尝试次数 attempts、通关次数 clears、最佳推动数 best_pushes、最佳步数 best_moves、
## 最佳用时 best_time_ms，以及最近一次通关数据。

const SAVE_PATH := "user://progress.json"

var save_path: String = SAVE_PATH
var levels: Dictionary = {}


func load_data() -> void:
	levels = {}
	if not FileAccess.file_exists(save_path):
		return
	var f := FileAccess.open(save_path, FileAccess.READ)
	if f == null:
		return
	var text := f.get_as_text()
	f.close()
	var parsed: Variant = JSON.parse_string(text)
	if parsed is Dictionary:
		var raw: Variant = parsed.get("levels", {})
		if raw is Dictionary:
			levels = raw
		# 规范化类型
		for key in levels.keys():
			var item = levels[key]
			if not (item is Dictionary):
				levels.erase(key)
				continue
			item["attempts"] = int(item.get("attempts", 0))
			item["clears"] = int(item.get("clears", 0))
			item["best_pushes"] = int(item.get("best_pushes", 0))
			item["best_moves"] = int(item.get("best_moves", 0))
			item["best_time_ms"] = int(item.get("best_time_ms", 0))


func save_data() -> bool:
	var f := FileAccess.open(save_path, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify({"version": 1, "levels": levels}, "\t"))
	f.close()
	return true


func get_level(level_id: String) -> Dictionary:
	if levels.has(level_id) and levels[level_id] is Dictionary:
		return levels[level_id]
	return {}


func record_attempt(level_id: String) -> void:
	if level_id.is_empty():
		return
	var rec := _ensure(level_id)
	rec["attempts"] = int(rec.get("attempts", 0)) + 1
	save_data()


func record_clear(level_id: String, pushes: int, moves: int, time_ms: int) -> Dictionary:
	## 记录一次通关，返回 { "first_clear": bool, "new_best_pushes": bool, "new_best_moves": bool, "new_best_time": bool }。
	var out := {
		"first_clear": false,
		"new_best_pushes": false,
		"new_best_moves": false,
		"new_best_time": false,
	}
	if level_id.is_empty():
		return out
	var rec := _ensure(level_id)
	var clears := int(rec.get("clears", 0))
	out["first_clear"] = clears == 0
	rec["clears"] = clears + 1
	var bp := int(rec.get("best_pushes", 0))
	if bp <= 0 or pushes < bp:
		rec["best_pushes"] = pushes
		out["new_best_pushes"] = true
	var bm := int(rec.get("best_moves", 0))
	if bm <= 0 or moves < bm:
		rec["best_moves"] = moves
		out["new_best_moves"] = true
	var bt := int(rec.get("best_time_ms", 0))
	if bt <= 0 or time_ms < bt:
		rec["best_time_ms"] = time_ms
		out["new_best_time"] = true
	rec["last_pushes"] = pushes
	rec["last_moves"] = moves
	rec["last_time_ms"] = time_ms
	rec["last_cleared_at"] = LevelData.now_ms()
	save_data()
	return out


func forget_level(level_id: String) -> void:
	if levels.erase(level_id):
		save_data()


func total_clears() -> int:
	var n := 0
	for key in levels:
		n += int(levels[key].get("clears", 0))
	return n


func total_attempts() -> int:
	var n := 0
	for key in levels:
		n += int(levels[key].get("attempts", 0))
	return n


func cleared_level_count() -> int:
	var n := 0
	for key in levels:
		if int(levels[key].get("clears", 0)) > 0:
			n += 1
	return n


func _ensure(level_id: String) -> Dictionary:
	if not levels.has(level_id) or not (levels[level_id] is Dictionary):
		levels[level_id] = {
			"attempts": 0,
			"clears": 0,
			"best_pushes": 0,
			"best_moves": 0,
			"best_time_ms": 0,
		}
	return levels[level_id]
