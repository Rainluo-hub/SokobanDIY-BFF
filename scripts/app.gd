extends Control
## 应用入口：持有全局状态（关卡列表、游玩进度）并在主菜单 / 游玩 / 编辑器三个界面之间切换。

var all_levels: Array = []
var results: ResultStore = null

var _menu: MenuScreen = null
var _game: GameScreen = null
var _editor: EditorScreen = null
var _current: Control = null


func _ready() -> void:
	name = "App"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	theme = ThemeBuilder.build()
	get_window().title = "推箱子工坊"
	LevelStore.ensure_custom_dir()
	results = ResultStore.new()
	results.save_path = LevelStore.get_progress_save_path()
	results.load_data()
	_menu = MenuScreen.new(self)
	_add_screen(_menu)
	_game = GameScreen.new(self)
	_add_screen(_game)
	_editor = EditorScreen.new(self)
	_add_screen(_editor)
	reload_levels()
	show_menu()


func _add_screen(screen: Control) -> void:
	add_child(screen)
	screen.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	screen.visible = false


func _activate(screen: Control) -> void:
	for child in [_menu, _game, _editor]:
		if child != null and child != screen:
			child.visible = false
	_current = screen
	screen.visible = true
	if screen.get_parent() == self:
		move_child(screen, get_child_count() - 1)


# ---------------------------------------------------------------------------
# 关卡列表与进度
# ---------------------------------------------------------------------------

func reload_levels() -> void:
	LevelStore.last_load_errors.clear()
	var builtin: Array = LevelStore.list_builtin()
	var custom: Array = LevelStore.list_custom()
	all_levels = []
	all_levels.append_array(builtin)
	all_levels.append_array(custom)


func record_attempt(level: LevelData) -> void:
	if level == null or results == null:
		return
	results.record_attempt(level.id)


func record_clear(level: LevelData, pushes: int, moves: int, time_ms: int) -> Dictionary:
	if level == null or results == null:
		return {}
	return results.record_clear(level.id, pushes, moves, time_ms)


func is_level_cleared(level_id: String) -> bool:
	if level_id == "" or results == null:
		return false
	var rec: Dictionary = results.get_level(level_id)
	return int(rec.get("clears", 0)) > 0


func forget_level_progress(level_id: String) -> void:
	if results != null:
		results.forget_level(level_id)


# ---------------------------------------------------------------------------
# 界面切换
# ---------------------------------------------------------------------------

func show_menu() -> void:
	_activate(_menu)
	_menu.enter()


func show_game(level: LevelData, playlist: Array = [], index: int = 0) -> void:
	if level == null:
		show_menu()
		return
	_activate(_game)
	_game.enter(level, playlist, index)


func show_editor(level: LevelData = null, is_new: bool = true, hint: String = "") -> void:
	_activate(_editor)
	_editor.enter(level, is_new, hint)


func open_in_editor(level: LevelData) -> void:
	## 从主菜单或游玩界面进入编辑器：
	## - 示例关卡始终复制为新的自制关卡，不修改内置数据；
	## - 磁盘上已存在的自制关卡直接继续编辑；
	## - 尚未保存的新关卡（例如从试玩返回）保留内存修改，保存时再落盘。
	if level == null:
		show_editor()
		return
	if level.builtin:
		var copy: LevelData = LevelStore.duplicate_level(level)
		show_editor(copy, true, "示例关卡已复制为自制关卡，保存后会存入自制关卡文件夹")
		return
	var path := LevelStore.level_path(level)
	if level.id != "" and path != "" and FileAccess.file_exists(path):
		show_editor(level, false, "")
		return
	show_editor(level, true, "这是尚未保存的新关卡，保存后会存入自制关卡文件夹")
