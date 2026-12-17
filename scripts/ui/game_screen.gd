class_name GameScreen
extends Control
## 游玩界面：键盘操作（方向键 / WASD）、撤销、重置、计时、最佳成绩与通关弹窗。

var _app = null
var _level: LevelData = null
var _state: GameState = null
var _playlist: Array = []
var _play_index: int = 0
var _elapsed_ms: int = 0
var _solved: bool = false
var _modal: ModalDialog = null
var _last_completion: Dictionary = {}

var _board: BoardView
var _title_label: Label
var _subtitle_label: Label
var _desc_label: Label
var _status_badge: PanelContainer
var _status_badge_slot: HBoxContainer
var _stat_values: Dictionary = {}
var _best_label: Label
var _group_card: PanelContainer
var _group_flow: VBoxContainer
var _undo_btn: Button
var _redo_btn: Button
var _prev_btn: Button
var _next_btn: Button
var _edit_btn: Button
var _message_label: Label
var _modal_cleared_flag: bool = true

const KEY_DIRS := {
	KEY_UP: Vector2i(0, -1),
	KEY_W: Vector2i(0, -1),
	KEY_DOWN: Vector2i(0, 1),
	KEY_S: Vector2i(0, 1),
	KEY_LEFT: Vector2i(-1, 0),
	KEY_A: Vector2i(-1, 0),
	KEY_RIGHT: Vector2i(1, 0),
	KEY_D: Vector2i(1, 0),
}


func _init(app = null) -> void:
	_app = app
	name = "GameScreen"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build_ui()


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
	root_margin.add_theme_constant_override("margin_left", 22)
	root_margin.add_theme_constant_override("margin_right", 22)
	root_margin.add_theme_constant_override("margin_top", 18)
	root_margin.add_theme_constant_override("margin_bottom", 18)
	add_child(root_margin)

	var root := UIKit.vbox(12)
	root_margin.add_child(root)

	# ---------------- 顶栏 ----------------
	var header := UIKit.card_panel(12, ThemeBuilder.PANEL, ThemeBuilder.BORDER, 14)
	root.add_child(header)
	var hrow := UIKit.hbox(12)
	header.add_child(hrow)

	var back_btn := UIKit.icon_button("res://assets/icons/folder.svg", "返回关卡列表", "GhostButton", "返回主菜单 (Esc)")
	back_btn.pressed.connect(func() -> void: _go_back())
	hrow.add_child(back_btn)

	_prev_btn = UIKit.button("◀ 上一关", "SmallButton", "切换到列表中的上一关")
	_prev_btn.pressed.connect(func() -> void: _goto_offset(-1))
	hrow.add_child(_prev_btn)
	_next_btn = UIKit.button("下一关 ▶", "SmallButton", "切换到列表中的下一关")
	_next_btn.pressed.connect(func() -> void: _goto_offset(1))
	hrow.add_child(_next_btn)

	var title_box := UIKit.vbox(2)
	title_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hrow.add_child(title_box)
	_title_label = UIKit.title_label("关卡", 24)
	_title_label.clip_text = true
	title_box.add_child(_title_label)
	_subtitle_label = UIKit.label("", 13, ThemeBuilder.TEXT_DIM)
	_subtitle_label.clip_text = true
	title_box.add_child(_subtitle_label)

	_edit_btn = UIKit.icon_button("res://assets/icons/edit.svg", "编辑关卡", "SmallButton", "在编辑器中打开此关卡（示例关卡会另存为自制关卡）")
	_edit_btn.pressed.connect(func() -> void: _edit_level())
	hrow.add_child(_edit_btn)

	var reset_btn := UIKit.icon_button("res://assets/icons/undo.svg", "重来 (R)", "SmallButton", "重新开始本关 (R)")
	reset_btn.pressed.connect(func() -> void: _reset_level())
	hrow.add_child(reset_btn)

	# ---------------- 主体 ----------------
	var body := UIKit.hbox(16)
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(body)

	var board_card := UIKit.card_panel(8, ThemeBuilder.PANEL, ThemeBuilder.BORDER, 16)
	board_card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	board_card.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_child(board_card)

	_board = BoardView.new()
	_board.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_board.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_board.custom_minimum_size = Vector2(420, 380)
	_board.set_mode(BoardView.MODE_GAME)
	_board.set_hover_tool(-1)
	board_card.add_child(_board)

	# ---------------- 右侧面板 ----------------
	var side := UIKit.vbox(12)
	side.custom_minimum_size = Vector2(310, 0)
	side.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_child(side)

	# 状态卡
	var status_card := UIKit.card_panel(14)
	status_card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	side.add_child(status_card)
	var sv := UIKit.vbox(8)
	status_card.add_child(sv)

	var s_head := UIKit.hbox(8)
	sv.add_child(s_head)
	s_head.add_child(UIKit.label("本局状态", 15, ThemeBuilder.TEXT, true))
	s_head.add_child(UIKit.spacer())
	_status_badge_slot = UIKit.hbox(4)
	s_head.add_child(_status_badge_slot)

	for item in [["pushes", "推动次数"], ["steps", "移动步数"], ["time", "用时"], ["min", "最少推动"], ["best", "最佳推动"]]:
		var row := UIKit.hbox(8)
		sv.add_child(row)
		var key_label := UIKit.label(item[1], 14, ThemeBuilder.TEXT_DIM)
		row.add_child(key_label)
		row.add_child(UIKit.spacer())
		var val := UIKit.label("0", 16, ThemeBuilder.TEXT, true)
		val.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		row.add_child(val)
		_stat_values[item[0]] = val

	_desc_label = UIKit.label("", 13, ThemeBuilder.TEXT_DIM, false, true)
	_desc_label.custom_minimum_size = Vector2(0, 36)
	sv.add_child(UIKit.hline())
	sv.add_child(_desc_label)
	_best_label = UIKit.label("", 12, ThemeBuilder.TEXT_FAINT, false, true)
	sv.add_child(_best_label)

	var action_row := UIKit.hbox(8)
	sv.add_child(action_row)
	_undo_btn = UIKit.icon_button("res://assets/icons/undo.svg", "撤销 (Z)", "SmallButton", "撤销上一步")
	_undo_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_undo_btn.pressed.connect(func() -> void: _undo())
	action_row.add_child(_undo_btn)
	_redo_btn = UIKit.icon_button("res://assets/icons/redo.svg", "重置 (R)", "SmallButton", "重新开始本关")
	_redo_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_redo_btn.pressed.connect(func() -> void: _reset_level())
	action_row.add_child(_redo_btn)

	# 对应放置说明卡（仅对应模式显示）
	_group_card = UIKit.card_panel(14)
	_group_card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	side.add_child(_group_card)
	var gv := UIKit.vbox(8)
	_group_card.add_child(gv)
	gv.add_child(UIKit.label("对应放置", 15, ThemeBuilder.TEXT, true))
	gv.add_child(UIKit.label("箱子必须进入编号相同的目标环。箱子右上角的编号即为其归属。", 12, ThemeBuilder.TEXT_DIM, false, true))
	_group_flow = UIKit.vbox(5)
	gv.add_child(_group_flow)

	# 操作提示卡
	var help_card := UIKit.card_panel(14)
	help_card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	help_card.size_flags_vertical = Control.SIZE_EXPAND_FILL
	side.add_child(help_card)
	var hv := UIKit.vbox(7)
	help_card.add_child(hv)
	hv.add_child(UIKit.label("操作提示", 15, ThemeBuilder.TEXT, true))
	hv.add_child(UIKit.label("方向键 / WASD　　移动与推箱", 13, ThemeBuilder.TEXT_DIM))
	hv.add_child(UIKit.label("Z　　　　　　　　 撤销一步", 13, ThemeBuilder.TEXT_DIM))
	hv.add_child(UIKit.label("R　　　　　　　　 重新开始", 13, ThemeBuilder.TEXT_DIM))
	hv.add_child(UIKit.label("Esc　　　　　　　 返回列表", 13, ThemeBuilder.TEXT_DIM))
	hv.add_child(UIKit.hline())
	hv.add_child(UIKit.label("把所有箱子推到目标环上即可过关。箱子只能推、不能拉；一次只能推动一个箱子，被推的箱子前方不能有墙、虚空或其他箱子。", 12, ThemeBuilder.TEXT_FAINT, false, true))
	hv.add_child(UIKit.spacer())
	_message_label = UIKit.label("", 12, ThemeBuilder.WARNING, false, true)
	hv.add_child(_message_label)


# ---------------------------------------------------------------------------
# 进入 / 离开
# ---------------------------------------------------------------------------

func enter(level: LevelData, playlist: Array = [], index: int = 0) -> void:
	_level = level
	if playlist.is_empty():
		_playlist = [level]
		_play_index = 0
	else:
		_playlist = playlist
		_play_index = clampi(index, 0, playlist.size() - 1)
		# 确保当前关卡与播放列表一致
		if _playlist[_play_index] != level:
			for i in _playlist.size():
				if _playlist[i] == level:
					_play_index = i
					break
	_apply_static_info()
	_reset_level(false)
	_clear_modal()
	_update_play_nav()
	_update_status_badge()
	_message_label.text = ""
	_board.call_deferred("reset_view")
	if _app != null:
		_app.record_attempt(level)


func _apply_static_info() -> void:
	_title_label.text = _level.name if not _level.name.is_empty() else "未命名关卡"
	var source := "示例关卡" if _level.builtin else "自制关卡"
	var matching_text := "对应放置" if _level.matching else "任意放置"
	_subtitle_label.text = "%s · %d×%d · %d 个箱子 · %s" % [source, _level.width, _level.height, _level.boxes.size(), matching_text]
	_desc_label.text = _level.description if not _level.description.is_empty() else "（这个关卡还没有描述）"
	_stat_values["min"].text = ("%d 步" % _level.min_pushes) if _level.min_pushes > 0 else "未知"
	_board.set_mode(BoardView.MODE_GAME)
	_board.set_level(_level)
	_rebuild_groups()


func _rebuild_groups() -> void:
	_group_card.visible = _level.matching
	for child in _group_flow.get_children():
		_group_flow.remove_child(child)
		child.queue_free()
	if not _level.matching:
		return
	var counts := _level.group_counts()
	var groups: Array = counts.keys()
	groups.sort()
	for g in groups:
		var row := UIKit.hbox(8)
		var chip := UIKit.badge("%d 号" % int(g), Color.WHITE, _board.group_color(int(g)), 12)
		row.add_child(chip)
		row.add_child(UIKit.label("箱子 %d 个  →  目标 %d 个" % [int(counts[g]["boxes"]), int(counts[g]["targets"])], 13, ThemeBuilder.TEXT_DIM))
		_group_flow.add_child(row)


func _update_play_nav() -> void:
	var multi := _playlist.size() > 1
	_prev_btn.visible = multi
	_next_btn.visible = multi
	_prev_btn.disabled = _play_index <= 0
	_next_btn.disabled = _play_index >= _playlist.size() - 1


func _update_status_badge() -> void:
	for child in _status_badge_slot.get_children():
		_status_badge_slot.remove_child(child)
		child.queue_free()
	if _solved:
		_status_badge = UIKit.badge("已过关", ThemeBuilder.BG_DEEP, ThemeBuilder.SUCCESS, 12)
	else:
		_status_badge = UIKit.badge("进行中", ThemeBuilder.BG_DEEP, ThemeBuilder.TEAL, 12)
	_status_badge_slot.add_child(_status_badge)


func _reset_level(record_attempt: bool = true) -> void:
	_solved = false
	_elapsed_ms = 0
	_last_completion = {}
	if _level == null:
		return
	_state = GameState.new(_level)
	_board.set_game_state(_state)
	_board.refresh()
	_update_stats_ui()
	_update_status_badge()
	if record_attempt and _app != null:
		_app.record_attempt(_level)


func _update_stats_ui() -> void:
	if _state == null:
		return
	_stat_values["pushes"].text = str(_state.pushes)
	_stat_values["steps"].text = str(_state.steps)
	_stat_values["time"].text = UIKit.format_duration(float(_elapsed_ms) / 1000.0)
	_undo_btn.disabled = _solved or not _state.can_undo()
	# 最佳成绩
	var best_text := "还没有通关记录"
	var best_pushes := 0
	if _app != null and _app.results != null:
		var rec: Dictionary = _app.results.get_level(_level.id)
		best_pushes = int(rec.get("best_pushes", 0))
		if int(rec.get("clears", 0)) > 0:
			best_text = "最佳：%d 次推动 · %d 步 · %s" % [
				best_pushes,
				int(rec.get("best_moves", 0)),
				UIKit.format_duration(float(rec.get("best_time_ms", 0)) / 1000.0),
			]
	_stat_values["best"].text = ("%d 步" % best_pushes) if best_pushes > 0 else "—"
	_best_label.text = best_text


func _go_back() -> void:
	if _app != null:
		_app.show_menu()


func _goto_offset(offset: int) -> void:
	var ni := _play_index + offset
	if ni < 0 or ni >= _playlist.size():
		return
	if _app != null:
		_app.show_game(_playlist[ni], _playlist, ni)


func _edit_level() -> void:
	if _app != null and _level != null:
		_app.open_in_editor(_level)


# ---------------------------------------------------------------------------
# 输入与移动
# ---------------------------------------------------------------------------

func _input(event: InputEvent) -> void:
	if not visible or _level == null:
		return
	if _modal != null and is_instance_valid(_modal):
		return
	if event is InputEventKey:
		var key_event := event as InputEventKey
		if not key_event.pressed or key_event.echo:
			return
		var key := key_event.keycode
		if key == KEY_NONE:
			key = key_event.physical_keycode
		if KEY_DIRS.has(key):
			_move(KEY_DIRS[key])
			get_viewport().set_input_as_handled()
		elif key == KEY_Z:
			_undo()
			get_viewport().set_input_as_handled()
		elif key == KEY_R:
			_reset_level()
			get_viewport().set_input_as_handled()
		elif key == KEY_ESCAPE:
			_go_back()
			get_viewport().set_input_as_handled()


func _process(delta: float) -> void:
	if not visible or _state == null or _solved:
		return
	_elapsed_ms += int(delta * 1000.0)
	_stat_values["time"].text = UIKit.format_duration(float(_elapsed_ms) / 1000.0)


func _move(dir: Vector2i) -> void:
	if _solved or _state == null:
		return
	var prev_player := _state.player
	var res := _state.try_move(dir)
	if not bool(res.get("moved", false)):
		return
	_message_label.text = ""
	_board.play_move(prev_player, res)
	_update_stats_ui()
	if bool(res.get("solved", false)) or _state.solved:
		_on_solved()


func _undo() -> void:
	if _solved or _state == null or not _state.can_undo():
		return
	_state.undo()
	_board.set_game_state(_state)
	_board.refresh()
	_update_stats_ui()


func _on_solved() -> void:
	if _solved:
		return
	_solved = true
	_update_stats_ui()
	_update_status_badge()
	_message_label.text = "已通关！"
	var completion: Dictionary = {}
	if _app != null:
		completion = _app.record_clear(_level, _state.pushes, _state.steps, _elapsed_ms)
	_last_completion = completion
	_update_stats_ui()
	await get_tree().create_timer(0.30).timeout
	if not is_inside_tree() or not visible or not _solved:
		return
	_show_completion_modal()


func _show_completion_modal() -> void:
	_clear_modal()
	var buttons: Array = []
	if _play_index < _playlist.size() - 1:
		buttons.append({"id": "next", "text": "下一关 ▶", "variation": "PrimaryButton"})
	buttons.append({"id": "retry", "text": "再玩一次", "variation": "GhostButton"})
	buttons.append({"id": "menu", "text": "返回列表", "variation": "GhostButton" if not buttons.is_empty() else "PrimaryButton"})
	var lines: Array = []
	lines.append("恭喜通关「%s」！" % _title_label.text)
	lines.append("")
	lines.append("推动次数：%d　｜　移动步数：%d　｜　用时：%s" % [_state.pushes, _state.steps, UIKit.format_duration(float(_elapsed_ms) / 1000.0)])
	if _level.min_pushes > 0:
		if _state.pushes <= _level.min_pushes:
			lines.append("你达到了最少推动次数，太棒了！")
		else:
			lines.append("本关最少需要推动 %d 次，再挑战一下？" % _level.min_pushes)
	var flags: Array = []
	if bool(_last_completion.get("first_clear", false)):
		flags.append("首次通关")
	if bool(_last_completion.get("new_best_pushes", false)):
		flags.append("推动数新纪录")
	if bool(_last_completion.get("new_best_moves", false)):
		flags.append("步数新纪录")
	if bool(_last_completion.get("new_best_time", false)):
		flags.append("用时新纪录")
	if not flags.is_empty():
		lines.append("　".join(flags))
	_modal = ModalDialog.show_modal(self, "通关！", "\n".join(lines), buttons, {"cancel": "menu"})
	_modal.closed.connect(_on_modal_closed)


func _on_modal_closed(action_id: String, _input_text: String) -> void:
	_modal = null
	match action_id:
		"next":
			_goto_offset(1)
		"retry":
			_reset_level()
			_board.call_deferred("reset_view")
		_:
			_go_back()


func _clear_modal() -> void:
	if _modal != null and is_instance_valid(_modal):
		_modal.queue_free()
	_modal = null
