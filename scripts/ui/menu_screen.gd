class_name MenuScreen
extends Control
## 主菜单：关卡检索、排序、筛选、新建/编辑/复制/重命名/删除与开始游戏。

var _app = null
var _search_edit: LineEdit
var _sort_option: OptionButton
var _only_custom_check: CheckBox
var _only_uncleared_check: CheckBox
var _count_label: Label
var _list_box: VBoxContainer
var _list_scroll: ScrollContainer
var _toast_label: Label
var _stat_total: Label
var _stat_custom: Label
var _stat_cleared: Label
var _stat_attempts: Label
var _folder_label: Label
var _folder_path_edit: LineEdit
var _current_list: Array = []
var _sort_lookup: Array = []
var _modal: ModalDialog = null


func _init(app = null) -> void:
	_app = app
	name = "MenuScreen"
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
	root_margin.add_theme_constant_override("margin_left", 26)
	root_margin.add_theme_constant_override("margin_right", 26)
	root_margin.add_theme_constant_override("margin_top", 18)
	root_margin.add_theme_constant_override("margin_bottom", 14)
	add_child(root_margin)

	var root := UIKit.vbox(12)
	root_margin.add_child(root)

	# ---------------- 顶部标题栏 ----------------
	var header := UIKit.hbox(14)
	root.add_child(header)

	var logo := TextureRect.new()
	logo.texture = UIKit.load_texture("res://assets/logo.svg")
	logo.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	logo.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	logo.custom_minimum_size = Vector2(64, 64)
	logo.mouse_filter = Control.MOUSE_FILTER_IGNORE
	header.add_child(logo)

	var title_box := UIKit.vbox(2)
	title_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(title_box)
	title_box.add_child(UIKit.title_label("推箱子 · 地图工坊", 30))
	title_box.add_child(UIKit.label("自己设计推箱子关卡，自动检查是否有解；也可以挑战内置示例或自己的作品。", 13, ThemeBuilder.TEXT_DIM))

	var folder_btn := UIKit.icon_button("res://assets/icons/folder.svg", "打开关卡文件夹", "GhostButton", "在文件管理器中打开统一的自制关卡文件夹")
	folder_btn.pressed.connect(func() -> void: _open_folder())
	header.add_child(folder_btn)

	var refresh_btn := UIKit.button("刷新列表", "GhostButton", "重新读取磁盘上的所有关卡")
	refresh_btn.pressed.connect(func() -> void: _reload_and_refresh("已重新读取关卡列表"))
	header.add_child(refresh_btn)

	var new_btn := UIKit.icon_button("res://assets/icons/edit.svg", "新建关卡", "PrimaryButton", "打开地图编辑器，创建一个新关卡")
	new_btn.pressed.connect(func() -> void: _app.show_editor())
	header.add_child(new_btn)

	# ---------------- 数据概览 ----------------
	var stats_row := UIKit.hbox(10)
	root.add_child(stats_row)
	_stat_total = _make_stat(stats_row, "关卡总数", "0", ThemeBuilder.TEXT)
	_stat_custom = _make_stat(stats_row, "自制关卡", "0", ThemeBuilder.ACCENT)
	_stat_cleared = _make_stat(stats_row, "已通关", "0", ThemeBuilder.SUCCESS)
	_stat_attempts = _make_stat(stats_row, "累计游玩", "0 次", ThemeBuilder.TEAL)

	# ---------------- 检索与排序工具栏 ----------------
	var toolbar := UIKit.card_panel(10, ThemeBuilder.PANEL, ThemeBuilder.BORDER, 12)
	root.add_child(toolbar)
	var trow := UIKit.hbox(10)
	toolbar.add_child(trow)

	var search_icon := TextureRect.new()
	search_icon.texture = UIKit.texture_for("search")
	search_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	search_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	search_icon.custom_minimum_size = Vector2(22, 22)
	search_icon.modulate = ThemeBuilder.TEXT_DIM
	search_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	trow.add_child(search_icon)

	_search_edit = LineEdit.new()
	_search_edit.placeholder_text = "搜索关卡名称、描述或种子…"
	_search_edit.clear_button_enabled = true
	_search_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_search_edit.custom_minimum_size = Vector2(220, 40)
	_search_edit.text_changed.connect(func(_t: String) -> void: _refresh_list())
	trow.add_child(_search_edit)

	trow.add_child(UIKit.label("排序", 13, ThemeBuilder.TEXT_DIM))
	_sort_option = OptionButton.new()
	_sort_option.custom_minimum_size = Vector2(150, 40)
	for i in LevelStore.SORT_OPTIONS.size():
		_sort_option.add_item(str(LevelStore.SORT_OPTIONS[i]["label"]), i)
	_sort_option.select(0)
	_sort_option.tooltip_text = "选择排序方式"
	_sort_option.item_selected.connect(func(_idx: int) -> void: _refresh_list())
	trow.add_child(_sort_option)

	_only_custom_check = CheckBox.new()
	_only_custom_check.text = "仅看自制"
	_only_custom_check.tooltip_text = "只显示玩家自己制作的关卡"
	_only_custom_check.toggled.connect(func(_on: bool) -> void: _refresh_list())
	trow.add_child(_only_custom_check)

	_only_uncleared_check = CheckBox.new()
	_only_uncleared_check.text = "仅看未通关"
	_only_uncleared_check.tooltip_text = "只显示还没有通关记录的关卡"
	_only_uncleared_check.toggled.connect(func(_on: bool) -> void: _refresh_list())
	trow.add_child(_only_uncleared_check)

	trow.add_child(UIKit.spacer(false, Vector2(4, 0)))
	_count_label = UIKit.label("0 个结果", 13, ThemeBuilder.TEXT_DIM)
	trow.add_child(_count_label)

	# ---------------- 主体：列表 + 侧栏 ----------------
	var body := UIKit.hbox(14)
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(body)

	_list_scroll = ScrollContainer.new()
	_list_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_list_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_list_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	_list_scroll.follow_focus = true
	body.add_child(_list_scroll)

	_list_box = UIKit.vbox(10)
	_list_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list_scroll.add_child(_list_box)

	# 右侧说明栏
	var side_scroll := ScrollContainer.new()
	side_scroll.custom_minimum_size = Vector2(292, 0)
	side_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	side_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	body.add_child(side_scroll)

	var side := UIKit.vbox(10)
	side.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	side_scroll.add_child(side)

	var folder_card := UIKit.card_panel(14)
	side.add_child(folder_card)
	var fv := UIKit.vbox(8)
	folder_card.add_child(fv)
	fv.add_child(UIKit.label("自制关卡文件夹", 15, ThemeBuilder.TEXT, true))
	fv.add_child(UIKit.label("所有自制关卡都保存在同一个文件夹里，您也可以直接备份或分享其中的 JSON 文件。", 12, ThemeBuilder.TEXT_DIM, false, true))
	_folder_path_edit = LineEdit.new()
	_folder_path_edit.editable = false
	_folder_path_edit.selecting_enabled = true
	_folder_path_edit.custom_minimum_size = Vector2(0, 36)
	_folder_path_edit.add_theme_font_size_override("font_size", 11)
	_folder_path_edit.tooltip_text = "自制关卡文件夹路径（可以选中复制）"
	fv.add_child(_folder_path_edit)
	var fbtns := UIKit.hbox(8)
	fv.add_child(fbtns)
	var open_btn := UIKit.button("打开文件夹", "SmallButton")
	open_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	open_btn.pressed.connect(func() -> void: _open_folder())
	fbtns.add_child(open_btn)
	var count_custom_label := UIKit.label("", 12, ThemeBuilder.TEXT_FAINT)
	count_custom_label.name = "CustomCountLabel"
	fbtns.add_child(count_custom_label)
	_folder_label = count_custom_label

	var how_card := UIKit.card_panel(14)
	side.add_child(how_card)
	var hv := UIKit.vbox(7)
	how_card.add_child(hv)
	hv.add_child(UIKit.label("怎么玩", 15, ThemeBuilder.TEXT, true))
	hv.add_child(UIKit.label("· 用方向键或 WASD 移动人物，把所有箱子推到青色目标环上。", 13, ThemeBuilder.TEXT_DIM, false, true))
	hv.add_child(UIKit.label("· 箱子只能推、不能拉，一次只能推动一个箱子。", 13, ThemeBuilder.TEXT_DIM, false, true))
	hv.add_child(UIKit.label("· 在「对应放置」关卡里，箱子必须进入编号相同的目标环。", 13, ThemeBuilder.TEXT_DIM, false, true))
	hv.add_child(UIKit.label("· 游戏中 Z 撤销、R 重来、Esc 返回列表。", 13, ThemeBuilder.TEXT_DIM, false, true))

	var tip_card := UIKit.card_panel(14)
	side.add_child(tip_card)
	var tv := UIKit.vbox(7)
	tip_card.add_child(tv)
	tv.add_child(UIKit.label("制作小贴士", 15, ThemeBuilder.TEXT, true))
	tv.add_child(UIKit.label("· 新建关卡后，先选地板或墙画出地图轮廓，再放人物、箱子和目标点。", 12, ThemeBuilder.TEXT_FAINT, false, true))
	tv.add_child(UIKit.label("· 编辑器右侧的「随机关卡」可输入 8 位种子生成关卡；相同种子会复现同一关卡。", 12, ThemeBuilder.TEXT_FAINT, false, true))
	tv.add_child(UIKit.label("· 编辑器会实时检测是否有解；无解时会给出明确提示。", 12, ThemeBuilder.TEXT_FAINT, false, true))
	tv.add_child(UIKit.label("· 示例关卡点「编辑」后会另存为自制关卡，不会改动原关卡。", 12, ThemeBuilder.TEXT_FAINT, false, true))

	# ---------------- 底部提示条 ----------------
	_toast_label = UIKit.label("", 13, ThemeBuilder.TEXT_DIM, false, true)
	_toast_label.custom_minimum_size = Vector2(0, 20)
	root.add_child(_toast_label)


func _make_stat(parent: HBoxContainer, title: String, value: String, accent: Color) -> Label:
	var card := UIKit.card_panel(10, ThemeBuilder.PANEL, ThemeBuilder.BORDER, 12)
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(card)
	var h := UIKit.hbox(10)
	card.add_child(h)
	var bar := ColorRect.new()
	bar.color = accent
	bar.custom_minimum_size = Vector2(4, 34)
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h.add_child(bar)
	var v := UIKit.vbox(0)
	h.add_child(v)
	v.add_child(UIKit.label(title, 12, ThemeBuilder.TEXT_DIM))
	var val := UIKit.label(value, 20, accent, true)
	v.add_child(val)
	return val


# ---------------------------------------------------------------------------
# 进入与刷新
# ---------------------------------------------------------------------------

func enter() -> void:
	_clear_modal()
	LevelStore.ensure_custom_dir()
	_folder_path_edit.text = LevelStore.get_custom_dir_global()
	_reload_and_refresh("")


func _reload_and_refresh(message: String) -> void:
	if _app != null:
		_app.reload_levels()
	_refresh_list()
	_update_stats()
	if message != "":
		_toast(message, ThemeBuilder.SUCCESS)


func _update_stats() -> void:
	if _app == null:
		return
	var levels: Array = _app.all_levels
	var total := levels.size()
	var custom := 0
	var cleared := 0
	for lv in levels:
		if not lv.builtin:
			custom += 1
		if _app.is_level_cleared(lv.id):
			cleared += 1
	_stat_total.text = str(total)
	_stat_custom.text = str(custom)
	_stat_cleared.text = "%d / %d" % [cleared, total]
	_stat_attempts.text = "%d 次" % _app.results.total_attempts()
	_folder_path_edit.text = LevelStore.get_custom_dir_global()
	if LevelStore.is_custom_dir_fallback():
		_folder_label.text = "共 %d 个文件 · 备用" % custom
		_folder_path_edit.tooltip_text = "系统默认用户目录不可写，已自动改用可写的备用文件夹（路径可以选中复制）"
	else:
		_folder_label.text = "共 %d 个文件" % custom
		_folder_path_edit.tooltip_text = "自制关卡文件夹路径（可以选中复制）"


func _refresh_list() -> void:
	_current_list = _compute_visible_levels()
	_count_label.text = "%d 个结果" % _current_list.size()
	for child in _list_box.get_children():
		_list_box.remove_child(child)
		child.queue_free()
	if _current_list.is_empty():
		var empty := UIKit.card_panel(22, ThemeBuilder.PANEL, ThemeBuilder.BORDER, 14)
		empty.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_list_box.add_child(empty)
		var ev := UIKit.vbox(10)
		ev.alignment = BoxContainer.ALIGNMENT_CENTER
		empty.add_child(ev)
		var msg := "没有找到符合条件的关卡。"
		if _search_edit.text.strip_edges() != "":
			msg = "没有找到包含「%s」的关卡，换个关键词试试？" % _search_edit.text.strip_edges()
		ev.add_child(UIKit.label(msg, 16, ThemeBuilder.TEXT, true))
		ev.add_child(UIKit.label("可以清空搜索或筛选条件，也可以新建一个自己的关卡。", 13, ThemeBuilder.TEXT_DIM))
		var row := UIKit.hbox(8)
		ev.add_child(row)
		var clear_btn := UIKit.button("清空搜索与筛选", "GhostButton")
		clear_btn.pressed.connect(func() -> void: _clear_filters())
		row.add_child(clear_btn)
		var new_btn := UIKit.button("＋ 新建关卡", "PrimaryButton")
		new_btn.pressed.connect(func() -> void: _app.show_editor())
		row.add_child(new_btn)
		return
	for i in _current_list.size():
		_list_box.add_child(_make_level_card(_current_list[i], i))


func _compute_visible_levels() -> Array:
	if _app == null:
		return []
	var all_levels: Array = _app.all_levels
	var filtered: Array = []
	var only_custom := _only_custom_check.button_pressed
	var only_uncleared := _only_uncleared_check.button_pressed
	for lv in all_levels:
		if only_custom and lv.builtin:
			continue
		if only_uncleared and _app.is_level_cleared(lv.id):
			continue
		filtered.append(lv)
	return LevelStore.query(filtered, _search_edit.text, _sort_option.selected)


func _clear_filters() -> void:
	_search_edit.text = ""
	_only_custom_check.button_pressed = false
	_only_uncleared_check.button_pressed = false
	_refresh_list()


func _make_level_card(lv: LevelData, index: int) -> Control:
	var card := UIKit.card_panel(14, ThemeBuilder.PANEL, ThemeBuilder.BORDER, 14)
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.mouse_filter = Control.MOUSE_FILTER_PASS
	var row := UIKit.hbox(14)
	card.add_child(row)

	# 序号/类型图标块
	var icon_panel := PanelContainer.new()
	icon_panel.add_theme_stylebox_override("panel", ThemeBuilder.panel_box(
		ThemeBuilder.PANEL_LIGHT if lv.builtin else Color(0.17, 0.25, 0.28, 0.9),
		ThemeBuilder.BORDER_LIGHT, 12, 8))
	icon_panel.custom_minimum_size = Vector2(58, 58)
	icon_panel.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(icon_panel)
	var icon_v := UIKit.vbox(0)
	icon_v.alignment = BoxContainer.ALIGNMENT_CENTER
	icon_panel.add_child(icon_v)
	var num_label := UIKit.label("%02d" % (index + 1), 20, ThemeBuilder.ACCENT if lv.builtin else ThemeBuilder.TEAL, true)
	num_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	icon_v.add_child(num_label)
	var type_label := UIKit.label("示例" if lv.builtin else "自制", 10, ThemeBuilder.TEXT_DIM)
	type_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	icon_v.add_child(type_label)

	# 中间信息
	var info := UIKit.vbox(5)
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(info)

	var title_row := UIKit.hbox(8)
	info.add_child(title_row)
	var name_label := UIKit.label(lv.name if not lv.name.is_empty() else "未命名关卡", 18, ThemeBuilder.TEXT, true)
	name_label.clip_text = true
	name_label.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	name_label.custom_minimum_size = Vector2(120, 0)
	title_row.add_child(name_label)
	if not lv.builtin:
		title_row.add_child(UIKit.badge("自制", Color.WHITE, Color("3a6f6b"), 11))
	else:
		title_row.add_child(UIKit.badge("示例", Color.WHITE, Color("5a4a30"), 11))
	if lv.matching:
		title_row.add_child(UIKit.badge("对应放置", ThemeBuilder.BG_DEEP, ThemeBuilder.TEAL, 11))
	if lv.level_seed != "":
		title_row.add_child(UIKit.badge("种子 " + lv.level_seed, ThemeBuilder.BG_DEEP, ThemeBuilder.ACCENT, 11))
	if _app != null and _app.is_level_cleared(lv.id):
		title_row.add_child(UIKit.badge("已通关", ThemeBuilder.BG_DEEP, ThemeBuilder.SUCCESS, 11))

	var meta_parts: Array = []
	meta_parts.append("%d×%d" % [lv.width, lv.height])
	meta_parts.append("%d 个箱子" % lv.boxes.size())
	if lv.min_pushes > 0:
		meta_parts.append("最少推动 %d 次" % lv.min_pushes)
	else:
		meta_parts.append("最少推动数未知")
	var updated := LevelStore.format_time(lv.updated_at)
	if updated != "—":
		meta_parts.append("更新于 " + updated)
	info.add_child(UIKit.label(" · ".join(meta_parts), 12, ThemeBuilder.TEXT_DIM))

	var desc := lv.description.strip_edges()
	if desc == "":
		desc = "（没有描述）"
	var desc_label := UIKit.label(desc, 13, ThemeBuilder.TEXT_FAINT, false, true)
	desc_label.max_lines_visible = 2
	desc_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	info.add_child(desc_label)

	# 成绩小字
	if _app != null:
		var rec: Dictionary = _app.results.get_level(lv.id)
		if int(rec.get("clears", 0)) > 0:
			var best := "最佳成绩：%d 次推动 · %d 步 · %s　｜　已通关 %d 次" % [
				int(rec.get("best_pushes", 0)),
				int(rec.get("best_moves", 0)),
				UIKit.format_duration(float(rec.get("best_time_ms", 0)) / 1000.0),
				int(rec.get("clears", 0)),
			]
			info.add_child(UIKit.label(best, 12, ThemeBuilder.SUCCESS.darkened(0.15)))

	# 右侧按钮
	var actions := UIKit.hbox(6)
	actions.alignment = BoxContainer.ALIGNMENT_END
	actions.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(actions)
	var visible_index := index
	var play_btn := UIKit.icon_button("res://assets/icons/play.svg", "开始", "PrimaryButton", "开始游玩这个关卡")
	play_btn.pressed.connect(func() -> void: _on_play(lv, visible_index))
	actions.add_child(play_btn)

	var edit_btn := UIKit.icon_button("res://assets/icons/edit.svg", "编辑", "SmallButton", "在编辑器中打开")
	edit_btn.pressed.connect(func() -> void: _on_edit(lv))
	actions.add_child(edit_btn)

	var dup_btn := UIKit.button("复制", "SmallButton", "复制为一个新的自制关卡")
	dup_btn.pressed.connect(func() -> void: _on_duplicate(lv))
	actions.add_child(dup_btn)

	if not lv.builtin:
		var rename_btn := UIKit.button("重命名", "SmallButton", "修改关卡名称")
		rename_btn.pressed.connect(func() -> void: _on_rename(lv))
		actions.add_child(rename_btn)
		var del_btn := UIKit.button("删除", "DangerButton", "删除这个自制关卡文件")
		del_btn.pressed.connect(func() -> void: _on_delete(lv))
		actions.add_child(del_btn)

	return card


# ---------------------------------------------------------------------------
# 操作
# ---------------------------------------------------------------------------

func _on_play(lv: LevelData, index: int) -> void:
	if _app != null:
		_app.show_game(lv, _current_list, index)


func _on_edit(lv: LevelData) -> void:
	if _app != null:
		_app.open_in_editor(lv)


func _on_duplicate(lv: LevelData) -> void:
	var copy := LevelStore.duplicate_level(lv)
	var res := LevelStore.save(copy)
	if not bool(res.get("ok", false)):
		_toast("复制失败：" + str(res.get("message", "未知错误")), ThemeBuilder.DANGER)
		return
	_reload_and_refresh("已复制为自制关卡「%s」" % copy.name)


func _on_rename(lv: LevelData) -> void:
	if lv.builtin:
		return
	_clear_modal()
	var dlg := ModalDialog.show_modal(
		self,
		"重命名关卡",
		"为「%s」输入新的名称。留空保存时会使用系统时间「年-月-日-时:分」自动命名。" % lv.name,
		[
			{"id": "cancel", "text": "取消", "variation": "GhostButton"},
			{"id": "ok", "text": "保存", "variation": "PrimaryButton"},
		],
		{"input": true, "initial": lv.name, "placeholder": "关卡名称", "default": "ok", "cancel": "cancel", "width": 520}
	)
	_modal = dlg
	dlg.closed.connect(_on_rename_closed.bind(lv))


func _on_rename_closed(action_id: String, text: String, lv: LevelData) -> void:
	_modal = null
	if action_id != "ok":
		return
	var res := LevelStore.rename_level(lv, text)
	if bool(res.get("ok", false)):
		_reload_and_refresh("已重命名为「%s」" % lv.name)
	else:
		_toast("重命名失败：" + str(res.get("message", "未知错误")), ThemeBuilder.DANGER)


func _on_delete(lv: LevelData) -> void:
	if lv.builtin:
		return
	_clear_modal()
	var dlg := ModalDialog.show_modal(
		self,
		"删除关卡",
		"确定要删除自制关卡「%s」吗？\n\n对应的 JSON 文件会从自制关卡文件夹中永久移除，已保存的通关成绩也会一并清除，此操作无法撤销。" % lv.name,
		[
			{"id": "cancel", "text": "取消", "variation": "GhostButton"},
			{"id": "delete", "text": "永久删除", "variation": "DangerButton"},
		],
		{"default": "cancel", "cancel": "cancel", "width": 480}
	)
	_modal = dlg
	dlg.closed.connect(_on_delete_closed.bind(lv))


func _on_delete_closed(action_id: String, _text: String, lv: LevelData) -> void:
	_modal = null
	if action_id != "delete":
		return
	var res := LevelStore.delete_level(lv)
	if bool(res.get("ok", false)):
		if _app != null:
			_app.forget_level_progress(lv.id)
		_reload_and_refresh("已删除「%s」" % lv.name)
	else:
		_toast("删除失败：" + str(res.get("message", "未知错误")), ThemeBuilder.DANGER)


func _open_folder() -> void:
	var path := LevelStore.get_custom_dir_global()
	_folder_path_edit.text = path
	if LevelStore.open_custom_folder():
		_clear_modal()
		_toast("已打开自制关卡文件夹：" + path, ThemeBuilder.TEXT_DIM)
		return
	_toast("未能打开文件夹，请查看弹窗提示", ThemeBuilder.DANGER)
	_show_folder_open_failed_modal(path)


func _show_folder_open_failed_modal(path: String) -> void:
	## 系统拒绝或无法调起资源管理器时，明确告知用户并给出可执行的替代方案：
	## 复制实际文件夹路径后自行粘贴到资源管理器地址栏；或重试一次。
	_clear_modal()
	var stage := LevelStore.last_open_stage
	var reason := LevelStore.last_open_error
	if reason == "":
		reason = "未知错误"
	var message := ""
	var buttons: Array = []
	var options := {"default": "close", "cancel": "close", "width": 600}
	var default_id := "close"
	if stage == "dir":
		message = "无法打开自制关卡文件夹，因为文件夹准备失败。\n\n%s\n\n请检查磁盘空间与文件夹权限后点击「重试」；您也可以先保存或备份已有关卡，再排查目录问题。" % reason
		buttons = [
			{"id": "retry", "text": "重试", "variation": "GhostButton"},
			{"id": "close", "text": "关闭", "variation": "PrimaryButton"},
		]
	else:
		message = "无法自动打开自制关卡文件夹。\n\n文件夹位置：\n%s\n\n%s\n\n请点击「复制路径」，然后打开文件资源管理器，在地址栏中粘贴并回车即可进入该文件夹。" % [path, reason]
		buttons = [
			{"id": "retry", "text": "重试", "variation": "GhostButton"},
			{"id": "copy", "text": "复制路径", "variation": "PrimaryButton"},
			{"id": "close", "text": "关闭", "variation": "GhostButton"},
		]
		default_id = "copy"
	options["default"] = default_id
	var dlg := ModalDialog.show_modal(self, "无法打开文件夹", message, buttons, options)
	_modal = dlg
	dlg.closed.connect(_on_folder_open_failed_closed.bind(path))


func _on_folder_open_failed_closed(action_id: String, _text: String, path: String) -> void:
	_modal = null
	if action_id == "copy":
		var copy_text := path
		if OS.get_name() == "Windows":
			copy_text = path.replace("/", "\\")
		DisplayServer.clipboard_set(copy_text)
		_toast("已复制文件夹路径，请粘贴到文件资源管理器的地址栏中打开：%s" % path, ThemeBuilder.SUCCESS)
	elif action_id == "retry":
		_open_folder.call_deferred()


func _toast(text: String, color: Color = ThemeBuilder.TEXT_DIM) -> void:
	if _toast_label == null:
		return
	_toast_label.text = text
	_toast_label.add_theme_color_override("font_color", color)


func _clear_modal() -> void:
	if _modal != null and is_instance_valid(_modal):
		_modal.queue_free()
	_modal = null
