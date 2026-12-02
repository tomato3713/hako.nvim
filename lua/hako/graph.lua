local float = require('hako.float')
local registry = require('hako.registry')
local status = require('hako.status')

local M = {}

local marks = { loaded = '●', lazy = '○', error = '×' }

local box_str = function(name)
	return '[ ' .. name .. ' ]'
end

local box_center = function(name)
	return math.floor(#box_str(name) / 2)
end

--- X の読み込みの次に読まれるもの (X が依存しているもの + X に合わせて読まれる
--- lazy.source の対象)。グラフではこの方向を下向きの矢印にする
---@param name string
---@return string[]
local outgoing_of = function(name)
	local p = registry.get(name)
	if not p then
		return {}
	end
	local set = {}
	for _, d in ipairs(p.depends) do
		if d ~= name then
			set[d] = true
		end
	end
	if p.lazy then
		for _, s in ipairs(p.lazy.source) do
			if s ~= name then
				set[s] = true
			end
		end
	end
	local names = vim.tbl_keys(set)
	table.sort(names)
	return names
end

--- X を読み込むきっかけにするプラグイン (X を lazy.source に持つもの)
---@param name string
---@return string[]
local incoming_of = function(name)
	local names = {}
	for _, p in ipairs(registry.list) do
		if p.lazy and vim.list_contains(p.lazy.source, name) then
			table.insert(names, p.name)
		end
	end
	table.sort(names)
	return names
end

--- 循環があるか (依存グラフを色分け DFS で調べる)
local has_cycle = function()
	local state = {}
	local visit
	visit = function(name)
		if state[name] == 'gray' then
			return true -- 自分の祖先に戻る = 循環
		end
		if state[name] == 'black' then
			return false
		end
		state[name] = 'gray'
		for _, kid in ipairs(outgoing_of(name)) do
			if registry.get(kid) and visit(kid) then
				return true
			end
		end
		state[name] = 'black'
		return false
	end
	for _, p in ipairs(registry.list) do
		if visit(p.name) then
			return true
		end
	end
	return false
end

--- 読み込み順 (依存が上) に並べる。循環は DFS で壊す
---@param names string[]
---@return string[]
local topo_sort = function(names)
	local order = {}
	local state = {}
	local visit
	visit = function(name)
		if state[name] then
			return
		end
		state[name] = 'in'
		for _, d in ipairs(outgoing_of(name)) do
			if registry.get(d) then
				visit(d)
			end
		end
		state[name] = 'done'
		table.insert(order, name)
	end
	for _, name in ipairs(names) do
		visit(name)
	end
	return order
end

---@param p table
---@return string
local line_mark = function(p)
	return marks[p.broken and 'error' or status.state(p)]
end

--- キャンバス (セルの集合) への描画ユーティリティ
local new_canvas = function()
	return { cells = {}, rows = 0, cols = 0 }
end
local cput = function(canvas, y, x, ch)
	canvas.cells[y] = canvas.cells[y] or {}
	canvas.cells[y][x] = ch
	canvas.rows = math.max(canvas.rows, y)
	canvas.cols = math.max(canvas.cols, x + 1)
end
local cget = function(canvas, y, x)
	return canvas.cells[y] and canvas.cells[y][x] or nil
end
local cdraw = function(canvas, y, x, ch)
	-- 空きセルだけ塗る (既存の矢頭や罫線を壊さない)
	if cget(canvas, y, x) == nil then
		cput(canvas, y, x, ch)
	end
end

--- 1 成分のグラフをキャンバスに描く。
--- 箱は [ 名前 ]、依存の矢印は右レール経由でターゲットの箱の真上へ ↓
---@param canvas table
---@param x_off integer
---@param y_off integer
---@param names string[] 成分のノード名
---@return integer 成分の幅 (表示列数)
local render_component = function(canvas, x_off, y_off, names)
	local order = topo_sort(names)

	-- 行割り当て: 1 ノード = 箱行 + 矢頭/レール行
	local y = {}
	local yy = 1
	for _, name in ipairs(order) do
		y[name] = yy
		yy = yy + 2
	end

	-- レール: ソースごとに 1 本。列はスパン内の箱の右端 + 2、
	-- 重なるレールとは離す (入れ子のレールは右へ積み重なる)
	local rails = {}
	local max_right = 0
	for _, name in ipairs(order) do
		local targets = {}
		for _, d in ipairs(outgoing_of(name)) do
			if y[d] then
				table.insert(targets, { name = d, row = y[d] })
			end
		end
		table.sort(targets, function(a, b)
			return a.row < b.row
		end)
		if #targets > 0 then
			local span_top = y[name]
			local span_bottom = y[name]
			for _, t in ipairs(targets) do
				span_top = math.min(span_top, t.row)
				span_bottom = math.max(span_bottom, t.row)
			end
			local clearance = 0
			for r = span_top, span_bottom do
				for _, nm in ipairs(order) do
					if y[nm] == r then
						clearance = math.max(clearance, #box_str(nm) + 2)
					end
				end
			end
			local col = math.max(clearance, max_right + 2)
			max_right = math.max(max_right, col)
			for i, t in ipairs(targets) do
				t.branch = (i == #targets) and '┘' or '┤'
			end
			table.insert(rails, { col = col, from = name, from_row = y[name], targets = targets })
		end
	end

	local put = function(r, c, ch)
		cput(canvas, y_off + r, x_off + c, ch)
	end
	local get = function(r, c)
		return cget(canvas, y_off + r, x_off + c)
	end
	local draw = function(r, c, ch)
		-- 空きセルだけ塗る (既存の矢頭や罫線を壊さない)
		if get(r, c) == nil then
			put(r, c, ch)
		end
	end

	for _, name in ipairs(order) do
		local box = box_str(name)
		for i = 1, #box do
			put(y[name], i - 1, box:sub(i, i))
		end
	end

	-- レール (構造) と矢頭。矢頭 (↓ / ←) は意味の中核なので最後に強制描画する
	for _, r in ipairs(rails) do
		local col = r.col
		local from_row = r.from_row
		-- ソース行: 箱から右へ出る
		for c = #box_str(r.from), col - 1 do
			draw(from_row, c, '─')
		end
		for _, t in ipairs(r.targets) do
			if t.row > from_row then
				-- 下向き: 縦線を下へ
				for rr = from_row + 1, t.row - 1 do
					draw(rr, col, '│')
				end
				-- ターゲット行: rail から左へ ─、箱の真上へ ↓
				draw(t.row - 1, col, t.branch)
				for c2 = box_center(t.name) + 1, col - 1 do
					draw(t.row - 1, c2, '─')
				end
			elseif t.row < from_row then
				-- 上向き (循環): 縦線を上へ、target の箱の右側から ←
				for rr = t.row + 1, from_row - 1 do
					draw(rr, col, '│')
				end
				draw(t.row, col, '┐')
				for c2 = #box_str(t.name) + 1, col - 1 do
					draw(t.row, c2, '─')
				end
			end
		end
	end
	for _, r in ipairs(rails) do
		for _, t in ipairs(r.targets) do
			if t.row > r.from_row then
				put(t.row - 1, box_center(t.name), '↓')
			elseif t.row < r.from_row then
				put(t.row, #box_str(t.name), '←')
			end
		end
	end

	return max_right + 1
end

--- 連結成分に分解する (辺の向きは問わない)
---@return string[][] name の配列ごと
local components = function()
	local visited = {}
	local comps = {}
	for _, p in ipairs(registry.list) do
		if not visited[p.name] then
			local comp = {}
			local queue = { p.name }
			visited[p.name] = true
			while #queue > 0 do
				local n = table.remove(queue)
				table.insert(comp, n)
				for _, d in ipairs(outgoing_of(n)) do
					if registry.get(d) and not visited[d] then
						visited[d] = true
						table.insert(queue, d)
					end
				end
				for _, w in ipairs(incoming_of(n)) do
					if registry.get(w) and not visited[w] then
						visited[w] = true
						table.insert(queue, w)
					end
				end
				for _, q in ipairs(registry.list) do
					if not visited[q.name] and vim.list_contains(q.depends, n) then
						visited[q.name] = true
						table.insert(queue, q.name)
					end
				end
			end
			table.insert(comps, comp)
		end
	end
	return comps
end

--- focus のクラスタ (自分 + 依存 + 被依存を辿った集合) を集める
---@param focus string
---@return string[]
local cluster_of = function(focus)
	local set = { [focus] = true }
	local queue = { focus }
	while #queue > 0 do
		local name = table.remove(queue)
		for _, d in ipairs(outgoing_of(name)) do
			if registry.get(d) and not set[d] then
				set[d] = true
				table.insert(queue, d)
			end
		end
		for _, w in ipairs(incoming_of(name)) do
			if registry.get(w) and not set[w] then
				set[w] = true
				table.insert(queue, w)
			end
		end
		-- depends 経由の被依存も辿る
		for _, p in ipairs(registry.list) do
			if not set[p.name] and vim.list_contains(p.depends, name) then
				set[p.name] = true
				table.insert(queue, p.name)
			end
		end
	end
	return vim.tbl_keys(set)
end

--- 依存関係のグラフを行の配列で返す。focus を渡すとそのクラスタだけ描く
---@param focus? string
---@return string[]
--- 依存関係のグラフを行の配列で返す。focus を渡すとそのクラスタだけ描く
---@param focus? string
---@return string[]
M.lines = function(focus)
	local edges = 0
	for _, p in ipairs(registry.list) do
		edges = edges + #outgoing_of(p.name)
	end
	local lines = { (' hako: %d plugins / %d edges / 循環: %s'):format(#registry.list, edges, has_cycle() and 'あり' or 'なし'), '' }

	local canvas = new_canvas()
	local y_off = #lines + 1
	local target_w = math.max(80, math.floor(vim.o.columns * 0.9) - 4)

	if focus then
		render_component(canvas, 0, y_off, cluster_of(focus))
	else
		-- 連結成分ごとに描き、幅の許す限り横に並べる (1 画面に収めるため)。
		-- 単独ノードの成分も箱として詰めて描く
		local comps = components()
		local widths = {}
		for i, comp in ipairs(comps) do
			local w = 0
			for _, name in ipairs(comp) do
				w = math.max(w, #box_str(name) + 2)
			end
			widths[i] = w
		end
		local bands = {}
		for i, comp in ipairs(comps) do
			local band = nil
			for _, b in ipairs(bands) do
				if b.width + widths[i] + 2 <= target_w then
					band = b
					break
				end
			end
			if not band then
				band = { width = 0, items = {} }
				table.insert(bands, band)
			end
			table.insert(band.items, { names = comp, x = band.width, w = widths[i] })
			band.width = band.width + widths[i] + 2
		end
		for _, band in ipairs(bands) do
			local band_h = 0
			for _, item in ipairs(band.items) do
				render_component(canvas, item.x, y_off, item.names)
				band_h = math.max(band_h, #item.names * 2 - 1)
			end
			y_off = y_off + band_h + 1
		end
	end

	-- キャンバス → 行
	for r = 1, canvas.rows do
		local line = {}
		for c = 0, canvas.cols - 1 do
			line[c + 1] = canvas.cells[r] and canvas.cells[r][c] or ' '
		end
		table.insert(lines, (table.concat(line):gsub('%s+$', '')))
	end
	return lines
end
return M

--- 依存関係のグラフを浮動ウィンドウで開く
---@param focus? string
M.open = function(focus)
	float.open(M.lines(focus), ' hako graph ')
end

return M
