class_name ModalDialog
extends Control
## 应用内模态对话框（重命名、确认、错误列表等）。

signal closed(action_id: String, input_text: String)

var _dialog: PanelContainer
var _input_edit: LineEdit
var _message: String = ""
var _buttons: Array = []
var _default_id: String = ""
var _cancel_id: String = "cancel"
var _finished: bool = false
var _options: Dictionary = {}


static func show_modal(parent: Control, title: String, message: String, buttons: Array, options: Dictionary = {}) -> ModalDialog:
	var dlg := ModalDialog.new()
	dlg._message = message
	dlg._buttons = buttons
	dlg._options = options
	dlg._default_id = str(options.get("default", ""))
	dlg._cancel_id = str(options.get("cancel", "cancel"))
	dlg.mouse_filter = Control.MOUSE_FILTER_STOP
	dlg.z_index = 100
	parent.add_child(dlg)
	dlg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dlg._build(title)
	dlg._focus_default.call_deferred()
	# 轻微淡入
	dlg.modulate.a = 0.0
	var tw := dlg.create_tween()
	tw.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
	tw.tween_property(dlg, "modulate:a", 1.0, 0.12)
	return dlg


func _build(title: String) -> void:
	var dim := ColorRect.new()
	dim.color = Color(0.02, 0.035, 0.06, 0.78)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(dim)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	var center := CenterContainer.new()
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	_dialog = PanelContainer.new()
	var width := int(_options.get("width", 500))
	_dialog.custom_minimum_size = Vector2(width, 0)
	_dialog.add_theme_stylebox_override("panel", ThemeBuilder.panel_box(Color("131d30"), ThemeBuilder.BORDER_LIGHT, 18, 26))
	_dialog.mouse_filter = Control.MOUSE_FILTER_STOP
	center.add_child(_dialog)

	var v := UIKit.vbox(14)
	_dialog.add_child(v)

	var title_label := UIKit.title_label(title, 22)
	v.add_child(title_label)

	var msg := UIKit.label(_message, 15, ThemeBuilder.TEXT_DIM, false, true)
	msg.custom_minimum_size = Vector2(width - 60, 0)
	v.add_child(msg)

	if bool(_options.get("input", false)):
		_input_edit = LineEdit.new()
		_input_edit.text = str(_options.get("initial", ""))
		_input_edit.placeholder_text = str(_options.get("placeholder", ""))
		_input_edit.max_length = 60
		_input_edit.custom_minimum_size = Vector2(0, 44)
		_input_edit.select_all_on_focus = true
		_input_edit.text_submitted.connect(func(_t: String) -> void:
			var pid := _default_id
			if pid == "" and not _buttons.is_empty():
				pid = str(_buttons[0]["id"])
			_finish(pid, _input_edit.text)
		)
		v.add_child(_input_edit)
		if _options.has("hint"):
			var hint := UIKit.label(str(_options["hint"]), 12, ThemeBuilder.TEXT_FAINT, false, true)
			v.add_child(hint)

	var btn_row := UIKit.hbox(10)
	btn_row.alignment = BoxContainer.ALIGNMENT_END
	btn_row.set_meta("is_dialog_buttons", true)
	v.add_child(btn_row)
	for b in _buttons:
		var btn := UIKit.button(str(b.get("text", "确定")), str(b.get("variation", "")))
		var bid := str(b.get("id", "ok"))
		btn.set_meta("action_id", bid)
		btn.pressed.connect(func() -> void:
			_finish(bid, _input_edit.text if _input_edit != null else "")
		)
		btn_row.add_child(btn)


func _focus_default() -> void:
	if _finished or not is_inside_tree():
		return
	if _input_edit != null:
		_input_edit.grab_focus()
		_input_edit.caret_column = _input_edit.text.length()
		return
	var buttons := _collect_buttons(self)
	if buttons.is_empty():
		return
	for b in buttons:
		if _default_id != "" and str(b.get_meta("action_id", "")) == _default_id:
			b.grab_focus()
			return
	buttons[0].grab_focus()


func _collect_buttons(node: Node) -> Array:
	var out: Array = []
	for child in node.get_children():
		if child is HBoxContainer and child.get_meta("is_dialog_buttons", false):
			for b in child.get_children():
				if b is Button:
					out.append(b)
		else:
			out.append_array(_collect_buttons(child))
	return out


func _input(event: InputEvent) -> void:
	if _finished:
		return
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_ESCAPE:
		get_viewport().set_input_as_handled()
		_finish(_cancel_id, _input_edit.text if _input_edit != null else "")


func _finish(action_id: String, text: String) -> void:
	if _finished:
		return
	_finished = true
	closed.emit(action_id, text)
	queue_free()
