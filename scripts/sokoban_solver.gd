class_name SokobanSolver
extends RefCounted
## 推箱子可解性检测器（A* + 推动状态压缩）。
##
## 关键优化：
## 1. 以「一次推动」为搜索步，人物在一整片可达区域内自由走动不产生分支；
## 2. 反向 BFS 预计算每个格子到各目标点的最少推动数，作为可采纳且一致的 A* 启发式；
## 3. 静态死角（永远推不到目标）直接剪枝；
## 4. 2×2 死锁（四格被墙/箱子填满且含未满足箱子）动态剪枝；单箱死角由反向推动距离直接判定；
## 5. 按编号分组做「最小费用配对」启发式（小图组用状态压缩 DP，大组用匈牙利算法），
##    非对应模式下所有箱子与目标点一起配对；同一组内箱子等价并按格子排序规范化；
## 6. 大组采用延迟精确启发的 A*：子节点先用可采纳下界入堆，出堆时再用精确配对费用校正，
##    既保证可采纳性又把昂贵的配对计算限制在少量出堆节点上；
## 7. 相同箱子布局 + 人物位置的状态去重，堆实现为数组二叉堆；
## 8. 支持时间限制与外部取消，便于在编辑器中线程运行、编辑后立即作废旧结果。
##
## 该方法对「推动次数」最优；返回的 pushes 为最少推动次数。
## 当 A* 完整耗尽 OPEN 列表仍无解时返回 unsolvable（严格证明）；到达时间/规模上限时返回 timeout。

const STATUS_SOLVABLE := "solvable"
const STATUS_UNSOLVABLE := "unsolvable"
const STATUS_INVALID := "invalid"
const STATUS_TIMEOUT := "timeout"

const DIRS: Array[Vector2i] = [Vector2i(-1, 0), Vector2i(1, 0), Vector2i(0, -1), Vector2i(0, 1)]
const OPP: Array[int] = [1, 0, 3, 2]
const INF := 1 << 28
const MAX_SOLVER_TARGETS := 128
const NODE_LIMIT := 350000
const MAX_SMALL_GROUP := 4          # 组内箱子数不超过该值时，每次直接用状压 DP 求精确配对费用
const HUNGARIAN_BIG := 1 << 20      # 匈牙利算法中代表「不可达」的边权

var _w: int = 0
var _h: int = 0
var _n: int = 0
var _passable: PackedByteArray = PackedByteArray()
var _step: PackedInt32Array = PackedInt32Array()  # n*4，推动方向上的相邻地板格，-1 表示不可走
var _matching: bool = false
var _box_count: int = 0
var _slot_groups: PackedInt32Array = PackedInt32Array()
var _slot_lo: PackedInt32Array = PackedInt32Array()
var _slot_hi: PackedInt32Array = PackedInt32Array()
var _slot_min: Array = []      # 每个槽位对应组的 min_dist 数组引用
var _slot_allowed: Array = []  # 每个槽位对应组的允许目标点标记（0/1）
var _min_dist: Dictionary = {}    # group -> PackedInt32Array
var _allowed: Dictionary = {}     # group -> PackedByteArray
var _target_dist: Array = []      # 每个目标点的反向推动距离
var _target_cells: PackedInt32Array = PackedInt32Array()
var _target_groups_in: PackedInt32Array = PackedInt32Array()
var _group_tis: Dictionary = {}     # group -> Array[int]（该组允许的目标点下标）
var _slot_tis: Array = []           # 每个槽位所属组的允许目标点下标数组
var _slot_big: PackedByteArray = PackedByteArray()  # 组内箱子数 > MAX_SMALL_GROUP 时为 1
var _all_small: bool = true

var _start_ms: int = 0
var _deadline_ms: int = 0
var _cancel: Dictionary = {}
var _expanded: int = 0
var _generated: int = 0
var _timed_out: bool = false
var _timeout_reason: String = ""

# A* 数据
var _heap: Array = []
var _cells_list: Array = []
var _player_list: PackedInt32Array = PackedInt32Array()
var _parent_list: PackedInt32Array = PackedInt32Array()
var _g_list: PackedInt32Array = PackedInt32Array()
var _h_list: PackedInt32Array = PackedInt32Array()
var _node_exact: PackedByteArray = PackedByteArray()   # 该节点的 h 是否为精确配对费用
var _sum_min_list: PackedInt32Array = PackedInt32Array()  # 每个节点「各箱最近目标距离之和」下界
var _from_list: PackedInt32Array = PackedInt32Array()
var _dir_list: PackedInt32Array = PackedInt32Array()
var _slot_list: PackedInt32Array = PackedInt32Array()
var _best_g: Dictionary = {}
var _closed: Dictionary = {}

# 每轮搜索复用的临时缓冲
var _box_at: PackedInt32Array = PackedInt32Array()
var _seen: PackedInt32Array = PackedInt32Array()
var _queue: PackedInt32Array = PackedInt32Array()
var _stamp: int = 0


func solve(level: LevelData, time_limit_ms: int = 6000, cancel: Dictionary = {}) -> Dictionary:
	_start_ms = Time.get_ticks_msec()
	_deadline_ms = _start_ms + maxi(1, time_limit_ms) if time_limit_ms > 0 else _start_ms + 30000
	_cancel = cancel
	_expanded = 0
	_generated = 0
	_timed_out = false
	_timeout_reason = ""

	if level == null:
		return _result_invalid(["没有可检测的关卡"], 0)
	var errors := level.validate()
	if not errors.is_empty():
		return _result_invalid(Array(errors), 0)
	if level.targets.size() > MAX_SOLVER_TARGETS:
		return _result_timeout("箱子/目标点数量为 %d，超过单次自动检测的规模上限（%d）" % [level.targets.size(), MAX_SOLVER_TARGETS])

	_matching = level.matching
	if not _init_geometry(level):
		return _result_invalid(["地图数据异常，无法检测"], 0)

	# 初始箱子按 (编号, 格子) 规范排序；同编号箱子完全等价。
	var entries: Array = []
	for i in level.boxes.size():
		var p: Vector2i = level.boxes[i]["pos"]
		var g := int(level.boxes[i]["group"]) if _matching else 0
		entries.append([g, p.y * _w + p.x])
	entries.sort_custom(func(a, b):
		if a[0] != b[0]:
			return a[0] < b[0]
		return a[1] < b[1]
	)
	_box_count = entries.size()
	_slot_groups.resize(_box_count)
	_slot_lo.resize(_box_count)
	_slot_hi.resize(_box_count)
	for s in _box_count:
		_slot_groups[s] = int(entries[s][0])
	_build_slot_ranges()

	# 每个组的反向推动距离与允许目标点
	if not _build_group_tables(level):
		return _result_timeout("自动检测初始化超时或内存不足")

	_slot_min.clear()
	_slot_allowed.clear()
	for s in _box_count:
		_slot_min.append(_min_dist[_slot_groups[s]])
		_slot_allowed.append(_allowed[_slot_groups[s]])

	var init_cells := PackedInt32Array()
	init_cells.resize(_box_count)
	for s in _box_count:
		init_cells[s] = int(entries[s][1])
	var player_cell: int = level.player.y * _w + level.player.x

	# 初始启发式
	var init_sum_min := 0
	for s in _box_count:
		var d: int = (_slot_min[s] as PackedInt32Array)[init_cells[s]]
		if d >= INF:
			var msg := "无解：有箱子处于死角，永远无法推到目标点"
			if _matching:
				msg = "无解：编号 %d 有箱子无法到达同编号的目标点" % _slot_groups[s]
			return _result_unsolvable(msg, init_cells, player_cell)
		init_sum_min += d
	var h0 := _heuristic_exact(init_cells)
	if h0 >= INF:
		return _result_unsolvable("无解：箱子与目标点无法一一对应地到达（多个箱子只能争抢同一个目标点）", init_cells, player_cell)
	if h0 == 0:
		# 每个箱子都已位于允许的目标点，且数量一一对应，已经完成。
		return _result_solvable(0, [], h0, 0)
	if _initial_deadlock(init_cells):
		return _result_unsolvable("无解：初始布局已存在无法解开的死锁（箱子被卡死）", init_cells, player_cell)

	if _cancelled() or _is_timed_out():
		return _result_timeout("检测已取消" if _cancelled() else "检测超时")

	# 初始化 A*
	_heap.clear()
	_cells_list.clear()
	_player_list = PackedInt32Array()
	_parent_list = PackedInt32Array()
	_g_list = PackedInt32Array()
	_h_list = PackedInt32Array()
	_node_exact = PackedByteArray()
	_sum_min_list = PackedInt32Array()
	_from_list = PackedInt32Array()
	_dir_list = PackedInt32Array()
	_slot_list = PackedInt32Array()
	_best_g.clear()
	_closed.clear()
	_box_at.resize(_n)
	_box_at.fill(-1)
	_seen.resize(_n)
	_seen.fill(0)
	_queue.resize(_n)
	_stamp = 0

	_add_node(init_cells, player_cell, -1, 0, h0, 0, 0, 0, true, init_sum_min)
	var root_key := init_cells.duplicate()
	root_key.append(player_cell)
	_best_g[root_key] = 0
	_heap_push(h0, h0, 0)

	while not _heap.is_empty():
		if (_expanded & 255) == 0:
			if _cancelled():
				return _result_timeout("检测已取消")
			if _is_timed_out():
				return _result_timeout("在时间上限内无法判定是否有解（状态空间较大）")
			if _cells_list.size() >= NODE_LIMIT:
				return _result_timeout("搜索状态数达到上限（%d），在限定规模内无法判定是否有解" % NODE_LIMIT)
		var entry: Array = _heap_pop()
		var node_id: int = int(entry[2])
		var popped_f: int = int(entry[0])
		var g: int = _g_list[node_id]
		var cells: PackedInt32Array = _cells_list[node_id]
		var player_c: int = _player_list[node_id]
		var key := cells.duplicate()
		key.append(player_c)
		if _closed.has(key):
			continue
		if g > int(_best_g.get(key, INF)):
			continue
		# 延迟精确启发：大组子节点先以可采纳下界入堆，出堆时再计算精确配对费用。
		if _node_exact[node_id] == 0:
			var hx := _heuristic_exact(cells)
			if hx >= INF:
				_closed[key] = true
				continue
			_node_exact[node_id] = 1
			_h_list[node_id] = hx
			if g + hx > popped_f:
				_heap_push(g + hx, hx, node_id)
				continue
		_closed[key] = true
		_expanded += 1

		# 目标在出堆时判定，保证第一次到达即为最少推动次数。
		if _h_list[node_id] == 0:
			var sol := _build_solution(node_id)
			return _result_solvable(g, sol, h0, g)

		# 计算人物可达区域（忽略箱子）。
		_stamp += 1
		if _stamp >= 0x3FFFFFF0:
			_seen.fill(0)
			_stamp = 1
		var stamp_now := _stamp
		var node_h: int = _h_list[node_id]
		var node_sum: int = _sum_min_list[node_id]
		for s in _box_count:
			_box_at[cells[s]] = s
		var head := 0
		var tail := 1
		_queue[0] = player_c
		_seen[player_c] = stamp_now
		while head < tail:
			var c: int = _queue[head]
			head += 1
			var base: int = c << 2
			for d in 4:
				var nb: int = _step[base + d]
				if nb >= 0 and _seen[nb] != stamp_now and _box_at[nb] < 0:
					_seen[nb] = stamp_now
					_queue[tail] = nb
					tail += 1

		# 枚举所有可推动作
		for s in _box_count:
			var c: int = cells[s]
			var base_c: int = c << 2
			var min_arr: PackedInt32Array = _slot_min[s]
			var allow_arr: PackedByteArray = _slot_allowed[s]
			for d in 4:
				var dest: int = _step[base_c + d]
				if dest < 0:
					continue
				if _box_at[dest] >= 0:
					continue
				if min_arr[dest] >= INF:
					continue  # 静态死角
				var stand: int = _step[base_c + OPP[d]]
				if stand < 0 or _box_at[stand] >= 0 or _seen[stand] != stamp_now:
					continue

				# 生成子状态（同组内保持按格子升序，保证等价状态唯一）
				var child_cells := cells.duplicate()
				child_cells[s] = dest
				_sort_slot_block(child_cells, s)
				var new_player: int = c
				var new_g: int = g + 1
				var child_sum: int = node_sum - min_arr[c] + min_arr[dest]
				# 可采纳下界：各箱最近目标距离之和；同时移动一个箱子使精确配对费用最多下降 1。
				var new_h: int = maxi(child_sum, node_h - 1)
				var child_exact := false

				if new_h > 0:
					# 2×2 死锁：只可能出现在包含新箱子位置 dest 的四个方块中
					if _has_2x2_deadlock(s, c, dest, allow_arr):
						continue

				if _all_small:
					new_h = _heuristic_exact(child_cells)
					if new_h >= INF:
						continue
					child_exact = true

				var child_key := child_cells.duplicate()
				child_key.append(new_player)
				if _closed.has(child_key):
					continue
				var prev_g: int = int(_best_g.get(child_key, INF))
				if new_g >= prev_g:
					continue
				_best_g[child_key] = new_g
				_generated += 1
				if _cells_list.size() >= NODE_LIMIT:
					for s2 in _box_count:
						_box_at[cells[s2]] = -1
					return _result_timeout("搜索状态数达到上限（%d），在限定规模内无法判定是否有解" % NODE_LIMIT)
				var child_id := _add_node(child_cells, new_player, node_id, new_g, new_h, c, d, s, child_exact, child_sum)
				_heap_push(new_g + new_h, new_h, child_id)

		for s in _box_count:
			_box_at[cells[s]] = -1

	if _cancelled():
		return _result_timeout("检测已取消")
	if _is_timed_out():
		return _result_timeout("在时间上限内无法判定是否有解（状态空间较大）")
	return _result_unsolvable("无解：已穷举所有可能的推动状态，没有任何走法能完成目标", init_cells, player_cell)


# ---------------------------------------------------------------------------
# 初始化
# ---------------------------------------------------------------------------

func _init_geometry(level: LevelData) -> bool:
	_w = level.width
	_h = level.height
	_n = _w * _h
	_passable.resize(_n)
	_passable.fill(0)
	for y in _h:
		var row := y * _w
		for x in _w:
			if level.tiles[row + x] == LevelData.FLOOR:
				_passable[row + x] = 1
	_step.resize(_n * 4)
	_step.fill(-1)
	var dx: Array[int] = [-1, 1, 0, 0]
	var dy: Array[int] = [0, 0, -1, 1]
	for y in _h:
		for x in _w:
			var c := y * _w + x
			if _passable[c] == 0:
				continue
			for d in 4:
				var nx := x + dx[d]
				var ny := y + dy[d]
				if nx >= 0 and ny >= 0 and nx < _w and ny < _h:
					var nc := ny * _w + nx
					if _passable[nc] == 1:
						_step[c * 4 + d] = nc
	_target_cells.resize(level.targets.size())
	_target_groups_in.resize(level.targets.size())
	for i in level.targets.size():
		var p: Vector2i = level.targets[i]["pos"]
		_target_cells[i] = p.y * _w + p.x
		_target_groups_in[i] = int(level.targets[i]["group"])
	return true


func _build_slot_ranges() -> void:
	var s := 0
	while s < _box_count:
		var g := _slot_groups[s]
		var e := s + 1
		while e < _box_count and _slot_groups[e] == g:
			e += 1
		for k in range(s, e):
			_slot_lo[k] = s
			_slot_hi[k] = e
		s = e


func _build_group_tables(level: LevelData) -> bool:
	var t_count := level.targets.size()
	_target_dist.clear()
	_target_dist.resize(t_count)
	for ti in t_count:
		var darr := _reverse_push_dist(_target_cells[ti])
		_target_dist[ti] = darr
		if _is_timed_out() or _cancelled():
			return false

	_group_tis.clear()
	if _matching:
		for ti in t_count:
			var tg := _target_groups_in[ti]
			if not _group_tis.has(tg):
				_group_tis[tg] = []
			_group_tis[tg].append(ti)
	else:
		var all_idx: Array = []
		for ti in t_count:
			all_idx.append(ti)
		_group_tis[0] = all_idx

	_min_dist.clear()
	_allowed.clear()
	for s in _box_count:
		var g := _slot_groups[s]
		if _min_dist.has(g):
			continue
		var md := PackedInt32Array()
		md.resize(_n)
		md.fill(INF)
		var al := PackedByteArray()
		al.resize(_n)
		al.fill(0)
		var idxs: Array = _group_tis[g]
		for ti in idxs:
			al[_target_cells[ti]] = 1
			var darr: PackedInt32Array = _target_dist[ti]
			for c in _n:
				var dv := darr[c]
				if dv < md[c]:
					md[c] = dv
		_min_dist[g] = md
		_allowed[g] = al
	_slot_tis.clear()
	_slot_big.resize(_box_count)
	_all_small = true
	for s in _box_count:
		_slot_tis.append(_group_tis[_slot_groups[s]])
		if _slot_hi[s] - _slot_lo[s] > MAX_SMALL_GROUP:
			_slot_big[s] = 1
			_all_small = false
		else:
			_slot_big[s] = 0
	return true


func _reverse_push_dist(target_cell: int) -> PackedInt32Array:
	## 反向 BFS：dist[c] = 箱子从 c 推到目标点所需的最少推动次数（忽略其他箱子与人物绕路）。
	## 若箱子在 c、朝 d 推动会到达 c+d，则反向从 c+d 走到 c 的条件是
	## 玩家可站在 c-d（即目标格沿反方向再退一格）。
	var dist := PackedInt32Array()
	dist.resize(_n)
	dist.fill(INF)
	var queue := PackedInt32Array()
	queue.resize(_n)
	var head := 0
	var tail := 1
	dist[target_cell] = 0
	queue[0] = target_cell
	while head < tail:
		var c: int = queue[head]
		head += 1
		var nd: int = dist[c] + 1
		var base: int = c << 2
		for d in 4:
			var od: int = OPP[d]
			var pred: int = _step[base + od]
			if pred < 0:
				continue
			var stand: int = _step[(pred << 2) + od]
			if stand < 0:
				continue
			if dist[pred] > nd:
				dist[pred] = nd
				queue[tail] = pred
				tail += 1
	return dist


# ---------------------------------------------------------------------------
# 死锁检测（初始与增量）
# ---------------------------------------------------------------------------

func _initial_deadlock(init_cells: PackedInt32Array) -> bool:
	# 用临时 box_at 记录初始箱子（此时 A* 缓冲尚未分配，先确保尺寸正确）
	if _box_at.size() != _n:
		_box_at.resize(_n)
	_box_at.fill(-1)
	for s in _box_count:
		_box_at[init_cells[s]] = s
	# 2×2 死锁
	var dx: Array[int] = [-1, 0, -1, 0]
	var dy: Array[int] = [-1, -1, 0, 0]
	for y in _h:
		for x in _w:
			var full := true
			var unsat := false
			for k in 4:
				var bx: int = x + dx[k]
				var by: int = y + dy[k]
				if bx < 0 or by < 0 or bx >= _w or by >= _h:
					full = false
					break
				var cell := by * _w + bx
				if _passable[cell] == 0:
					continue
				var bs: int = _box_at[cell]
				if bs < 0:
					full = false
					break
				if (_slot_allowed[bs] as PackedByteArray)[cell] == 0:
					unsat = true
			if full and unsat:
				for s2 in _box_count:
					_box_at[init_cells[s2]] = -1
				return true
	for s in _box_count:
		_box_at[init_cells[s]] = -1
	return false


func _occ_new(cell: int, old_cell: int, dest: int) -> bool:
	## 在「箱子从 old_cell 推到 dest」之后，cell 是否被箱子占据。
	if cell == dest:
		return true
	if cell == old_cell:
		return false
	return _box_at[cell] >= 0


func _has_2x2_deadlock(moved_slot: int, old_cell: int, dest: int, moved_allow: PackedByteArray) -> bool:
	var dx := dest % _w
	var dy := dest / _w
	var offs: Array = [[-1, -1], [0, -1], [-1, 0], [0, 0]]
	for off in offs:
		var x0: int = dx + int(off[0])
		var y0: int = dy + int(off[1])
		if x0 < 0 or y0 < 0 or x0 + 1 >= _w or y0 + 1 >= _h:
			continue
		var full := true
		var unsat := false
		for k in 4:
			var bx: int = x0 + (k & 1)
			var by: int = y0 + (k >> 1)
			var cell: int = by * _w + bx
			if _passable[cell] == 0:
				continue
			if not _occ_new(cell, old_cell, dest):
				full = false
				break
			if cell == dest:
				if moved_allow[dest] == 0:
					unsat = true
			else:
				var bs: int = _box_at[cell]
				if bs >= 0 and (_slot_allowed[bs] as PackedByteArray)[cell] == 0:
					unsat = true
		if full and unsat:
			return true
	return false


# ---------------------------------------------------------------------------
# 状态与堆
# ---------------------------------------------------------------------------

func _add_node(cells: PackedInt32Array, player_c: int, parent: int, g: int, h: int, from_cell: int, dir: int, slot: int, exact: bool = true, sum_min: int = 0) -> int:
	var id := _cells_list.size()
	_cells_list.append(cells)
	_player_list.append(player_c)
	_parent_list.append(parent)
	_g_list.append(g)
	_h_list.append(h)
	_node_exact.append(1 if exact else 0)
	_sum_min_list.append(sum_min)
	_from_list.append(from_cell)
	_dir_list.append(dir)
	_slot_list.append(slot)
	return id


# ---------------------------------------------------------------------------
# 配对启发式
# ---------------------------------------------------------------------------

func _heuristic_exact(cells: PackedInt32Array) -> int:
	## 精确最小配对费用：同组箱子与同组目标一一配对，取推动距离之和的最小值。
	## 不可达时返回 INF。它比「各箱取最近目标」更强，可大幅减少 A* 展开节点。
	var total := 0
	var s := 0
	while s < _box_count:
		var hi: int = _slot_hi[s]
		var k: int = hi - s
		var cost: int
		if k <= MAX_SMALL_GROUP:
			cost = _match_small(cells, s, k, _slot_tis[s])
		else:
			cost = _match_hungarian(cells, s, k, _slot_tis[s])
		if cost >= INF:
			return INF
		total += cost
		if total >= INF:
			return INF
		s = hi
	return total


func _match_small(cells: PackedInt32Array, lo: int, k: int, tis: Array) -> int:
	## 组内 k ≤ 4 个箱子：状压 DP 求最小配对费用，O(k·2^k)。
	var tds: Array = []
	tds.resize(k)
	for j in k:
		tds[j] = _target_dist[tis[j]]
	var size := 1 << k
	var dp := PackedInt32Array()
	dp.resize(size)
	dp.fill(INF)
	dp[0] = 0
	for mask in size:
		var base: int = dp[mask]
		if base >= INF:
			continue
		var i := 0
		var m := mask
		while m > 0:
			i += 1
			m &= m - 1
		if i >= k:
			continue
		var cell: int = cells[lo + i]
		var bit := 1
		for j in k:
			if (mask & bit) == 0:
				var d: int = (tds[j] as PackedInt32Array)[cell]
				if d < INF:
					var nm := mask | bit
					var val := base + d
					if val < dp[nm]:
						dp[nm] = val
			bit <<= 1
	return dp[size - 1]


func _match_hungarian(cells: PackedInt32Array, lo: int, k: int, tis: Array) -> int:
	## 组内箱子较多时用匈牙利算法求最小费用完美匹配，O(k^3)。
	var col_ok := PackedByteArray()
	col_ok.resize(k)
	col_ok.fill(0)
	var costs: Array = []
	for i in k:
		var row := PackedInt32Array()
		row.resize(k)
		var cell: int = cells[lo + i]
		var any := false
		for j in k:
			var d: int = (_target_dist[tis[j]] as PackedInt32Array)[cell]
			if d >= INF:
				row[j] = HUNGARIAN_BIG
			else:
				row[j] = d
				any = true
				col_ok[j] = 1
		if not any:
			return INF
		costs.append(row)
	for j in k:
		if col_ok[j] == 0:
			return INF
	var u := PackedInt64Array()
	u.resize(k + 1)
	u.fill(0)
	var v := PackedInt64Array()
	v.resize(k + 1)
	v.fill(0)
	var p := PackedInt32Array()
	p.resize(k + 1)
	p.fill(0)
	var way := PackedInt32Array()
	way.resize(k + 1)
	way.fill(0)
	for i in range(1, k + 1):
		p[0] = i
		var j0 := 0
		var minv := PackedInt64Array()
		minv.resize(k + 1)
		minv.fill(HUNGARIAN_BIG)
		var used := PackedByteArray()
		used.resize(k + 1)
		used.fill(0)
		while true:
			used[j0] = 1
			var i0: int = p[j0]
			var delta: int = HUNGARIAN_BIG
			var j1 := 0
			var row: PackedInt32Array = costs[i0 - 1]
			for j in range(1, k + 1):
				if used[j] == 0:
					var cur: int = row[j - 1] - u[i0] - v[j]
					if cur < minv[j]:
						minv[j] = cur
						way[j] = j0
					if minv[j] < delta:
						delta = minv[j]
						j1 = j
			for j in range(0, k + 1):
				if used[j] == 1:
					u[p[j]] += delta
					v[j] -= delta
				else:
					minv[j] -= delta
			j0 = j1
			if p[j0] == 0:
				break
		while true:
			var j1b: int = way[j0]
			p[j0] = p[j1b]
			j0 = j1b
			if j0 == 0:
				break
	var res: int = -v[0]
	if res >= HUNGARIAN_BIG:
		return INF
	return res


func _sort_slot_block(cells: PackedInt32Array, slot: int) -> void:
	var lo: int = _slot_lo[slot]
	var hi: int = _slot_hi[slot]
	if hi - lo <= 1:
		return
	for k in range(lo + 1, hi):
		var v: int = cells[k]
		var j: int = k - 1
		while j >= lo and cells[j] > v:
			cells[j + 1] = cells[j]
			j -= 1
		cells[j + 1] = v


func _heap_less(a: Array, b: Array) -> bool:
	if a[0] != b[0]:
		return int(a[0]) < int(b[0])
	if a[1] != b[1]:
		return int(a[1]) < int(b[1])
	return int(a[2]) < int(b[2])


func _heap_push(f: int, h: int, id: int) -> void:
	_heap.append([f, h, id])
	var i: int = _heap.size() - 1
	while i > 0:
		var p: int = (i - 1) >> 1
		if _heap_less(_heap[i], _heap[p]):
			var tmp: Variant = _heap[i]
			_heap[i] = _heap[p]
			_heap[p] = tmp
			i = p
		else:
			break


func _heap_pop() -> Array:
	var top: Array = _heap[0]
	var last: Array = _heap.pop_back()
	if not _heap.is_empty():
		_heap[0] = last
		var i := 0
		var size := _heap.size()
		while true:
			var l := (i << 1) + 1
			if l >= size:
				break
			var r := l + 1
			var m := l
			if r < size and _heap_less(_heap[r], _heap[l]):
				m = r
			if _heap_less(_heap[m], _heap[i]):
				var tmp: Variant = _heap[i]
				_heap[i] = _heap[m]
				_heap[m] = tmp
				i = m
			else:
				break
	return top


func _build_solution(goal_id: int) -> Array:
	var pushes_rev: Array = []
	var cur := goal_id
	while cur > 0:
		var from_cell: int = _from_list[cur]
		var d: int = _dir_list[cur]
		var slot: int = _slot_list[cur]
		pushes_rev.append({
			"from": Vector2i(from_cell % _w, from_cell / _w),
			"dir": DIRS[d],
			"group": _slot_groups[slot],
		})
		cur = _parent_list[cur]
	pushes_rev.reverse()
	return pushes_rev


# ---------------------------------------------------------------------------
# 结果与计时
# ---------------------------------------------------------------------------

func _cancelled() -> bool:
	return not _cancel.is_empty() and bool(_cancel.get("cancel", false))


func _is_timed_out() -> bool:
	if Time.get_ticks_msec() > _deadline_ms:
		_timed_out = true
		return true
	return false


func _base_result(status: String, reason: String) -> Dictionary:
	return {
		"status": status,
		"reason": reason,
		"elapsed_ms": Time.get_ticks_msec() - _start_ms,
		"expanded": _expanded,
		"generated": _generated,
		"pushes": 0,
		"solution": [],
		"initial_heuristic": 0,
	}


func _result_invalid(errors: Array, _unused: int) -> Dictionary:
	var res := _base_result(STATUS_INVALID, str(errors[0]) if not errors.is_empty() else "配置不完整")
	res["errors"] = errors
	return res


func _result_unsolvable(reason: String, _cells: PackedInt32Array, _player_c: int) -> Dictionary:
	return _base_result(STATUS_UNSOLVABLE, reason)


func _result_timeout(reason: String) -> Dictionary:
	return _base_result(STATUS_TIMEOUT, reason)


func _result_solvable(pushes: int, solution: Array, initial_h: int, _optimal: int) -> Dictionary:
	var res := _base_result(STATUS_SOLVABLE, "")
	res["pushes"] = pushes
	res["solution"] = solution
	res["initial_heuristic"] = initial_h
	return res
