class_name BoardView
extends Control
## 自绘棋盘：同时用于游戏、编辑器和关卡缩略预览。
## 支持滚轮缩放（以鼠标为中心）、中键/空格+左键平移、编辑器悬停预览与拖动绘制。

signal cell_pressed(cell: Vector2i, button: int)
signal cell_drag(cell: Vector2i)
signal stroke_ended()
signal cell_hovered(cell: Vector2i, inside: bool)

const MODE_EDITOR := 0
const MODE_GAME := 1
const MODE_PREVIEW := 2

const TOOL_FLOOR := 0
const TOOL_WALL := 1
const TOOL_VOID := 2
const TOOL_PLAYER := 3
const TOOL_BOX := 4
const TOOL_TARGET := 5
const TOOL_ERASER := 6

const GROUP_COLORS: Array[Color] = [
	Color("4fd1c5"), Color("f6b44a"), Color("6ea8ff"), Color("ff8fb1"),
	Color("8ee06e"), Color("c39bff"), Color("ff9f5a"), Color("5ad1ff"),
	Color("ff7b7b"), Color("d6e06a"), Color("7de0c0"), Color("e0a0ff"),
]

var mode: int = MODE_PREVIEW
var interactive: bool = false
var hover_tool: int = TOOL_FLOOR
var hover_group: int = 1
var show_group_badges: bool = true

var _level: LevelData
var _state: GameState
var _tex_floor: Texture2D
var _tex_floor_alt: Texture2D
var _tex_wall: Texture2D
var _tex_target: Texture2D
var _tex_box: Texture2D
var _tex_player: Texture2D
var _art_loaded: bool = false
var _bg_sb: StyleBoxFlat

# 视图变换
var _zoom: float = 1.0
var _pan: Vector2 = Vector2.ZERO
var _base_tile: float = 32.0
var _tile: float = 32.0
var _origin: Vector2 = Vector2.ZERO
var _map_px: Vector2 = Vector2.ZERO

# 交互状态
var _hover_cell: Vector2i = Vector2i(-1, -1)
var _hover_inside: bool = false
var _stroke_active: bool = false
var _last_stroke_cell: Vector2i = Vector2i(-1, -1)
var _panning: bool = false
var _pan_last: Vector2 = Vector2.ZERO

# 动画（游戏模式）
var _anim_t: float = 1.0
var _animating: bool = false
var _anim_duration: float = 0.085
var _anim_player_from: Vector2 = Vector2.ZERO
var _anim_player_to: Vector2 = Vector2.ZERO
var _anim_box_index: int = -1
var _anim_box_from: Vector2 = Vector2.ZERO
var _anim_box_to: Vector2 = Vector2.ZERO


func _ready() -> void:
	clip_contents = true
	mouse_filter = Control.MOUSE_FILTER_STOP if interactive else Control.MOUSE_FILTER_IGNORE
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	_bg_sb = ThemeBuilder.panel_box(Color("070d17"), ThemeBuilder.BORDER, 16, 0)
	resized.connect(queue_redraw)
	set_process(false)


func _ensure_art() -> void:
	if _art_loaded:
		return
	_art_loaded = true
	_tex_floor = UIKit.tile_texture("floor")
	_tex_floor_alt = UIKit.tile_texture("floor_alt")
	_tex_wall = UIKit.tile_texture("wall")
	_tex_target = UIKit.tile_texture("target")
	_tex_box = UIKit.tile_texture("crate")
	_tex_player = UIKit.tile_texture("player")


func set_level(level: LevelData) -> void:
	_level = level
	_state = null
	_hover_cell = Vector2i(-1, -1)
	_hover_inside = false
	_clear_anim()
	queue_redraw()


func set_game_state(state: GameState) -> void:
	_state = state
	_level = null
	_hover_cell = Vector2i(-1, -1)
	_hover_inside = false
	_clear_anim()
	queue_redraw()


func set_mode(new_mode: int) -> void:
	mode = new_mode
	interactive = new_mode != MODE_PREVIEW
	mouse_filter = Control.MOUSE_FILTER_STOP if interactive else Control.MOUSE_FILTER_IGNORE
	queue_redraw()


func set_hover_tool(tool: int, group: int = 1) -> void:
	hover_tool = tool
	hover_group = group
	queue_redraw()


func reset_view() -> void:
	_zoom = 1.0
	_pan = Vector2.ZERO
	queue_redraw()


func zoom_by(factor: float) -> void:
	_zoom = clampf(_zoom * factor, 0.35, 5.0)
	queue_redraw()


func refresh() -> void:
	queue_redraw()


# ---------------------------------------------------------------------------
# 输入
# ---------------------------------------------------------------------------

func _gui_input(event: InputEvent) -> void:
	if not interactive:
		return
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			_zoom_at(mb.position, 1.15)
			accept_event()
			return
		if mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			_zoom_at(mb.position, 1.0 / 1.15)
			accept_event()
			return
		if mb.button_index == MOUSE_BUTTON_MIDDLE:
			_panning = mb.pressed
			_pan_last = mb.position
			if mb.pressed:
				mouse_default_cursor_shape = Control.CURSOR_DRAG
			else:
				mouse_default_cursor_shape = Control.CURSOR_ARROW
			accept_event()
			return
		if mode == MODE_EDITOR:
			if mb.button_index == MOUSE_BUTTON_LEFT:
				if mb.pressed:
					_recalc_layout()
					var cell := _cell_at(mb.position)
					if _in_map(cell):
						_stroke_active = true
						_last_stroke_cell = cell
						cell_pressed.emit(cell, MOUSE_BUTTON_LEFT)
				else:
					if _stroke_active:
						_stroke_active = false
						stroke_ended.emit()
				accept_event()
				return
			if mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed:
				_recalc_layout()
				var cell_r := _cell_at(mb.position)
				if _in_map(cell_r):
					cell_pressed.emit(cell_r, MOUSE_BUTTON_RIGHT)
				accept_event()
				return
	elif event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		if _panning:
			_pan += mm.position - _pan_last
			_pan_last = mm.position
			_pan = _pan.clamp(-_map_px * 2.0, _map_px * 2.0)
			queue_redraw()
			accept_event()
			return
		_update_hover(mm.position)
		if _stroke_active and mode == MODE_EDITOR:
			_recalc_layout()
			var cell := _cell_at(mm.position)
			if _in_map(cell) and cell != _last_stroke_cell:
				_last_stroke_cell = cell
				cell_drag.emit(cell)


func _notification(what: int) -> void:
	if what == NOTIFICATION_MOUSE_EXIT:
		if _hover_inside:
			_hover_inside = false
			_hover_cell = Vector2i(-1, -1)
			cell_hovered.emit(_hover_cell, false)
			queue_redraw()
func _update_hover(local_pos: Vector2) -> void:
	_recalc_layout()
	if mode != MODE_EDITOR:
		return
	var cell := _cell_at(local_pos)
	var inside := _in_map(cell)
	if inside != _hover_inside or cell != _hover_cell:
		_hover_inside = inside
		_hover_cell = cell if inside else Vector2i(-1, -1)
		cell_hovered.emit(_hover_cell, inside)
		queue_redraw()


func _zoom_at(local_pos: Vector2, factor: float) -> void:
	_recalc_layout()
	if _tile <= 0.0:
		return
	var map_pos := (local_pos - _origin) / _tile
	var new_zoom := clampf(_zoom * factor, 0.35, 5.0)
	if is_equal_approx(new_zoom, _zoom):
		return
	_zoom = new_zoom
	# 重新计算基础布局尺寸（不含 pan）
	_recalc_layout()
	var desired_origin := local_pos - map_pos * _tile
	var center_origin := (size - _map_px) * 0.5
	_pan = desired_origin - center_origin
	_pan = _pan.clamp(-_map_px * 2.0, _map_px * 2.0)
	queue_redraw()


func _map_w() -> int:
	if _state != null:
		return _state.width
	if _level != null:
		return _level.width
	return 1


func _map_h() -> int:
	if _state != null:
		return _state.height
	if _level != null:
		return _level.height
	return 1


func _recalc_layout() -> void:
	var pad: float = 4.0 if mode == MODE_PREVIEW else 14.0
	var avail := Vector2(maxf(1.0, size.x - pad * 2.0), maxf(1.0, size.y - pad * 2.0))
	var mw := maxi(1, _map_w())
	var mh := maxi(1, _map_h())
	var raw: float = minf(avail.x / float(mw), avail.y / float(mh))
	var min_tile: float = 1.0 if mode == MODE_PREVIEW else 5.0
	var max_tile: float = 48.0 if mode == MODE_PREVIEW else 76.0
	_base_tile = clampf(floorf(raw), min_tile, max_tile)
	_tile = _base_tile * _zoom
	_map_px = Vector2(float(mw), float(mh)) * _tile
	_origin = (size - _map_px) * 0.5 + _pan


func _cell_at(local_pos: Vector2) -> Vector2i:
	if _tile <= 0.0:
		return Vector2i(-1, -1)
	var rel := (local_pos - _origin) / _tile
	return Vector2i(floori(rel.x), floori(rel.y))


func _in_map(cell: Vector2i) -> bool:
	return cell.x >= 0 and cell.y >= 0 and cell.x < _map_w() and cell.y < _map_h()


func _cell_rect(cell: Vector2i) -> Rect2:
	return Rect2(_origin + Vector2(float(cell.x), float(cell.y)) * _tile, Vector2(_tile, _tile))


# ---------------------------------------------------------------------------
# 游戏移动动画
# ---------------------------------------------------------------------------

func play_move(prev_player: Vector2i, result: Dictionary) -> void:
	if _state == null or not bool(result.get("moved", false)):
		return
	_anim_player_from = Vector2(prev_player)
	_anim_player_to = Vector2(_state.player)
	_anim_box_index = -1
	if bool(result.get("pushed", false)):
		_anim_box_index = int(result.get("box_index", -1))
		var bf: Vector2i = result.get("box_from", Vector2i.ZERO)
		var bt: Vector2i = result.get("box_to", Vector2i.ZERO)
		_anim_box_from = Vector2(bf)
		_anim_box_to = Vector2(bt)
	_anim_t = 0.0
	_animating = true
	set_process(true)
	queue_redraw()


func _clear_anim() -> void:
	_animating = false
	_anim_t = 1.0
	_anim_box_index = -1
	set_process(false)


func _process(delta: float) -> void:
	if not _animating:
		set_process(false)
		return
	_anim_t = minf(1.0, _anim_t + delta / _anim_duration)
	if _anim_t >= 1.0:
		_animating = false
		set_process(false)
	queue_redraw()


# ---------------------------------------------------------------------------
# 绘制
# ---------------------------------------------------------------------------

func _draw() -> void:
	_ensure_art()
	_recalc_layout()
	if _bg_sb == null:
		_bg_sb = ThemeBuilder.panel_box(Color("070d17"), ThemeBuilder.BORDER, 16, 0)
	draw_style_box(_bg_sb, Rect2(Vector2.ZERO, size))
	if _state != null:
		_draw_state(_state)
	elif _level != null:
		_draw_level(_level)
	if mode == MODE_EDITOR and interactive and _hover_inside and _hover_cell.x >= 0 and _in_map(_hover_cell):
		_draw_hover()


func _draw_level(lv: LevelData) -> void:
	_draw_ground(lv.width, lv.height, lv.tiles)
	# 目标点
	var target_group_at: Dictionary = {}
	for t in lv.targets:
		var tp: Vector2i = t["pos"]
		var tg: int = int(t["group"])
		target_group_at[tp] = tg
		_draw_target_cell(tp, tg, lv.matching)
	# 箱子
	for b in lv.boxes:
		var pos: Vector2i = b["pos"]
		var g: int = int(b["group"])
		var on: bool = target_group_at.has(pos)
		var sat: bool = on and (not lv.matching or int(target_group_at[pos]) == g)
		_draw_box_rect(_cell_rect(pos), g, sat, lv.matching)
	# 人物
	if lv.player.x >= 0 and lv.player.y >= 0:
		_draw_player_rect(_cell_rect(lv.player))


func _draw_state(st: GameState) -> void:
	_draw_ground(st.width, st.height, st.tiles)
	for i in st.targets.size():
		_draw_target_cell(st.targets[i], st.target_groups[i] if i < st.target_groups.size() else 0, st.matching)
	var ease_t := _smooth(_anim_t)
	for i in st.boxes.size():
		var pos: Vector2i = st.boxes[i]
		var g: int = st.box_groups[i] if i < st.box_groups.size() else 0
		var sat: bool = st.box_satisfied(i)
		if _animating and i == _anim_box_index:
			var fp := _anim_box_from.lerp(_anim_box_to, ease_t)
			var r := Rect2(_origin + fp * _tile, Vector2(_tile, _tile))
			_draw_box_rect(r, g, _is_target_satisfied(st, _anim_box_to, g), st.matching)
		else:
			_draw_box_rect(_cell_rect(pos), g, sat, st.matching)
	# 人物
	if _animating:
		var pp := _anim_player_from.lerp(_anim_player_to, ease_t)
		_draw_player_rect(Rect2(_origin + pp * _tile, Vector2(_tile, _tile)))
	else:
		_draw_player_rect(_cell_rect(st.player))


func _is_target_satisfied(st: GameState, cell: Vector2, group: int) -> bool:
	for i in st.targets.size():
		if Vector2(st.targets[i]) == cell:
			if not st.matching:
				return true
			return i < st.target_groups.size() and st.target_groups[i] == group
	return false


func _smooth(t: float) -> float:
	var c := clampf(t, 0.0, 1.0)
	return c * c * (3.0 - 2.0 * c)


func _draw_ground(w: int, h: int, tiles: PackedByteArray) -> void:
	var show_void := mode == MODE_EDITOR
	for y in h:
		for x in w:
			var idx := y * w + x
			var t: int = tiles[idx] if idx < tiles.size() else LevelData.VOID
			if t == LevelData.VOID:
				if show_void:
					var r := _cell_rect(Vector2i(x, y))
					if _tile >= 9.0:
						draw_rect(r.grow(-1.0), Color(0.42, 0.55, 0.78, 0.10), false, 1.0)
				continue
			var rect := _cell_rect(Vector2i(x, y))
			if t == LevelData.WALL:
				_draw_wall_rect(rect)
			else:
				_draw_floor_rect(rect, (x + y) & 1)
	if mode == MODE_EDITOR and _tile >= 14.0:
		var grid_color := Color(0.05, 0.08, 0.14, 0.16)
		for x in w + 1:
			var px := _origin.x + x * _tile
			draw_line(Vector2(px, _origin.y), Vector2(px, _origin.y + h * _tile), grid_color, 1.0)
		for y in h + 1:
			var py := _origin.y + y * _tile
			draw_line(Vector2(_origin.x, py), Vector2(_origin.x + w * _tile, py), grid_color, 1.0)


func _draw_floor_rect(rect: Rect2, alt: bool) -> void:
	var tex: Texture2D = _tex_floor_alt if alt and _tex_floor_alt != null else _tex_floor
	if tex != null:
		draw_texture_rect(tex, rect, false)
		return
	var col := Color("e8ddc6") if not alt else Color("e1d4ba")
	draw_rect(rect, col)
	if _tile >= 10.0:
		draw_rect(rect.grow(-1.0), Color(1, 1, 1, 0.10), false, 1.0)


func _draw_wall_rect(rect: Rect2) -> void:
	if _tex_wall != null:
		draw_texture_rect(_tex_wall, rect, false)
		return
	draw_rect(rect, Color("2d3f60"))
	var bevel := maxf(1.0, _tile * 0.10)
	draw_rect(Rect2(rect.position, Vector2(rect.size.x, bevel)), Color("40577f"))
	draw_rect(Rect2(rect.position + Vector2(0, rect.size.y - bevel), Vector2(rect.size.x, bevel)), Color("1d2c47"))
	if _tile >= 14.0:
		var mid := rect.position + Vector2(0, rect.size.y * 0.52)
		draw_line(mid, Vector2(rect.end.x, mid.y), Color(0.1, 0.15, 0.25, 0.55), maxf(1.0, _tile * 0.04))
		var brick_x := rect.position.x + (rect.size.x * 0.5 if int(rect.position.x / maxf(1.0, _tile)) % 2 == 0 else rect.size.x * 0.3)
		if brick_x > rect.position.x and brick_x < rect.end.x:
			draw_line(Vector2(brick_x, rect.position.y), Vector2(brick_x, mid.y), Color(0.1, 0.15, 0.25, 0.35), maxf(1.0, _tile * 0.035))


func _draw_target_cell(cell: Vector2i, group: int, matching: bool) -> void:
	var rect := _cell_rect(cell)
	var center := rect.get_center()
	if _tex_target != null:
		draw_texture_rect(_tex_target, rect, false)
	else:
		var radius := _tile * 0.24
		draw_arc(center, radius, 0.0, TAU, 36, Color(ThemeBuilder.TEAL, 0.95), maxf(1.5, _tile * 0.07), true)
		draw_circle(center, radius * 0.42, Color(ThemeBuilder.TEAL, 0.85))
	if matching and show_group_badges and _tile >= 15.0:
		var br := clampf(_tile * 0.16, 5.0, 11.0)
		_draw_group_badge(rect.position + Vector2(br * 1.05, br * 1.05), br, group)


func _draw_box_rect(cell_rect: Rect2, group: int, satisfied: bool, matching: bool) -> void:
	var content_rect := cell_rect
	if _tex_box != null:
		draw_texture_rect(_tex_box, cell_rect, false)
		content_rect = cell_rect.grow(-_tile * 0.07)
	else:
		content_rect = cell_rect.grow(-_tile * 0.055)
		_draw_box_fallback(content_rect)
	if satisfied and _tile >= 10.0:
		draw_rect(content_rect.grow(-1.0), Color(ThemeBuilder.SUCCESS, 0.9), false, maxf(1.5, _tile * 0.055))
	if _tile >= 15.0:
		if matching and show_group_badges:
			var br := clampf(_tile * 0.17, 5.0, 12.0)
			_draw_group_badge(Vector2(cell_rect.end.x - br * 1.55, cell_rect.position.y + br * 1.25), br, group)
		elif satisfied:
			var cr := clampf(_tile * 0.17, 5.0, 12.0)
			_draw_check_badge(Vector2(cell_rect.end.x - cr * 1.55, cell_rect.end.y - cr * 1.35), cr)


func _draw_box_fallback(rect: Rect2) -> void:
	var body := Color("b97a3f")
	var dark := Color("7c4d22")
	var light := Color("d99a5c")
	draw_rect(rect, body)
	var border := maxf(1.0, _tile * 0.045)
	draw_rect(rect.grow(-border * 0.5), dark, false, border)
	var inner := rect.grow(-rect.size.x * 0.17)
	draw_rect(inner, Color("a8682f"))
	draw_rect(inner, dark, false, maxf(1.0, _tile * 0.035))
	draw_line(inner.position + Vector2(border, border), inner.end - Vector2(border, border), light, maxf(1.0, _tile * 0.04))
	draw_line(Vector2(inner.end.x - border, inner.position.y + border), Vector2(inner.position.x + border, inner.end.y - border), light, maxf(1.0, _tile * 0.04))


func _draw_player_rect(rect: Rect2) -> void:
	if _tex_player != null:
		draw_texture_rect(_tex_player, rect, false)
		return
	var r := rect.grow(-_tile * 0.035)
	var c := r.get_center()
	var rad := r.size.x * 0.36
	# 身体
	draw_circle(c + Vector2(0, rad * 0.2), rad * 0.85, Color("2f9e98"))
	# 脸
	draw_circle(c + Vector2(0, -rad * 0.28), rad * 0.62, Color("f3d7b0"))
	# 帽子
	draw_arc(c + Vector2(0, -rad * 0.38), rad * 0.66, PI, TAU, 20, Color("f6b44a"), maxf(2.0, rad * 0.32), true)
	# 眼睛
	draw_circle(c + Vector2(-rad * 0.22, -rad * 0.2), maxf(1.0, rad * 0.08), Color("1b2433"))
	draw_circle(c + Vector2(rad * 0.22, -rad * 0.2), maxf(1.0, rad * 0.08), Color("1b2433"))


func _draw_group_badge(center: Vector2, radius: float, group: int) -> void:
	var col := group_color(group)
	draw_circle(center, radius + maxf(1.0, radius * 0.16), Color(0.04, 0.07, 0.12, 0.9))
	draw_circle(center, radius, col)
	var fs := maxi(8, int(radius * 1.55))
	_draw_centered_text(ThemeBuilder.bold_font(), str(group), center + Vector2(0, radius * 0.05), fs, Color("0b1220"))


func _draw_check_badge(center: Vector2, radius: float) -> void:
	draw_circle(center, radius + maxf(1.0, radius * 0.16), Color(0.04, 0.07, 0.12, 0.9))
	draw_circle(center, radius, ThemeBuilder.SUCCESS)
	var w := maxf(1.5, radius * 0.28)
	var pts := PackedVector2Array([
		center + Vector2(-radius * 0.50, 0.02 * radius),
		center + Vector2(-radius * 0.12, radius * 0.38),
		center + Vector2(radius * 0.52, -radius * 0.34),
	])
	draw_polyline(pts, Color("062116"), w, true)


func _draw_centered_text(font: Font, text: String, center: Vector2, font_size: int, color: Color) -> void:
	var ts := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size)
	var asc := font.get_ascent(font_size)
	var desc := font.get_descent(font_size)
	var pos := Vector2(center.x - ts.x * 0.5, center.y + (asc - desc) * 0.5)
	draw_string(font, pos, text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, color)


func _draw_hover() -> void:
	var rect := _cell_rect(_hover_cell)
	var accent := Color(ThemeBuilder.ACCENT, 0.95)
	var ghost_group := hover_group
	match hover_tool:
		TOOL_FLOOR:
			draw_rect(rect.grow(-1.0), Color("e8ddc6", 0.55))
		TOOL_WALL:
			draw_rect(rect.grow(-1.0), Color("33476b", 0.78))
		TOOL_VOID:
			draw_rect(rect.grow(-1.0), Color("070d17", 0.88))
		TOOL_PLAYER:
			_draw_player_rect(rect)
		TOOL_BOX:
			_draw_box_rect(rect, ghost_group, false, _hover_matching())
		TOOL_TARGET:
			_draw_target_cell(_hover_cell, ghost_group, _hover_matching())
		TOOL_ERASER:
			draw_rect(rect.grow(-1.0), Color(ThemeBuilder.DANGER, 0.22))
			draw_line(rect.position + rect.size * 0.28, rect.end - rect.size * 0.28, Color(ThemeBuilder.DANGER, 0.9), maxf(2.0, _tile * 0.06))
			draw_line(Vector2(rect.end.x - rect.size.x * 0.28, rect.position.y + rect.size.y * 0.28), Vector2(rect.position.x + rect.size.x * 0.28, rect.end.y - rect.size.y * 0.28), Color(ThemeBuilder.DANGER, 0.9), maxf(2.0, _tile * 0.06))
	draw_rect(rect, accent, false, maxf(2.0, minf(3.0, _tile * 0.08)))


func _hover_matching() -> bool:
	if _level != null:
		return _level.matching
	return false


static func group_color(group: int) -> Color:
	if group <= 0:
		return ThemeBuilder.ACCENT
	return GROUP_COLORS[(group - 1) % GROUP_COLORS.size()]
