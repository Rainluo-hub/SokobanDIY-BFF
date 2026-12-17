class_name ThemeBuilder
extends RefCounted
## 统一主题与配色：深海军蓝 + 琥珀强调 + 奶油地板 + 木箱 + 青绿目标。

const BG := Color("0b1220")
const BG_DEEP := Color("080e19")
const PANEL := Color("141e31")
const PANEL_ALT := Color("1a2740")
const PANEL_LIGHT := Color("223250")
const BORDER := Color("2b3d5f")
const BORDER_LIGHT := Color("3c557f")
const TEXT := Color("e9f0fa")
const TEXT_DIM := Color("9fb0cb")
const TEXT_FAINT := Color("6f82a1")
const ACCENT := Color("f6b44a")
const ACCENT_HOVER := Color("ffc76b")
const ACCENT_PRESSED := Color("d9942e")
const ACCENT_TEXT := Color("261a05")
const TEAL := Color("4fd1c5")
const SUCCESS := Color("47d69a")
const DANGER := Color("ff6b6b")
const DANGER_DARK := Color("d94b4b")
const WARNING := Color("f6b44a")
const INFO := Color("6ea8ff")

static var _regular: Font
static var _bold: Font


static func regular_font() -> Font:
	if _regular == null:
		_regular = _make_system_font(400)
	return _regular


static func bold_font() -> Font:
	if _bold == null:
		_bold = _make_system_font(700)
	return _bold


static func _make_system_font(weight: int) -> SystemFont:
	var font := SystemFont.new()
	font.font_names = PackedStringArray([
		"Microsoft YaHei UI", "Microsoft YaHei", "PingFang SC",
		"Noto Sans CJK SC", "Source Han Sans SC", "Segoe UI", "sans-serif",
	])
	font.font_weight = weight
	font.allow_system_fallback = true
	font.antialiasing = TextServer.FONT_ANTIALIASING_GRAY
	return font


static func box(bg: Color, border: Color, radius: int = 12, border_width: int = 1) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(border_width)
	sb.set_corner_radius_all(radius)
	sb.anti_aliasing = true
	return sb


static func panel_box(bg: Color = PANEL, border: Color = BORDER, radius: int = 16, margin: int = 18) -> StyleBoxFlat:
	var sb := box(bg, border, radius)
	sb.content_margin_left = margin
	sb.content_margin_right = margin
	sb.content_margin_top = margin
	sb.content_margin_bottom = margin
	return sb


static func _button_box(bg: Color, border: Color, pressed: bool = false) -> StyleBoxFlat:
	var sb := box(bg, border, 10)
	sb.content_margin_left = 16
	sb.content_margin_right = 16
	sb.content_margin_top = 8
	sb.content_margin_bottom = 8
	if pressed:
		sb.content_margin_top = 10
		sb.content_margin_bottom = 6
	return sb


static func _make_button_styles(theme: Theme, type_name: String, normal: Color, hover: Color, pressed: Color, border: Color, text_color: Color, border_width: int = 1) -> void:
	theme.set_stylebox("normal", type_name, _button_box(normal, border))
	theme.set_stylebox("hover", type_name, _button_box(hover, BORDER_LIGHT if border == BORDER else border))
	theme.set_stylebox("pressed", type_name, _button_box(pressed, BORDER_LIGHT if border == BORDER else border, true))
	theme.set_stylebox("disabled", type_name, _button_box(Color(normal, 0.38), Color(border, 0.45)))
	theme.set_stylebox("focus", type_name, box(Color(0, 0, 0, 0), ACCENT, 10, 2))
	theme.set_color("font_color", type_name, text_color)
	theme.set_color("font_hover_color", type_name, text_color.lightened(0.08))
	theme.set_color("font_pressed_color", type_name, text_color)
	theme.set_color("font_focus_color", type_name, text_color)
	theme.set_color("font_disabled_color", type_name, Color(text_color, 0.45))
	theme.set_color("font_hover_pressed_color", type_name, text_color)


static func build() -> Theme:
	var theme := Theme.new()
	theme.default_font = regular_font()
	theme.default_font_size = 15

	# 基础按钮风格
	_make_button_styles(theme, "Button", PANEL_ALT, PANEL_LIGHT, Color("15233a"), BORDER, TEXT)
	theme.set_type_variation("PrimaryButton", "Button")
	_make_button_styles(theme, "PrimaryButton", ACCENT, ACCENT_HOVER, ACCENT_PRESSED, ACCENT, ACCENT_TEXT)
	theme.set_type_variation("DangerButton", "Button")
	_make_button_styles(theme, "DangerButton", Color("3a1f28"), Color("4d2833"), Color("2c171f"), Color("6b3644"), Color("ffb3b3"))
	theme.set_type_variation("GhostButton", "Button")
	_make_button_styles(theme, "GhostButton", Color(0, 0, 0, 0), PANEL_ALT, Color("15233a"), Color(0, 0, 0, 0), TEXT_DIM)
	theme.set_type_variation("SmallButton", "Button")
	_make_button_styles(theme, "SmallButton", PANEL_ALT, PANEL_LIGHT, Color("15233a"), BORDER, TEXT)
	theme.set_stylebox("normal", "SmallButton", _small_box(PANEL_ALT, BORDER))
	theme.set_stylebox("hover", "SmallButton", _small_box(PANEL_LIGHT, BORDER_LIGHT))
	theme.set_stylebox("pressed", "SmallButton", _small_box(Color("15233a"), BORDER_LIGHT, true))
	theme.set_stylebox("focus", "SmallButton", _small_box(Color(0, 0, 0, 0), ACCENT, false, 2))
	theme.set_font_size("font_size", "SmallButton", 13)

	# OptionButton 与按钮同风格
	_make_button_styles(theme, "OptionButton", PANEL_ALT, PANEL_LIGHT, Color("15233a"), BORDER, TEXT)
	theme.set_constant("arrow_margin", "OptionButton", 10)

	# 输入框
	var le_normal := box(BG_DEEP, BORDER, 10)
	le_normal.content_margin_left = 12
	le_normal.content_margin_right = 12
	le_normal.content_margin_top = 8
	le_normal.content_margin_bottom = 8
	var le_focus := box(BG_DEEP, ACCENT, 10, 2)
	le_focus.content_margin_left = 12
	le_focus.content_margin_right = 12
	le_focus.content_margin_top = 8
	le_focus.content_margin_bottom = 8
	theme.set_stylebox("normal", "LineEdit", le_normal)
	theme.set_stylebox("read_only", "LineEdit", le_normal)
	theme.set_stylebox("focus", "LineEdit", le_focus)
	theme.set_color("font_color", "LineEdit", TEXT)
	theme.set_color("font_placeholder_color", "LineEdit", TEXT_FAINT)
	theme.set_color("font_selected_color", "LineEdit", BG)
	theme.set_color("font_uneditable_color", "LineEdit", TEXT_FAINT)
	theme.set_color("caret_color", "LineEdit", ACCENT)
	theme.set_color("selection_color", "LineEdit", Color(ACCENT, 0.55))
	theme.set_font_size("font_size", "LineEdit", 16)
	theme.set_constant("minimum_character_width", "LineEdit", 4)

	# 标签
	theme.set_color("font_color", "Label", TEXT)
	theme.set_font_size("font_size", "Label", 15)

	# 面板
	theme.set_stylebox("panel", "PanelContainer", panel_box())
	theme.set_stylebox("panel", "Panel", panel_box())

	# 弹出菜单
	var menu_panel := panel_box(PANEL, BORDER_LIGHT, 10, 8)
	theme.set_stylebox("panel", "PopupMenu", menu_panel)
	theme.set_stylebox("hover", "PopupMenu", box(PANEL_LIGHT, BORDER_LIGHT, 6, 0))
	theme.set_stylebox("separator", "PopupMenu", _separator_box())
	theme.set_color("font_color", "PopupMenu", TEXT)
	theme.set_color("font_hover_color", "PopupMenu", ACCENT_HOVER)
	theme.set_color("font_disabled_color", "PopupMenu", TEXT_FAINT)
	theme.set_font_size("font_size", "PopupMenu", 15)
	theme.set_constant("v_separation", "PopupMenu", 8)
	theme.set_constant("item_start_padding", "PopupMenu", 10)
	theme.set_constant("item_end_padding", "PopupMenu", 10)

	# 滚动条
	theme.set_stylebox("scroll", "VScrollBar", box(Color("0d1524"), Color(0, 0, 0, 0), 5, 0))
	theme.set_stylebox("grabber", "VScrollBar", box(BORDER_LIGHT, BORDER_LIGHT, 5, 0))
	theme.set_stylebox("grabber_highlight", "VScrollBar", box(ACCENT, ACCENT, 5, 0))
	theme.set_stylebox("grabber_pressed", "VScrollBar", box(ACCENT_PRESSED, ACCENT_PRESSED, 5, 0))
	theme.set_stylebox("scroll", "HScrollBar", box(Color("0d1524"), Color(0, 0, 0, 0), 5, 0))
	theme.set_stylebox("grabber", "HScrollBar", box(BORDER_LIGHT, BORDER_LIGHT, 5, 0))
	theme.set_stylebox("grabber_highlight", "HScrollBar", box(ACCENT, ACCENT, 5, 0))
	theme.set_stylebox("grabber_pressed", "HScrollBar", box(ACCENT_PRESSED, ACCENT_PRESSED, 5, 0))

	# 提示气泡
	theme.set_stylebox("panel", "TooltipPanel", panel_box(BG_DEEP, BORDER_LIGHT, 8, 10))
	theme.set_color("font_color", "TooltipLabel", TEXT)
	theme.set_font_size("font_size", "TooltipLabel", 13)

	# 复选框（默认图标 + 主题文字）
	theme.set_color("font_color", "CheckBox", TEXT)
	theme.set_color("font_hover_color", "CheckBox", ACCENT_HOVER)
	theme.set_color("font_pressed_color", "CheckBox", TEXT)
	theme.set_color("font_focus_color", "CheckBox", TEXT)
	theme.set_stylebox("normal", "CheckBox", StyleBoxEmpty.new())
	theme.set_stylebox("hover", "CheckBox", StyleBoxEmpty.new())
	theme.set_stylebox("pressed", "CheckBox", StyleBoxEmpty.new())
	theme.set_stylebox("focus", "CheckBox", StyleBoxEmpty.new())
	theme.set_font_size("font_size", "CheckBox", 15)

	# 容器间距默认 0，由布局显式控制
	return theme


static func _small_box(bg: Color, border: Color, pressed: bool = false, border_width: int = 1) -> StyleBoxFlat:
	var sb := box(bg, border, 8, border_width)
	sb.content_margin_left = 10
	sb.content_margin_right = 10
	sb.content_margin_top = 5
	sb.content_margin_bottom = 5
	if pressed:
		sb.content_margin_top = 6
		sb.content_margin_bottom = 4
	return sb


static func _separator_box() -> StyleBoxLine:
	var line := StyleBoxLine.new()
	line.color = BORDER
	line.thickness = 1
	line.vertical = false
	return line
