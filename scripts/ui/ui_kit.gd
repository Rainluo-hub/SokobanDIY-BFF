class_name UIKit
extends RefCounted
## 轻量 UI 构建辅助，统一字体、颜色与常用布局。


static func label(text: String, size: int = 15, color: Color = ThemeBuilder.TEXT, bold: bool = false, wrap: bool = false) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	if bold:
		l.add_theme_font_override("font", ThemeBuilder.bold_font())
	if wrap:
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return l


static func title_label(text: String, size: int = 28, color: Color = ThemeBuilder.TEXT) -> Label:
	return label(text, size, color, true)


static func rich_hint(text: String = "", size: int = 12, color: Color = ThemeBuilder.TEXT_DIM) -> RichTextLabel:
	## 可自动换行、随文本更新最小高度的说明文字（Label.autowrap 在运行中改文本时容易漏算高度）。
	var l := RichTextLabel.new()
	l.bbcode_enabled = false
	l.fit_content = true
	l.scroll_active = false
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.add_theme_font_size_override("normal_font_size", size)
	l.add_theme_color_override("default_color", color)
	l.text = text
	return l


static func button(text: String, variation: String = "", tooltip: String = "") -> Button:
	var b := Button.new()
	b.text = text
	if variation != "":
		b.theme_type_variation = variation
	if tooltip != "":
		b.tooltip_text = tooltip
	b.focus_mode = Control.FOCUS_ALL
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	return b


static func icon_button(icon_path: String, text: String, variation: String = "", tooltip: String = "") -> Button:
	var b := button(text, variation, tooltip)
	var tex := load_texture(icon_path)
	if tex != null:
		b.icon = tex
		b.expand_icon = true
		b.add_theme_constant_override("icon_max_width", 20)
		b.add_theme_constant_override("h_separation", 8)
	return b


static func panel(style: StyleBox = null) -> PanelContainer:
	var p := PanelContainer.new()
	if style != null:
		p.add_theme_stylebox_override("panel", style)
	return p


static func card_panel(padding: int = 16, bg: Color = ThemeBuilder.PANEL, border: Color = ThemeBuilder.BORDER, radius: int = 14) -> PanelContainer:
	return panel(ThemeBuilder.panel_box(bg, border, radius, padding))


static func hbox(separation: int = 12) -> HBoxContainer:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", separation)
	return h


static func vbox(separation: int = 12) -> VBoxContainer:
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", separation)
	return v


static func spacer(expand: bool = true, min_size: Vector2 = Vector2.ZERO) -> Control:
	var c := Control.new()
	c.custom_minimum_size = min_size
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if expand:
		c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		c.size_flags_vertical = Control.SIZE_EXPAND_FILL
	return c


static func margin(child: Control, left: int = 0, top: int = 0, right: int = 0, bottom: int = 0) -> MarginContainer:
	var m := MarginContainer.new()
	m.add_theme_constant_override("margin_left", left)
	m.add_theme_constant_override("margin_top", top)
	m.add_theme_constant_override("margin_right", right)
	m.add_theme_constant_override("margin_bottom", bottom)
	if child != null:
		m.add_child(child)
	return m


static func full_rect(ctrl: Control) -> void:
	ctrl.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)


static func load_texture(path: String) -> Texture2D:
	if ResourceLoader.exists(path):
		var res := load(path)
		if res is Texture2D:
			return res
	return null


static func texture_for(icon_name: String) -> Texture2D:
	## 先找 PNG（如果存在），再找 SVG。
	for ext in ["png", "svg"]:
		var p := "res://assets/icons/%s.%s" % [icon_name, ext]
		if ResourceLoader.exists(p):
			return load(p)
	return null


static func tool_texture(tool_name: String) -> Texture2D:
	for ext in ["png", "svg"]:
		var p := "res://assets/icons/tool_%s.%s" % [tool_name, ext]
		if ResourceLoader.exists(p):
			return load(p)
	return null


static func tile_texture(tile_name: String) -> Texture2D:
	for ext in ["png", "svg"]:
		var p := "res://assets/tiles/%s.%s" % [tile_name, ext]
		if ResourceLoader.exists(p):
			return load(p)
	return null


static func badge(text: String, fg: Color, bg: Color, size: int = 12) -> PanelContainer:
	var p := PanelContainer.new()
	var sb := ThemeBuilder.box(bg, Color(fg, 0.35), 999, 1)
	sb.content_margin_left = 9
	sb.content_margin_right = 9
	sb.content_margin_top = 2
	sb.content_margin_bottom = 2
	p.add_theme_stylebox_override("panel", sb)
	p.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var l := label(text, size, fg, true)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	p.add_child(l)
	return p


static func hline(color: Color = ThemeBuilder.BORDER) -> ColorRect:
	var r := ColorRect.new()
	r.color = color
	r.custom_minimum_size = Vector2(0, 1)
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return r


static func format_duration(seconds: float) -> String:
	var total := int(seconds)
	return "%02d:%02d" % [total / 60, total % 60]
