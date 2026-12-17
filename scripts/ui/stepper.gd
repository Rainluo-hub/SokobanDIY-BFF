class_name Stepper
extends HBoxContainer
## 数字步进器：[-] 数值 [+]。
signal value_changed(new_value: int)

var value: int = 0
var min_value: int = 0
var max_value: int = 10
var _label: Label
var _minus: Button
var _plus: Button


func _init(min_v: int = 0, max_v: int = 10, v: int = 0, suffix: String = "") -> void:
	min_value = min_v
	max_value = max_v
	value = clampi(v, min_v, max_v)
	add_theme_constant_override("separation", 6)
	_minus = UIKit.button("−", "SmallButton")
	_minus.custom_minimum_size = Vector2(34, 32)
	_minus.tooltip_text = "减少"
	_minus.pressed.connect(func() -> void: _step(-1))
	add_child(_minus)
	_label = UIKit.label(str(value) + suffix, 16, ThemeBuilder.TEXT, true)
	_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_label.custom_minimum_size = Vector2(58, 0)
	add_child(_label)
	_plus = UIKit.button("+", "SmallButton")
	_plus.custom_minimum_size = Vector2(34, 32)
	_plus.tooltip_text = "增加"
	_plus.pressed.connect(func() -> void: _step(1))
	add_child(_plus)
	_refresh()


func _step(delta: int) -> void:
	set_value(value + delta)


func set_value(v: int, emit: bool = true) -> void:
	var nv := clampi(v, min_value, max_value)
	if nv == value:
		return
	value = nv
	_refresh()
	if emit:
		value_changed.emit(value)


func set_range(min_v: int, max_v: int) -> void:
	min_value = min_v
	max_value = max_v
	var nv := clampi(value, min_value, max_value)
	if nv != value:
		value = nv
	_refresh()


func _refresh() -> void:
	if _label != null:
		_label.text = str(value)
	if _minus != null:
		_minus.disabled = value <= min_value
	if _plus != null:
		_plus.disabled = value >= max_value
