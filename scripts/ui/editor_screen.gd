class_name EditorScreen
extends Control
## 关卡编辑器：绘制地图、放置物件、设置对应放置、自动检测是否有解、保存到统一文件夹。
## 可解性检测在后台线程中执行并带防抖；无解或配置不完整时在界面内实时提示。

const MAX_UNDO := 80
const CHECK_IDLE := "idle"
const CHECK_CHECKING := "checking"
const CHECK_SOLVABLE := "solvable"
const CHECK_UNSOLVABLE := "unsolvable"
const CHECK_TIMEOUT := "timeout"
const CHECK_INVALID := "invalid"
const PAINT_TOOLS: Array = [BoardView.TOOL_FLOOR, BoardView.TOOL_WALL, BoardView.TOOL_VOID]
const DEFAULT_CHECK_LIMIT_MS := 6000
const EXTENDED_CHECK_LIMIT_MS := 20000
const CHECK_DEBOUNCE_MS := 260
const FOOTER_HINT := "小提示：修改地图后会自动检测是否有解；若显示“无解”，请按右侧原因调整布置。"
const SHORTCUT_HINT := "Ctrl+Z 撤销 · Ctrl+Y 重做 · Ctrl+S 保存 · Esc 返回"
const TOOL_DEFS := [
	{"id": BoardView.TOOL_FLOOR, "name": "地板", "icon": "res://assets/icons/tool_floor.svg", "tip": "把格子变成可行走的地板，可按住左键拖动连续绘制"},
	{"id": BoardView.TOOL_WALL, "name": "墙", "icon": "res://assets/icons/tool_wall.svg", "tip": "不可推动的障碍物；可拖动连续绘制，会清除格上的物件"},
	{"id": BoardView.TOOL_VOID, "name": "虚空", "icon": "res://assets/icons/tool_void.svg", "tip": "地图外的空白区域，不可行走；可拖动连续绘制"},
	{"id": BoardView.TOOL_PLAYER, "name": "人物", "icon": "res://assets/icons/tool_player.svg", "tip": "放置或移动人物的初始位置（每关一个）"},
	{"id": BoardView.TOOL_BOX, "name": "箱子", "icon": "res://assets/icons/tool_box.svg", "tip": "放置箱子；重复点击同一格可更改它的配对编号"},
	{"id": BoardView.TOOL_TARGET, "name": "目标点", "icon": "res://assets/icons/tool_target.svg", "tip": "箱子最终需要放置的位置；重复点击同一格可更改编号"},
	{"id": BoardView.TOOL_ERASER, "name": "橡皮擦", "icon": "res://assets/icons/tool_eraser.svg", "tip": "擦除格子上的物件（箱子→目标点→人物），不改变地形"},
]

var _app = null

# 关卡与编辑状态
var _level: LevelData = null
var _is_new: bool = true
var _dirty: bool = false
var _current_tool: int = BoardView.TOOL_WALL
var _active_group: int = 1
var _undo_stack: Array = []
var _redo_stack: Array = []
var _stroke_active: bool = false
var _stroke_before: LevelData = null
var _stroke_changed: bool = false

# 节点
var _header_title: Label
var _header_sub: Label
var _name_edit: LineEdit
var _desc_edit: TextEdit
var _seed_edit: LineEdit
var _seed_generate_btn: Button
var _seed_random_btn: Button
var _seed_normalizing: bool = false
var _width_stepper: Stepper
var _height_stepper: Stepper
var _matching_check: CheckBox
var _group_stepper: Stepper
var _group_swatch: ColorRect
var _tool_hint_label: RichTextLabel
var _board: BoardView
var _undo_btn: Button
var _redo_btn: Button
var _tool_buttons: Dictionary = {}

# 检测卡片
var _check_badge_slot: HBoxContainer
var _check_big: Label
var _check_detail: Label
var _recheck_btn: Button
var _extend_btn: Button

# 物件统计卡片
var _object_summary_label: Label
var _group_box: VBoxContainer

# 提示
var _toast_label: Label
var _toast_active: bool = false
var _toast_until_ms: int = 0

# 后台可解性检测
var _check_state: String = CHECK_IDLE
var _check_result: Dictionary = {}
var _pending_check: bool = false
var _check_generation: int = 0
var _check_ready_at_ms: int = 0
var _solve_thread: Thread = null
var _solve_cancel: Dictionary = {}
var _worker_generation: int = 0
var _worker_result: Dictionary = {}
var _worker_time_limit_ms: int = DEFAULT_CHECK_LIMIT_MS
var _save_after_check: bool = false
var _test_after_check: bool = false
var _exit_after_save: bool = false


func _init(app = null) -> void:
	_app = app
	name = "EditorScreen"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_process(true)
	_build_ui()


# ---------------------------------------------------------------------------
# 生命周期
# ---------------------------------------------------------------------------

func enter(level: LevelData = null, is_new: bool = true, hint: String = "") -> void:
	_shutdown_worker()
	_level = level
	if _level == null:
		_level = LevelData.create_template()
		_level.id = LevelStore.new_id()
		_level.file_name = ""
		_level.builtin = false
		_level.name = ""
		_level.description = ""
		_level.created_at = LevelData.now_ms()
		_level.updated_at = _level.created_at
		_is_new = true
	else:
		_is_new = is_new
	_dirty = false
	_undo_stack.clear()
	_redo_stack.clear()
	_stroke_active = false
	_stroke_before = null
	_stroke_changed = false
	_check_state = CHECK_IDLE
	_check_result = {}
	_pending_check = false
	_check_generation += 1
	_save_after_check = false
	_test_after_check = false
	_exit_after_save = false
	_worker_time_limit_ms = DEFAULT_CHECK_LIMIT_MS
	_current_tool = BoardView.TOOL_WALL
	_active_group = 1
	if _level.matching:
		var used: Array = _level.used_groups()
		if not used.is_empty():
			_active_group = clampi(int(used[0]), 1, 12)

	_name_edit.text = _level.name
	_desc_edit.text = _level.description
	_seed_normalizing = false
	_seed_edit.text = _level.level_seed
	_width_stepper.set_value(_level.width, false)
	_height_stepper.set_value(_level.height, false)
	_matching_check.set_pressed_no_signal(_level.matching)
	_group_stepper.set_value(_active_group, false)
	_board.set_mode(BoardView.MODE_EDITOR)
	_board.set_level(_level)
	_board.reset_view()
	_select_tool(_current_tool)
	_update_group_swatch()
	_update_header()
	_update_object_stats()
	_update_undo_buttons()
	_toast_active = false
	_toast_label.text = FOOTER_HINT
	_toast_label.add_theme_color_override("font_color", ThemeBuilder.TEXT_FAINT)
	_schedule_check()
	if hint != "":
		_toast(hint, ThemeBuilder.INFO, 4.0)


func _exit_tree() -> void:
	_shutdown_worker()


func _process(_delta: float) -> void:
	# 轮询后台检测线程（不阻塞主线程）。
	if _solve_thread != null and not _solve_thread.is_alive():
		_solve_thread.wait_to_finish()
		_solve_thread = null
		var gen := _worker_generation
		var res := _worker_result
		if gen == _check_generation and not _pending_check:
			_apply_check_result(res)
	# 防抖结束后启动新一轮检测（若上一轮仍在取消中，则等它结束后自动启动）。
	if _pending_check and _solve_thread == null and Time.get_ticks_msec() >= _check_ready_at_ms:
		_pending_check = false
		_start_worker(_worker_time_limit_ms)
	# 提示条自动恢复。
	if _toast_active and _toast_label != null and Time.get_ticks_msec() >= _toast_until_ms:
		_toast_active = false
		_toast_label.text = FOOTER_HINT
		_toast_label.add_theme_color_override("font_color", ThemeBuilder.TEXT_FAINT)


# ---------------------------------------------------------------------------
# 界面构建
# ---------------------------------------------------------------------------

func _build_ui() -> void:
	var bg := TextureRect.new()
	bg.texture = UIKit.load_texture("res://assets/bg.svg")
	bg.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	bg.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bg)

	var root_margin := MarginContainer.new()
	root_margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root_margin.add_theme_constant_override("margin_left", 24)
	root_margin.add_theme_constant_override("margin_right", 24)
	root_margin.add_theme_constant_override("margin_top", 14)
	root_margin.add_theme_constant_override("margin_bottom", 10)
	add_child(root_margin)

	var root := UIKit.vbox(10)
	root_margin.add_child(root)

	# ---------------- 顶部标题栏 ----------------
	var header := UIKit.hbox(10)
	root.add_child(header)

	var back_btn := UIKit.button("← 返回", "GhostButton", "返回主菜单；有未保存的修改时会先询问")
	back_btn.pressed.connect(_on_back_pressed)
	header.add_child(back_btn)

	var title_box := UIKit.vbox(2)
	title_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(title_box)
	_header_title = UIKit.title_label("编辑关卡", 24)
	_header_title.clip_text = true
	_header_title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	title_box.add_child(_header_title)
	_header_sub = UIKit.label("", 12, ThemeBuilder.TEXT_DIM)
	_header_sub.clip_text = true
	_header_sub.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	title_box.add_child(_header_sub)

	_undo_btn = UIKit.icon_button("res://assets/icons/undo.svg", "撤销", "GhostButton", "撤销上一步（Ctrl+Z）")
	_undo_btn.pressed.connect(_do_undo)
	header.add_child(_undo_btn)

	_redo_btn = UIKit.icon_button("res://assets/icons/redo.svg", "重做", "GhostButton", "重做被撤销的步骤（Ctrl+Y）")
	_redo_btn.pressed.connect(_do_redo)
	header.add_child(_redo_btn)

	var test_btn := UIKit.icon_button("res://assets/icons/play.svg", "试玩", "GhostButton", "直接用当前地图试玩（会先检查是否有解，不要求已保存）")
	test_btn.pressed.connect(_on_test_play_pressed)
	header.add_child(test_btn)

	var save_btn := UIKit.icon_button("res://assets/icons/save.svg", "保存关卡", "PrimaryButton", "保存到统一的自制关卡文件夹（Ctrl+S）")
	save_btn.pressed.connect(_on_save_pressed)
	header.add_child(save_btn)

	# ---------------- 主体三栏 ----------------
	var body := UIKit.hbox(12)
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(body)

	var left_scroll := ScrollContainer.new()
	left_scroll.custom_minimum_size = Vector2(238, 0)
	left_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	left_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_child(left_scroll)
	var left_col := UIKit.vbox(10)
	left_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left_col.custom_minimum_size = Vector2(218, 0)
	left_scroll.add_child(left_col)
	_build_tools_card(left_col)
	_build_tool_options_card(left_col)
	_build_map_card(left_col)

	var center := UIKit.vbox(8)
	center.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	center.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_child(center)
	_build_board_area(center)

	var right_scroll := ScrollContainer.new()
	right_scroll.custom_minimum_size = Vector2(304, 0)
	right_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	right_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_child(right_scroll)
	var right_col := UIKit.vbox(10)
	right_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right_col.custom_minimum_size = Vector2(284, 0)
	right_scroll.add_child(right_col)
	_build_random_card(right_col)
	_build_info_card(right_col)
	_build_check_card(right_col)
	_build_objects_card(right_col)

	# ---------------- 底部提示条 ----------------
	var footer := UIKit.hbox(10)
	root.add_child(footer)
	_toast_label = UIKit.label(FOOTER_HINT, 12, ThemeBuilder.TEXT_FAINT, false, true)
	_toast_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	footer.add_child(_toast_label)
	footer.add_child(UIKit.label(SHORTCUT_HINT, 12, ThemeBuilder.TEXT_FAINT))


func _build_tools_card(parent: VBoxContainer) -> void:
	var card := UIKit.card_panel(14)
	parent.add_child(card)
	var v := UIKit.vbox(7)
	card.add_child(v)
	v.add_child(UIKit.label("绘制工具", 16, ThemeBuilder.TEXT, true))
	v.add_child(UIKit.label("左键绘制 · 右键擦除 · 可拖动连续画", 11, ThemeBuilder.TEXT_DIM, false, true))
	var tool_grid := GridContainer.new()
	tool_grid.columns = 2
	tool_grid.add_theme_constant_override("h_separation", 6)
	tool_grid.add_theme_constant_override("v_separation", 6)
	v.add_child(tool_grid)
	for def in TOOL_DEFS:
		var tool_id := int(def["id"])
		var btn := UIKit.icon_button(str(def["icon"]), str(def["name"]), "", str(def["tip"]))
		btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		btn.custom_minimum_size = Vector2(0, 34)
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		btn.pressed.connect(func() -> void: _select_tool(tool_id))
		tool_grid.add_child(btn)
		_tool_buttons[tool_id] = btn


func _build_tool_options_card(parent: VBoxContainer) -> void:
	var card := UIKit.card_panel(14)
	parent.add_child(card)
	var v := UIKit.vbox(8)
	card.add_child(v)
	v.add_child(UIKit.label("工具选项", 16, ThemeBuilder.TEXT, true))
	var row := UIKit.hbox(8)
	row.add_child(UIKit.label("配对编号", 13, ThemeBuilder.TEXT_DIM))
	_group_stepper = Stepper.new(1, 12, 1)
	_group_stepper.tooltip_text = "箱子与目标点的配对编号（1–12）；仅开启“对应放置”后生效"
	_group_stepper.value_changed.connect(_on_group_changed)
	row.add_child(_group_stepper)
	row.add_child(UIKit.spacer())
	_group_swatch = ColorRect.new()
	_group_swatch.custom_minimum_size = Vector2(22, 22)
	_group_swatch.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_group_swatch.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(_group_swatch)
	v.add_child(row)
	_tool_hint_label = UIKit.rich_hint("", 12, ThemeBuilder.TEXT_DIM)
	v.add_child(_tool_hint_label)


func _build_map_card(parent: VBoxContainer) -> void:
	var card := UIKit.card_panel(14)
	parent.add_child(card)
	var v := UIKit.vbox(8)
	card.add_child(v)
	v.add_child(UIKit.label("地图尺寸", 16, ThemeBuilder.TEXT, true))

	var width_row := UIKit.hbox(8)
	width_row.add_child(UIKit.label("宽度", 13, ThemeBuilder.TEXT_DIM))
	_width_stepper = Stepper.new(1, LevelData.MAX_SIZE, 9)
	_width_stepper.tooltip_text = "地图宽度（1–64 格）"
	width_row.add_child(_width_stepper)
	v.add_child(width_row)

	var height_row := UIKit.hbox(8)
	height_row.add_child(UIKit.label("高度", 13, ThemeBuilder.TEXT_DIM))
	_height_stepper = Stepper.new(1, LevelData.MAX_SIZE, 9)
	_height_stepper.tooltip_text = "地图高度（1–64 格）"
	height_row.add_child(_height_stepper)
	v.add_child(height_row)

	var apply_btn := UIKit.button("应用尺寸", "PrimaryButton", "按所选宽高调整地图；缩小会裁掉超出新范围的物体")
	apply_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	apply_btn.custom_minimum_size = Vector2(0, 38)
	apply_btn.pressed.connect(_on_apply_size_pressed)
	v.add_child(apply_btn)

	v.add_child(UIKit.label("快捷尺寸（点击后直接调整，缩小时会先确认）", 11, ThemeBuilder.TEXT_FAINT, false, true))
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 6)
	grid.add_theme_constant_override("v_separation", 6)
	v.add_child(grid)
	for sz in [[12, 12], [16, 16], [24, 24], [32, 32]]:
		var qw := int(sz[0])
		var qh := int(sz[1])
		var qbtn := UIKit.button("%d×%d" % [qw, qh], "SmallButton", "把地图调整为 %d×%d" % [qw, qh])
		qbtn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		qbtn.pressed.connect(func() -> void: _on_quick_size(qw, qh))
		grid.add_child(qbtn)

	v.add_child(UIKit.hline())
	v.add_child(UIKit.label("地图清理", 13, ThemeBuilder.TEXT, true))
	var clean_row := UIKit.hbox(6)
	v.add_child(clean_row)
	var fill_btn := UIKit.button("铺满地板", "SmallButton", "把所有虚空和墙变成地板，保留箱子、目标点和人物")
	fill_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	fill_btn.pressed.connect(_on_fill_floor_pressed)
	clean_row.add_child(fill_btn)
	var clear_btn := UIKit.button("清空地图", "SmallButton", "把整张地图变为虚空，并清除所有箱子、目标点和人物")
	clear_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	clear_btn.pressed.connect(_on_clear_map_pressed)
	clean_row.add_child(clear_btn)
	v.add_child(UIKit.label("提示：地图最大 64×64；扩展出来的新区域默认为虚空，可用“铺满地板”快速打底。", 11, ThemeBuilder.TEXT_FAINT, false, true))


func _build_random_card(parent: VBoxContainer) -> void:
	var card := UIKit.card_panel(14)
	parent.add_child(card)
	var v := UIKit.vbox(7)
	card.add_child(v)
	var head := UIKit.hbox(6)
	v.add_child(head)
	head.add_child(UIKit.label("随机关卡", 16, ThemeBuilder.TEXT, true))
	head.add_child(UIKit.spacer())
	head.add_child(UIKit.badge("种子可复现", ThemeBuilder.TEAL, Color(ThemeBuilder.TEAL, 0.14), 11))
	v.add_child(UIKit.label("种子（8 位数字或大写字母）", 12, ThemeBuilder.TEXT_DIM))
	var seed_row := UIKit.hbox(6)
	v.add_child(seed_row)
	_seed_edit = LineEdit.new()
	_seed_edit.placeholder_text = "例如 AB12CD34"
	_seed_edit.max_length = 8
	_seed_edit.custom_minimum_size = Vector2(0, 38)
	_seed_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_seed_edit.add_theme_font_size_override("font_size", 15)
	_seed_edit.tooltip_text = "输入 8 位种子（只能是数字 0-9 或大写字母 A-Z）；相同种子必定生成相同关卡"
	_seed_edit.text_changed.connect(_on_seed_text_changed)
	_seed_edit.text_submitted.connect(func(_t: String) -> void: _on_seed_generate_pressed())
	seed_row.add_child(_seed_edit)
	_seed_generate_btn = UIKit.button("按种子生成", "SmallButton", "用左侧输入的种子生成关卡；种子不合法时不会替换当前地图")
	_seed_generate_btn.custom_minimum_size = Vector2(96, 38)
	_seed_generate_btn.pressed.connect(_on_seed_generate_pressed)
	seed_row.add_child(_seed_generate_btn)
	_seed_random_btn = UIKit.button("随机生成新关卡", "PrimaryButton", "随机生成一个 8 位种子，并立即按该种子生成关卡")
	_seed_random_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_seed_random_btn.custom_minimum_size = Vector2(0, 38)
	_seed_random_btn.pressed.connect(_on_seed_random_pressed)
	v.add_child(_seed_random_btn)
	v.add_child(UIKit.label("相同种子总是生成完全相同的关卡。生成会替换当前地图、物件和对应放置设置，可用「撤销」恢复；种子会随关卡保存，并可在主菜单搜索。生成后若手动修改地图，种子会自动清除。", 11, ThemeBuilder.TEXT_FAINT, false, true))


func _build_info_card(parent: VBoxContainer) -> void:
	var card := UIKit.card_panel(14)
	parent.add_child(card)
	var v := UIKit.vbox(7)
	card.add_child(v)
	v.add_child(UIKit.label("关卡信息", 16, ThemeBuilder.TEXT, true))

	v.add_child(UIKit.label("关卡名称", 12, ThemeBuilder.TEXT_DIM))
	var name_row := UIKit.hbox(6)
	v.add_child(name_row)
	_name_edit = LineEdit.new()
	_name_edit.placeholder_text = "留空则自动命名"
	_name_edit.max_length = 40
	_name_edit.custom_minimum_size = Vector2(0, 38)
	_name_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_name_edit.add_theme_font_size_override("font_size", 14)
	_name_edit.tooltip_text = "自定义关卡名称；留空保存时会自动命名为“年-月-日-时:分”"
	_name_edit.text_changed.connect(_on_name_changed)
	name_row.add_child(_name_edit)
	var auto_btn := UIKit.button("自动", "SmallButton", "用当前系统时间生成名称（年-月-日-时:分）")
	auto_btn.pressed.connect(_on_auto_name_pressed)
	name_row.add_child(auto_btn)
	v.add_child(UIKit.label("留空时保存将使用系统时间命名，格式：年-月-日-时:分", 11, ThemeBuilder.TEXT_FAINT, false, true))

	v.add_child(UIKit.label("关卡描述（可选）", 12, ThemeBuilder.TEXT_DIM))
	_desc_edit = TextEdit.new()
	_desc_edit.placeholder_text = "记录关卡灵感、玩法提示或背景故事…"
	_desc_edit.custom_minimum_size = Vector2(0, 76)
	_desc_edit.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	_desc_edit.add_theme_font_size_override("font_size", 13)
	_desc_edit.text_changed.connect(_on_description_changed)
	v.add_child(_desc_edit)


func _build_check_card(parent: VBoxContainer) -> void:
	var card := UIKit.card_panel(14)
	parent.add_child(card)
	var v := UIKit.vbox(8)
	card.add_child(v)
	var head := UIKit.hbox(8)
	v.add_child(head)
	head.add_child(UIKit.label("可解性检测", 16, ThemeBuilder.TEXT, true))
	head.add_child(UIKit.spacer())
	_check_badge_slot = UIKit.hbox(0)
	head.add_child(_check_badge_slot)

	_check_big = UIKit.label("等待检测", 20, ThemeBuilder.TEXT, true)
	v.add_child(_check_big)
	_check_detail = UIKit.label("", 12, ThemeBuilder.TEXT_DIM, false, true)
	v.add_child(_check_detail)

	var btn_row := UIKit.hbox(6)
	v.add_child(btn_row)
	_recheck_btn = UIKit.button("重新检测", "SmallButton", "立即重新运行可解性检测")
	_recheck_btn.pressed.connect(_on_recheck_pressed)
	btn_row.add_child(_recheck_btn)
	_extend_btn = UIKit.button("延长检测（20 秒）", "SmallButton", "检测超时时，继续搜索最多 20 秒")
	_extend_btn.pressed.connect(_on_extend_check_pressed)
	_extend_btn.visible = false
	btn_row.add_child(_extend_btn)


func _build_objects_card(parent: VBoxContainer) -> void:
	var card := UIKit.card_panel(14)
	parent.add_child(card)
	var v := UIKit.vbox(8)
	card.add_child(v)
	v.add_child(UIKit.label("物件统计", 16, ThemeBuilder.TEXT, true))
	_matching_check = CheckBox.new()
	_matching_check.text = "对应放置（箱子必须进入相同编号的目标格）"
	_matching_check.tooltip_text = "开启后，每个箱子的配对编号必须与它进入的目标点编号一致；关闭后任意箱子可放进任意目标格"
	_matching_check.add_theme_font_size_override("font_size", 13)
	_matching_check.add_theme_color_override("font_color", ThemeBuilder.TEXT)
	_matching_check.add_theme_color_override("font_hover_color", ThemeBuilder.ACCENT_HOVER)
	_matching_check.add_theme_color_override("font_pressed_color", ThemeBuilder.TEXT)
	_matching_check.add_theme_color_override("font_focus_color", ThemeBuilder.TEXT)
	_matching_check.toggled.connect(_on_matching_toggled)
	v.add_child(_matching_check)
	_object_summary_label = UIKit.label("", 13, ThemeBuilder.TEXT, true)
	v.add_child(_object_summary_label)
	_group_box = UIKit.vbox(6)
	v.add_child(_group_box)
	v.add_child(UIKit.label("操作提示：先选“箱子”或“目标点”，再选择上方的配对编号，然后点击地图放置。", 11, ThemeBuilder.TEXT_FAINT, false, true))


func _build_board_area(parent: VBoxContainer) -> void:
	var card := UIKit.card_panel(10)
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.size_flags_vertical = Control.SIZE_EXPAND_FILL
	parent.add_child(card)
	var v := UIKit.vbox(6)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.size_flags_vertical = Control.SIZE_EXPAND_FILL
	card.add_child(v)

	_board = BoardView.new()
	_board.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_board.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_board.custom_minimum_size = Vector2(360, 360)
	_board.cell_pressed.connect(_on_cell_pressed)
	_board.cell_drag.connect(_on_cell_drag)
	_board.stroke_ended.connect(_on_stroke_ended)
	v.add_child(_board)

	var footer := UIKit.hbox(8)
	v.add_child(footer)
	var hint := UIKit.label("滚轮缩放 · 中键拖动平移 · 拖动连续绘制地形 · 右键擦除", 12, ThemeBuilder.TEXT_FAINT, false, true)
	hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	footer.add_child(hint)
	var minus_btn := UIKit.button("−", "SmallButton", "缩小视图")
	minus_btn.custom_minimum_size = Vector2(34, 30)
	minus_btn.pressed.connect(func() -> void: _board.zoom_by(1.0 / 1.18))
	footer.add_child(minus_btn)
	var plus_btn := UIKit.button("+", "SmallButton", "放大视图")
	plus_btn.custom_minimum_size = Vector2(34, 30)
	plus_btn.pressed.connect(func() -> void: _board.zoom_by(1.18))
	footer.add_child(plus_btn)
	var fit_btn := UIKit.button("重置视图", "SmallButton", "恢复 1:1 缩放并居中地图")
	fit_btn.pressed.connect(func() -> void: _board.reset_view())
	footer.add_child(fit_btn)


# ---------------------------------------------------------------------------
# 提示 / 头部 / 状态刷新
# ---------------------------------------------------------------------------

func _toast(text: String, color: Color = ThemeBuilder.TEXT_DIM, duration: float = 3.0) -> void:
	if _toast_label == null:
		return
	_toast_label.text = text
	_toast_label.add_theme_color_override("font_color", color)
	_toast_active = true
	_toast_until_ms = Time.get_ticks_msec() + int(duration * 1000.0)


func _update_header() -> void:
	if _level == null or _header_title == null:
		return
	var display_name := _level.name.strip_edges()
	if display_name == "":
		display_name = "未命名关卡"
	_header_title.text = ("● " if _dirty else "") + display_name
	_header_title.add_theme_color_override("font_color", ThemeBuilder.ACCENT if _dirty else ThemeBuilder.TEXT)
	var seed_part := ""
	if _level.level_seed != "":
		seed_part = " · 种子 %s" % _level.level_seed
	if _is_new:
		_header_sub.text = "新关卡（尚未保存）%s · 名称留空时保存将用系统时间自动命名：年-月-日-时:分" % seed_part
	else:
		_header_sub.text = "自制关卡%s · 名称留空时自动命名 · 已开启自动可解性检测" % seed_part


func _update_undo_buttons() -> void:
	if _undo_btn != null:
		_undo_btn.disabled = _undo_stack.is_empty()
	if _redo_btn != null:
		_redo_btn.disabled = _redo_stack.is_empty()


func _set_check_badge(text: String, color: Color) -> void:
	if _check_badge_slot == null:
		return
	for child in _check_badge_slot.get_children():
		_check_badge_slot.remove_child(child)
		child.queue_free()
	_check_badge_slot.add_child(UIKit.badge(text, color, Color(color, 0.16), 12))


func _update_check_panel() -> void:
	if _check_big == null:
		return
	_recheck_btn.disabled = false
	_extend_btn.visible = false
	match _check_state:
		CHECK_CHECKING:
			_set_check_badge("检测中", ThemeBuilder.INFO)
			_set_check_big("检测中…", ThemeBuilder.INFO)
			_check_detail.text = "正在自动检测当前关卡是否有解，请稍候…\n检测在后台线程中运行，不会卡住编辑操作。"
			_recheck_btn.disabled = true
		CHECK_SOLVABLE:
			_set_check_badge("可解", ThemeBuilder.SUCCESS)
			_set_check_big("✓ 可解", ThemeBuilder.SUCCESS)
			var pushes := int(_check_result.get("pushes", 0))
			var expanded := int(_check_result.get("expanded", 0))
			var elapsed := int(_check_result.get("elapsed_ms", 0))
			var text := ""
			if pushes <= 0:
				text = "初始状态已经满足所有目标（最少推动 0 次）。"
			else:
				text = "最少推动 %d 次即可通关。" % pushes
			text += "\n搜索 %d 个状态 · 用时 %s；当前关卡有解，可以保存或试玩。" % [expanded, _format_ms(elapsed)]
			_check_detail.text = text
		CHECK_UNSOLVABLE:
			_set_check_badge("无解", ThemeBuilder.DANGER)
			_set_check_big("✗ 无解", ThemeBuilder.DANGER)
			var reason := str(_check_result.get("reason", ""))
			if reason == "":
				reason = "当前布置无法把所有箱子推到目标点。"
			var expanded2 := int(_check_result.get("expanded", 0))
			var elapsed2 := int(_check_result.get("elapsed_ms", 0))
			_check_detail.text = "自动检测判定当前关卡无解。\n原因：%s\n请调整箱子、目标点、墙或地图边界的位置，让关卡变得有解。\n（搜索 %d 个状态 · 用时 %s）" % [reason, expanded2, _format_ms(elapsed2)]
		CHECK_TIMEOUT:
			_set_check_badge("检测超时", ThemeBuilder.WARNING)
			_set_check_big("检测超时", ThemeBuilder.WARNING)
			var expanded3 := int(_check_result.get("expanded", 0))
			var elapsed3 := int(_check_result.get("elapsed_ms", 0))
			_check_detail.text = "未能在限定时间内判定是否有解（已搜索 %d 个状态，用时 %s）。\n关卡可能非常复杂，也可能无解；可点击“延长检测（20 秒）”继续搜索，或简化地图后再试。" % [expanded3, _format_ms(elapsed3)]
			_extend_btn.visible = true
		CHECK_INVALID:
			_set_check_badge("待完善", ThemeBuilder.WARNING)
			_set_check_big("配置不完整", ThemeBuilder.WARNING)
			var errors: PackedStringArray = _check_result.get("errors", PackedStringArray())
			var lines := PackedStringArray()
			for i in mini(errors.size(), 6):
				lines.append("· " + str(errors[i]))
			if errors.size() > 6:
				lines.append("· ……还有 %d 项" % (errors.size() - 6))
			_check_detail.text = "补全以下内容后会自动开始可解性检测：\n" + "\n".join(lines)
		_:
			_set_check_badge("等待", ThemeBuilder.TEXT_DIM)
			_set_check_big("等待检测", ThemeBuilder.TEXT_DIM)
			_check_detail.text = "修改地图后会自动检测当前关卡是否有解。"


func _set_check_big(text: String, color: Color) -> void:
	_check_big.text = text
	_check_big.add_theme_color_override("font_color", color)


func _update_object_stats() -> void:
	if _level == null or _object_summary_label == null:
		return
	var nb := _level.boxes.size()
	var nt := _level.targets.size()
	_object_summary_label.text = "箱子 %d 个   ·   目标点 %d 个   ·   对应放置：%s" % [nb, nt, "开" if _level.matching else "关"]
	for child in _group_box.get_children():
		_group_box.remove_child(child)
		child.queue_free()
	if not _level.matching:
		_group_box.add_child(UIKit.label("当前为“任意对应”：箱子推进任意目标格即可。\n开启“对应放置”后，每个编号的箱子必须进入同编号的目标格。", 12, ThemeBuilder.TEXT_DIM, false, true))
		return
	var counts: Dictionary = _level.group_counts()
	var keys: Array = counts.keys()
	keys.sort()
	if keys.is_empty():
		_group_box.add_child(UIKit.label("还没有箱子或目标点。", 12, ThemeBuilder.TEXT_FAINT, false, true))
		return
	for g in keys:
		var group_id := int(g)
		var nb_g := int(counts[g].get("boxes", 0))
		var nt_g := int(counts[g].get("targets", 0))
		var balanced := nb_g == nt_g
		var row := UIKit.hbox(6)
		var sw := ColorRect.new()
		sw.color = BoardView.group_color(group_id)
		sw.custom_minimum_size = Vector2(12, 12)
		sw.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		sw.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(sw)
		row.add_child(UIKit.label("编号 %d" % group_id, 13, ThemeBuilder.TEXT, true))
		row.add_child(UIKit.spacer())
		row.add_child(UIKit.label("箱 %d / 标 %d %s" % [nb_g, nt_g, "✓" if balanced else "!"], 13, ThemeBuilder.SUCCESS if balanced else ThemeBuilder.DANGER, not balanced))
		_group_box.add_child(row)


static func _format_ms(ms: int) -> String:
	if ms < 1000:
		return "%d 毫秒" % maxi(ms, 0)
	return "%.2f 秒" % (float(ms) / 1000.0)


func _has_modal() -> bool:
	for child in get_children():
		if child is ModalDialog and not child.is_queued_for_deletion():
			return true
	return false


# ---------------------------------------------------------------------------
# 工具与悬停
# ---------------------------------------------------------------------------

func _select_tool(tool: int) -> void:
	_current_tool = clampi(tool, BoardView.TOOL_FLOOR, BoardView.TOOL_ERASER)
	for tid in _tool_buttons.keys():
		var btn: Button = _tool_buttons[tid]
		_style_tool_button(btn, int(tid) == _current_tool)
	if _board != null:
		_board.set_hover_tool(_current_tool, _active_group)
	_update_tool_hint()


func _style_tool_button(btn: Button, selected: bool) -> void:
	var bg_n := Color("2a4268") if selected else ThemeBuilder.PANEL_ALT
	var border := ThemeBuilder.ACCENT if selected else ThemeBuilder.BORDER
	var normal := ThemeBuilder.panel_box(bg_n, border, 10, 8)
	var hover := ThemeBuilder.panel_box(bg_n.lightened(0.06), ThemeBuilder.ACCENT_HOVER if selected else ThemeBuilder.BORDER_LIGHT, 10, 8)
	var pressed_box := ThemeBuilder.panel_box(bg_n.darkened(0.08), border, 10, 8)
	var focus_box := ThemeBuilder.box(Color(0, 0, 0, 0), ThemeBuilder.ACCENT, 10, 2)
	btn.add_theme_stylebox_override("normal", normal)
	btn.add_theme_stylebox_override("hover", hover)
	btn.add_theme_stylebox_override("pressed", pressed_box)
	btn.add_theme_stylebox_override("focus", focus_box)
	btn.add_theme_color_override("font_color", ThemeBuilder.ACCENT if selected else ThemeBuilder.TEXT)
	btn.add_theme_color_override("font_hover_color", ThemeBuilder.ACCENT_HOVER if selected else ThemeBuilder.TEXT)
	btn.add_theme_color_override("font_pressed_color", ThemeBuilder.ACCENT_PRESSED if selected else ThemeBuilder.TEXT)
	btn.add_theme_color_override("font_focus_color", ThemeBuilder.ACCENT if selected else ThemeBuilder.TEXT)


func _update_tool_hint() -> void:
	if _tool_hint_label == null:
		return
	var note := ""
	match _current_tool:
		BoardView.TOOL_FLOOR:
			note = "地板：把格子变成可行走的地面。可按住左键拖动，连续绘制。"
		BoardView.TOOL_WALL:
			note = "墙：不可推动的障碍物。可按住左键拖动连续绘制，会清除该格上的箱子、目标点和人物。"
		BoardView.TOOL_VOID:
			note = "虚空：地图外的空白，不可行走。可按住左键拖动连续绘制。"
		BoardView.TOOL_PLAYER:
			note = "人物：左键点击走廊中的地板，放置或移动人物初始位置（每关一个）。"
		BoardView.TOOL_BOX:
			note = "箱子：左键点击地板放置箱子；再点同一格可把它的配对编号改为当前编号。"
		BoardView.TOOL_TARGET:
			note = "目标点：左键点击地板放置目标点；再点同一格可把它的配对编号改为当前编号。"
		BoardView.TOOL_ERASER:
			note = "橡皮擦：左键或右键点击格子，依次擦除箱子→目标点→人物（不改变地形）。"
	if _current_tool == BoardView.TOOL_BOX or _current_tool == BoardView.TOOL_TARGET:
		if _level != null and _level.matching:
			note += "\n当前编号：%d（已开启对应放置：箱子必须进入同编号目标点）" % _active_group
		else:
			note += "\n当前编号：%d（未开启对应放置时编号暂不参与判定，可在右侧开启）" % _active_group
	_tool_hint_label.text = note


func _on_group_changed(v: int) -> void:
	_active_group = clampi(v, 1, 12)
	if _group_stepper.value != _active_group:
		_group_stepper.set_value(_active_group, false)
	_update_group_swatch()
	if _board != null:
		_board.set_hover_tool(_current_tool, _active_group)


func _update_group_swatch() -> void:
	if _group_swatch != null:
		_group_swatch.color = BoardView.group_color(_active_group)
	_update_tool_hint()


# ---------------------------------------------------------------------------
# 地图编辑
# ---------------------------------------------------------------------------

func _on_cell_pressed(cell: Vector2i, button: int) -> void:
	if _level == null or _has_modal():
		return
	if button == MOUSE_BUTTON_RIGHT:
		var before_r := _level.clone()
		if _erase_at(cell):
			_finalize_action(before_r)
		return
	if _current_tool == BoardView.TOOL_ERASER:
		var before_e := _level.clone()
		if _erase_at(cell):
			_finalize_action(before_e)
		return
	if _current_tool in PAINT_TOOLS:
		_stroke_active = true
		_stroke_before = _level.clone()
		_stroke_changed = false
		if _apply_tool(_current_tool, cell):
			_stroke_changed = true
			_invalidate_seed_for_manual_edit()
			_dirty = true
			_after_edit()
	else:
		var before := _level.clone()
		if _apply_tool(_current_tool, cell):
			_finalize_action(before)


func _on_cell_drag(cell: Vector2i) -> void:
	if _level == null or not _stroke_active:
		return
	if not (_current_tool in PAINT_TOOLS):
		return
	if _apply_tool(_current_tool, cell):
		_stroke_changed = true
		_invalidate_seed_for_manual_edit()
		_dirty = true
		_after_edit()


func _on_stroke_ended() -> void:
	if not _stroke_active:
		return
	_stroke_active = false
	if _stroke_changed and _stroke_before != null:
		_push_undo(_stroke_before)
		_redo_stack.clear()
		_update_undo_buttons()
		_update_header()
	_stroke_before = null
	_stroke_changed = false


func _apply_tool(tool: int, cell: Vector2i) -> bool:
	var x := cell.x
	var y := cell.y
	if not _level.in_bounds(x, y):
		return false
	var tile := _level.get_tile(x, y)
	match tool:
		BoardView.TOOL_FLOOR:
			if tile == LevelData.FLOOR:
				return false
			_level.set_tile(x, y, LevelData.FLOOR)
			return true
		BoardView.TOOL_WALL:
			if tile == LevelData.WALL:
				return false
			_level.set_tile(x, y, LevelData.WALL)
			return true
		BoardView.TOOL_VOID:
			if tile == LevelData.VOID:
				return false
			_level.set_tile(x, y, LevelData.VOID)
			return true
		BoardView.TOOL_PLAYER:
			if _level.has_box_at(x, y):
				_toast("人物不能和箱子放在同一格，请先移开箱子或换一格放置人物。", ThemeBuilder.WARNING)
				return false
			if tile != LevelData.FLOOR:
				_toast("人物必须站在地板上：请先用地板工具铺出地面。", ThemeBuilder.WARNING)
				return false
			if _level.player == cell:
				return false
			_level.player = cell
			return true
		BoardView.TOOL_BOX:
			if _level.player == cell:
				_toast("人物所在格不能再放箱子：请先移动人物，或换一格放箱子。", ThemeBuilder.WARNING)
				return false
			var bi := _level.box_index_at(x, y)
			if bi >= 0:
				if int(_level.boxes[bi]["group"]) == _active_group:
					return false
				_level.boxes[bi]["group"] = _active_group
				return true
			if tile != LevelData.FLOOR:
				_level.set_tile(x, y, LevelData.FLOOR)
			return _level.add_box(cell, _active_group)
		BoardView.TOOL_TARGET:
			var ti := _level.target_index_at(x, y)
			if ti >= 0:
				if int(_level.targets[ti]["group"]) == _active_group:
					return false
				_level.targets[ti]["group"] = _active_group
				return true
			if tile != LevelData.FLOOR:
				_level.set_tile(x, y, LevelData.FLOOR)
			return _level.add_target(cell, _active_group)
	return false


func _erase_at(cell: Vector2i) -> bool:
	if _level == null or not _level.in_bounds(cell.x, cell.y):
		return false
	if _level.remove_box_at(cell):
		return true
	if _level.remove_target_at(cell):
		return true
	if _level.player == cell:
		_level.player = Vector2i(-1, -1)
		return true
	return false


func _push_undo(before: LevelData) -> void:
	if before == null:
		return
	_undo_stack.append(before)
	while _undo_stack.size() > MAX_UNDO:
		_undo_stack.pop_front()


func _finalize_action(before: LevelData) -> void:
	_invalidate_seed_for_manual_edit()
	_push_undo(before)
	_redo_stack.clear()
	_dirty = true
	_after_edit()


func _invalidate_seed_for_manual_edit() -> void:
	## 生成后的关卡一旦被手动修改，就不再与“按种子重新生成”的结果一致，
	## 因此清除种子，保证“关卡带有种子时，种子必定能复现当前地图”；撤销可恢复。
	if _level == null or _level.level_seed == "":
		return
	var old_seed := _level.level_seed
	_level.level_seed = ""
	if _seed_edit != null:
		_seed_normalizing = true
		_seed_edit.text = ""
		_seed_normalizing = false
	_toast("已手动修改地图：原种子 %s 不再对应当前关卡，已清除；可撤销恢复，或重新生成随机关卡。" % old_seed, ThemeBuilder.INFO, 4.0)


func _after_edit() -> void:
	if _board != null:
		_board.refresh()
	_update_header()
	_update_object_stats()
	_update_undo_buttons()
	_schedule_check()


func _restore_map_from(state: LevelData) -> void:
	_level.copy_map_from(state)
	if _seed_edit != null:
		_seed_edit.text = _level.level_seed
	if _matching_check != null:
		_matching_check.set_pressed_no_signal(_level.matching)
	if _width_stepper != null:
		_width_stepper.set_value(_level.width, false)
	if _height_stepper != null:
		_height_stepper.set_value(_level.height, false)
	_update_group_swatch()
	if _board != null:
		_board.set_hover_tool(_current_tool, _active_group)
	_after_edit()


func _do_undo() -> void:
	if _level == null or _stroke_active or _undo_stack.is_empty() or _has_modal():
		return
	var current := _level.clone()
	var previous: LevelData = _undo_stack.pop_back()
	_redo_stack.append(current)
	_dirty = true
	_restore_map_from(previous)
	_toast("已撤销上一步", ThemeBuilder.TEXT_DIM, 1.4)


func _do_redo() -> void:
	if _level == null or _stroke_active or _redo_stack.is_empty() or _has_modal():
		return
	var current := _level.clone()
	var next_state: LevelData = _redo_stack.pop_back()
	_undo_stack.append(current)
	while _undo_stack.size() > MAX_UNDO:
		_undo_stack.pop_front()
	_dirty = true
	_restore_map_from(next_state)
	_toast("已重做", ThemeBuilder.TEXT_DIM, 1.4)


# ---------------------------------------------------------------------------
# 尺寸 / 清理 / 对应放置 / 名称
# ---------------------------------------------------------------------------

func _on_apply_size_pressed() -> void:
	if _level == null:
		return
	var nw := _width_stepper.value
	var nh := _height_stepper.value
	if nw == _level.width and nh == _level.height:
		_toast("地图尺寸没有变化（当前 %d×%d）。" % [_level.width, _level.height], ThemeBuilder.TEXT_DIM)
		return
	var probe := _level.clone()
	var info := probe.resize_map(nw, nh)
	var lost_boxes := int(info.get("boxes_removed", 0))
	var lost_targets := int(info.get("targets_removed", 0))
	var lost_player := bool(info.get("player_removed", false))
	if lost_boxes + lost_targets + (1 if lost_player else 0) > 0:
		var parts: Array = []
		if lost_boxes > 0:
			parts.append("%d 个箱子" % lost_boxes)
		if lost_targets > 0:
			parts.append("%d 个目标点" % lost_targets)
		if lost_player:
			parts.append("人物")
		var msg := "将地图从 %d×%d 调整为 %d×%d 会裁掉超出新范围的：%s。\n\n确定继续吗？" % [_level.width, _level.height, nw, nh, "、".join(PackedStringArray(parts))]
		_confirm_dialog("调整地图尺寸", msg, "仍然调整", "PrimaryButton", func() -> void: _apply_size(nw, nh))
	else:
		_apply_size(nw, nh)


func _apply_size(w: int, h: int) -> void:
	if _level == null:
		return
	var before := _level.clone()
	var info := _level.resize_map(w, h)
	if not bool(info.get("changed", false)):
		_toast("地图尺寸没有变化。", ThemeBuilder.TEXT_DIM)
		return
	_invalidate_seed_for_manual_edit()
	_push_undo(before)
	_redo_stack.clear()
	_dirty = true
	_width_stepper.set_value(_level.width, false)
	_height_stepper.set_value(_level.height, false)
	_board.reset_view()
	_after_edit()
	_toast("地图尺寸已调整为 %d×%d。" % [_level.width, _level.height], ThemeBuilder.SUCCESS)


func _on_quick_size(w: int, h: int) -> void:
	if _level == null:
		return
	_width_stepper.set_value(w, false)
	_height_stepper.set_value(h, false)
	_on_apply_size_pressed()


func _on_fill_floor_pressed() -> void:
	if _level == null:
		return
	var before := _level.clone()
	var changed := false
	for y in _level.height:
		for x in _level.width:
			if _level.get_tile(x, y) != LevelData.FLOOR:
				_level.set_tile_value(x, y, LevelData.FLOOR)
				changed = true
	if not changed:
		_toast("所有格子已经是地板了。", ThemeBuilder.TEXT_DIM)
		return
	_invalidate_seed_for_manual_edit()
	_push_undo(before)
	_redo_stack.clear()
	_dirty = true
	_after_edit()
	_toast("已铺满地板（保留了现有的箱子、目标点和人物）。", ThemeBuilder.SUCCESS)


func _on_clear_map_pressed() -> void:
	if _level == null:
		return
	_confirm_dialog("清空地图", "将把整张地图变为虚空，并清除所有箱子、目标点和人物。\n此操作可以用“撤销”恢复。\n\n确定清空吗？", "清空地图", "DangerButton", func() -> void: _do_clear_map())


func _do_clear_map() -> void:
	if _level == null:
		return
	var before := _level.clone()
	for y in _level.height:
		for x in _level.width:
			_level.set_tile_value(x, y, LevelData.VOID)
	_level.boxes.clear()
	_level.targets.clear()
	_level.player = Vector2i(-1, -1)
	_invalidate_seed_for_manual_edit()
	_push_undo(before)
	_redo_stack.clear()
	_dirty = true
	_after_edit()
	_toast("地图已清空：可以重新铺地板并放置物件，或用“撤销”恢复。", ThemeBuilder.INFO)


func _on_matching_toggled(pressed: bool) -> void:
	if _level == null or _level.matching == pressed:
		return
	var before := _level.clone()
	_level.set_matching(pressed)
	_invalidate_seed_for_manual_edit()
	_push_undo(before)
	_redo_stack.clear()
	_dirty = true
	if pressed:
		var used: Array = _level.used_groups()
		_active_group = clampi(int(used[0]), 1, 12) if not used.is_empty() else 1
		_group_stepper.set_value(_active_group, false)
		_toast("已开启“对应放置”：每个编号的箱子必须进入同编号的目标格。", ThemeBuilder.INFO, 4.0)
	else:
		_toast("已关闭“对应放置”：任意箱子可以放进任意目标格。", ThemeBuilder.INFO, 4.0)
	_update_group_swatch()
	_board.set_hover_tool(_current_tool, _active_group)
	_after_edit()


# ---------------------------------------------------------------------------
# 随机关卡（种子）
# ---------------------------------------------------------------------------

func _on_seed_text_changed(new_text: String) -> void:
	## 输入时自动转为大写，并丢弃 0-9、A-Z 以外的字符。
	if _seed_normalizing or _seed_edit == null:
		return
	var normalized := RandomLevelGenerator.normalize_seed(new_text)
	if normalized == new_text:
		return
	_seed_normalizing = true
	_seed_edit.text = normalized
	_seed_edit.caret_column = normalized.length()
	_seed_normalizing = false


func _on_seed_random_pressed() -> void:
	if _level == null or _has_modal():
		return
	_generate_level_from_seed(RandomLevelGenerator.random_seed())


func _on_seed_generate_pressed() -> void:
	if _level == null or _seed_edit == null or _has_modal():
		return
	var wanted := RandomLevelGenerator.normalize_seed(_seed_edit.text)
	if _seed_edit.text != wanted:
		_seed_normalizing = true
		_seed_edit.text = wanted
		_seed_edit.caret_column = wanted.length()
		_seed_normalizing = false
	if not RandomLevelGenerator.is_valid_seed(wanted):
		_toast("种子必须是 8 位数字或大写字母（0-9、A-Z），当前为 %d 位。" % wanted.length(), ThemeBuilder.DANGER, 3.5)
		_seed_edit.grab_focus()
		return
	_generate_level_from_seed(wanted)


func _generate_level_from_seed(seed_text: String) -> void:
	## 按种子生成关卡并替换当前地图；名称、描述、编号和历史记录保持不变，生成操作可撤销。
	if _level == null or not RandomLevelGenerator.is_valid_seed(seed_text):
		return
	var generated: LevelData = RandomLevelGenerator.generate(seed_text)
	if generated == null:
		_toast("生成失败：请换一个种子重试。", ThemeBuilder.DANGER, 3.5)
		return
	var before := _level.clone()
	_level.copy_map_from(generated)
	_level.solvable_hint = -1
	_level.min_pushes = 0
	_push_undo(before)
	_redo_stack.clear()
	_dirty = true
	if _seed_edit != null:
		_seed_normalizing = true
		_seed_edit.text = seed_text
		_seed_edit.caret_column = seed_text.length()
		_seed_normalizing = false
	if _matching_check != null:
		_matching_check.set_pressed_no_signal(_level.matching)
	if _width_stepper != null:
		_width_stepper.set_value(_level.width, false)
	if _height_stepper != null:
		_height_stepper.set_value(_level.height, false)
	var used: Array = _level.used_groups()
	_active_group = clampi(int(used[0]), 1, 12) if not used.is_empty() else 1
	if _group_stepper != null:
		_group_stepper.set_value(_active_group, false)
	_update_group_swatch()
	if _board != null:
		_board.set_hover_tool(_current_tool, _active_group)
		_board.reset_view()
	_after_edit()
	_toast("已按种子 %s 生成随机关卡，正在自动检测是否有解…" % seed_text, ThemeBuilder.SUCCESS, 3.5)


func _on_name_changed(new_text: String) -> void:
	if _level == null:
		return
	var cleaned := new_text.strip_edges()
	if cleaned == _level.name:
		return
	_level.name = cleaned
	_dirty = true
	_update_header()


func _on_auto_name_pressed() -> void:
	if _level == null:
		return
	_name_edit.text = LevelStore.default_name()
	_on_name_changed(_name_edit.text)
	_name_edit.caret_column = _name_edit.text.length()
	_toast("已按系统时间生成名称：%s" % _level.name, ThemeBuilder.INFO, 2.5)


func _on_description_changed() -> void:
	if _level == null:
		return
	_level.description = _desc_edit.text
	_dirty = true
	_update_header()


# ---------------------------------------------------------------------------
# 对话框
# ---------------------------------------------------------------------------

func _confirm_dialog(title: String, message: String, confirm_text: String, confirm_variation: String, on_confirm: Callable) -> void:
	var dlg := ModalDialog.show_modal(self, title, message, [
		{"id": "cancel", "text": "取消", "variation": "GhostButton"},
		{"id": "confirm", "text": confirm_text, "variation": confirm_variation},
	], {"default": "confirm", "cancel": "cancel", "width": 520})
	dlg.closed.connect(func(action: String, _text: String) -> void:
		if action == "confirm":
			on_confirm.call()
	)


func _show_validation_modal(errs: PackedStringArray = PackedStringArray()) -> void:
	if errs.is_empty():
		errs = _level.validate()
	var lines := PackedStringArray()
	for i in mini(errs.size(), 8):
		lines.append("· " + str(errs[i]))
	if errs.size() > 8:
		lines.append("· ……还有 %d 项" % (errs.size() - 8))
	var msg := "当前关卡配置还不完整，暂时无法保存或试玩：\n\n" + "\n".join(lines) + "\n\n请补全后再操作。"
	ModalDialog.show_modal(self, "关卡配置不完整", msg, [
		{"id": "ok", "text": "我知道了", "variation": "PrimaryButton"},
	], {"default": "ok", "cancel": "ok", "width": 540})


func _show_save_failure_modal(message: String) -> void:
	var msg := "保存失败：\n\n%s\n\n请返回主菜单查看右侧显示的当前自制关卡文件夹，并确认该文件夹可写。\n如果系统默认目录不可写，程序会自动改用其他可写文件夹。" % message
	ModalDialog.show_modal(self, "保存失败", msg, [
		{"id": "ok", "text": "我知道了", "variation": "PrimaryButton"},
	], {"default": "ok", "cancel": "ok", "width": 560})


func _show_unsolvable_modal(verb: String) -> void:
	var reason := str(_check_result.get("reason", ""))
	if reason == "":
		reason = "当前布置无法把所有箱子推到目标点。"
	var msg := "自动检测发现当前关卡无解：\n\n原因：%s\n\n请调整箱子、目标点、墙或地图边界的位置，待右侧提示变为“可解”后再%s。" % [reason, verb]
	ModalDialog.show_modal(self, "当前关卡无解", msg, [
		{"id": "ok", "text": "我知道了", "variation": "PrimaryButton"},
	], {"default": "ok", "cancel": "ok", "width": 540})


func _confirm_save_timeout() -> void:
	var dlg := ModalDialog.show_modal(self, "检测超时", "自动检测未能在限定时间内判定当前关卡是否有解。\n关卡可能非常复杂，也可能无解。\n\n仍然保存吗？", [
		{"id": "cancel", "text": "取消", "variation": "GhostButton"},
		{"id": "save", "text": "仍然保存", "variation": "PrimaryButton"},
	], {"default": "save", "cancel": "cancel", "width": 520})
	dlg.closed.connect(func(action: String, _text: String) -> void:
		if action == "save":
			_do_save()
		else:
			_exit_after_save = false
	)


# ---------------------------------------------------------------------------
# 后台可解性检测
# ---------------------------------------------------------------------------

func _schedule_check() -> void:
	_check_generation += 1
	_pending_check = false
	_cancel_worker()
	_check_result = {}
	var errs := _level.validate()
	if not errs.is_empty():
		_check_state = CHECK_INVALID
		_check_result = {"status": CHECK_INVALID, "errors": errs}
		if _save_after_check or _test_after_check:
			_save_after_check = false
			_test_after_check = false
			_exit_after_save = false
			# 下一次修改地图时再提示具体错误，避免每次编辑都弹窗。
			_show_validation_modal(errs)
		_update_check_panel()
		_update_object_stats()
		return
	_check_state = CHECK_CHECKING
	_worker_time_limit_ms = DEFAULT_CHECK_LIMIT_MS
	_pending_check = true
	_check_ready_at_ms = Time.get_ticks_msec() + CHECK_DEBOUNCE_MS
	_update_check_panel()


func _cancel_worker() -> void:
	if _solve_cancel is Dictionary and not _solve_cancel.is_empty():
		_solve_cancel["cancel"] = true


func _start_worker(time_limit_ms: int) -> void:
	if _solve_thread != null:
		return
	var snapshot := _level.clone()
	_solve_cancel = {"cancel": false}
	_worker_generation = _check_generation
	_worker_time_limit_ms = time_limit_ms
	_worker_result = {}
	_solve_thread = Thread.new()
	var err := _solve_thread.start(_solve_worker.bind(snapshot, _worker_generation, time_limit_ms, _solve_cancel))
	if err != OK:
		_solve_thread = null
		_solve_cancel = {}
		_worker_result = {
			"status": SokobanSolver.STATUS_TIMEOUT,
			"reason": "无法启动检测线程",
			"pushes": 0,
			"initial_heuristic": 0,
			"expanded": 0,
			"generated": 0,
			"elapsed_ms": 0,
		}
		_apply_check_result(_worker_result)


func _solve_worker(snapshot: LevelData, _generation: int, time_limit_ms: int, cancel_dict: Dictionary) -> void:
	var solver := SokobanSolver.new()
	_worker_result = solver.solve(snapshot, time_limit_ms, cancel_dict)


func _shutdown_worker() -> void:
	_cancel_worker()
	if _solve_thread != null:
		_solve_thread.wait_to_finish()
		_solve_thread = null
	_pending_check = false
	_solve_cancel = {}


func _on_recheck_pressed() -> void:
	if _level == null:
		return
	_schedule_check()
	_toast("已开始重新检测当前关卡是否有解…", ThemeBuilder.INFO, 1.6)


func _on_extend_check_pressed() -> void:
	if _level == null:
		return
	if not _level.validate().is_empty():
		_schedule_check()
		return
	_check_generation += 1
	_pending_check = true
	_check_ready_at_ms = Time.get_ticks_msec()
	_worker_time_limit_ms = EXTENDED_CHECK_LIMIT_MS
	_check_state = CHECK_CHECKING
	_check_result = {}
	_update_check_panel()
	_toast("正在延长检测：继续搜索最多 20 秒…", ThemeBuilder.INFO, 2.5)


func _apply_check_result(res: Dictionary) -> void:
	_check_result = res
	var status := str(res.get("status", SokobanSolver.STATUS_TIMEOUT))
	match status:
		SokobanSolver.STATUS_SOLVABLE:
			_check_state = CHECK_SOLVABLE
		SokobanSolver.STATUS_UNSOLVABLE:
			_check_state = CHECK_UNSOLVABLE
		SokobanSolver.STATUS_INVALID:
			_check_state = CHECK_INVALID
		_:
			_check_state = CHECK_TIMEOUT

	# 把最新检测结论写回关卡元数据（随关卡一起保存，菜单可显示）。
	var old_hint := _level.solvable_hint
	var old_min := _level.min_pushes
	match _check_state:
		CHECK_SOLVABLE:
			_level.solvable_hint = 1
			_level.min_pushes = maxi(0, int(res.get("pushes", 0)))
		CHECK_UNSOLVABLE:
			_level.solvable_hint = 0
			_level.min_pushes = 0
		CHECK_TIMEOUT:
			_level.solvable_hint = -1
			_level.min_pushes = 0
		_:
			pass
	if old_hint != _level.solvable_hint or old_min != _level.min_pushes:
		_dirty = true

	_update_header()
	_update_check_panel()
	_update_object_stats()
	_update_undo_buttons()

	# 若检测是保存 / 试玩触发的，按结论继续。
	if _save_after_check:
		_save_after_check = false
		match _check_state:
			CHECK_SOLVABLE:
				_do_save()
			CHECK_UNSOLVABLE:
				_exit_after_save = false
				_show_unsolvable_modal("保存")
			CHECK_TIMEOUT:
				_confirm_save_timeout()
			_:
				_exit_after_save = false
				_show_validation_modal()
	if _test_after_check:
		_test_after_check = false
		match _check_state:
			CHECK_SOLVABLE:
				_start_test_play()
			CHECK_UNSOLVABLE:
				_show_unsolvable_modal("试玩")
			CHECK_TIMEOUT:
				_start_test_play()
			_:
				_show_validation_modal()


# ---------------------------------------------------------------------------
# 保存 / 试玩 / 返回
# ---------------------------------------------------------------------------

func _on_save_pressed() -> void:
	_exit_after_save = false
	_request_save()


func _request_save() -> void:
	if _level == null:
		return
	var errs := _level.validate()
	if not errs.is_empty():
		_exit_after_save = false
		_save_after_check = false
		_show_validation_modal(errs)
		return
	if _pending_check or _solve_thread != null or _check_state == CHECK_CHECKING or _check_state == CHECK_IDLE:
		_save_after_check = true
		_toast("正在检测当前关卡是否有解，检测完成后会自动保存…", ThemeBuilder.INFO, 3.0)
		if _check_state == CHECK_IDLE:
			_schedule_check()
		return
	match _check_state:
		CHECK_SOLVABLE:
			_do_save()
		CHECK_UNSOLVABLE:
			_exit_after_save = false
			_show_unsolvable_modal("保存")
		CHECK_TIMEOUT:
			_confirm_save_timeout()
		_:
			_exit_after_save = false
			_show_validation_modal(errs)


func _do_save() -> void:
	if _level == null:
		return
	var res: Dictionary = LevelStore.save(_level)
	if not bool(res.get("ok", false)):
		_exit_after_save = false
		var fail_msg := str(res.get("message", "请检查自制关卡文件夹是否可写"))
		_toast("保存失败：%s" % fail_msg, ThemeBuilder.DANGER, 4.0)
		_show_save_failure_modal(fail_msg)
		return
	_is_new = false
	_dirty = false
	_name_edit.text = _level.name
	_update_header()
	_update_undo_buttons()
	if _app != null and _app.has_method("reload_levels"):
		_app.reload_levels()
	_toast("已保存到自制关卡文件夹：%s" % _level.name, ThemeBuilder.SUCCESS, 3.0)
	if _exit_after_save:
		_exit_after_save = false
		_leave_editor()


func _on_test_play_pressed() -> void:
	if _level == null:
		return
	var errs := _level.validate()
	if not errs.is_empty():
		_test_after_check = false
		_show_validation_modal(errs)
		return
	if _pending_check or _solve_thread != null or _check_state == CHECK_CHECKING or _check_state == CHECK_IDLE:
		_test_after_check = true
		_toast("正在检测当前关卡是否有解，检测完成后会自动开始试玩…", ThemeBuilder.INFO, 3.0)
		if _check_state == CHECK_IDLE:
			_schedule_check()
		return
	match _check_state:
		CHECK_SOLVABLE:
			_start_test_play()
		CHECK_UNSOLVABLE:
			_show_unsolvable_modal("试玩")
		CHECK_TIMEOUT:
			_start_test_play()
		_:
			_show_validation_modal(errs)


func _start_test_play() -> void:
	if _level == null or _app == null:
		return
	_update_object_stats()
	_shutdown_worker()
	_app.show_game(_level, [_level], 0)


func _on_back_pressed() -> void:
	if _has_modal():
		return
	if not _dirty:
		_leave_editor()
		return
	var dlg := ModalDialog.show_modal(self, "有尚未保存的修改", "当前关卡有尚未保存的修改，要保存后再离开吗？", [
		{"id": "cancel", "text": "取消", "variation": "GhostButton"},
		{"id": "discard", "text": "不保存", "variation": "GhostButton"},
		{"id": "save", "text": "保存并退出", "variation": "PrimaryButton"},
	], {"default": "save", "cancel": "cancel", "width": 520})
	dlg.closed.connect(func(action: String, _text: String) -> void:
		match action:
			"save":
				_exit_after_save = true
				_request_save()
			"discard":
				_leave_editor()
			_:
				pass
	)


func _leave_editor() -> void:
	_exit_after_save = false
	_shutdown_worker()
	if _app != null:
		_app.show_menu()


# ---------------------------------------------------------------------------
# 键盘快捷键
# ---------------------------------------------------------------------------

func _unhandled_key_input(event: InputEvent) -> void:
	if not is_visible_in_tree() or _level == null or _has_modal():
		return
	if not (event is InputEventKey):
		return
	var key := event as InputEventKey
	if not key.pressed or key.echo:
		return
	if key.keycode == KEY_ESCAPE:
		get_viewport().set_input_as_handled()
		_on_back_pressed()
		return
	if key.ctrl_pressed or key.meta_pressed:
		match key.keycode:
			KEY_Z:
				get_viewport().set_input_as_handled()
				if key.shift_pressed:
					_do_redo()
				else:
					_do_undo()
			KEY_Y:
				get_viewport().set_input_as_handled()
				_do_redo()
			KEY_S:
				get_viewport().set_input_as_handled()
				_on_save_pressed()
