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

--- 1 成分のグラフを 2D キャンバス (箱 + 配線された矢印) に描く
---@param names string[] 成分のノード名
---@return { lines: string[], width: integer, height: integer }
local render_component = function(names)
	local order = topo_sort(names)

	-- 行割り当て: 1 ノード = 箱行 + 矢頭/レール行
	local y = {}
	local row = 1
	for _, name in ipairs(order) do
		y[name] = row
		row = row + 2
	end

	-- レール: ソースごとに 1 本。列はスパン内の箱の右端 + 2、
	-- 重なるレールとは離す (入れ子のレールは右へ積み重なる)
	local rails = {}
	local max_right = 0
	for _, name in ipairs(order) do
		local targets = {}
		for _, d in ipairs(outgoing_of(name)) do
			if y[d] then
				table.insert(targets, { name = d, yy = y[d] })
			end
		end
		table.sort(targets, function(a, b)
			return a.yy < b.yy
		end)
		if #targets > 0 then
			local span_top = y[name]
			local span_bottom = y[name]
			for _, t in ipairs(targets) do
				span_top = math.min(span_top, t.yy)
				span_bottom = math.max(span_bottom, t.yy)
			end
			local clearance = 0
			for yy = span_top, span_bottom do
				for _, nm in ipairs(order) do
					if y[nm] == yy then
						clearance = math.max(clearance, #box_str(nm) + 2)
					end
				end
			end
			local col = math.max(clearance, max_right + 2)
			max_right = math.max(max_right, col)
			for i, t in ipairs(targets) do
				t.branch = (i == #targets) and '┘' or '┤'
			end
			table.insert(rails, { col = col, from = name, from_y = y[name], targets = targets })
		end
	end

	-- キャンバス
	local cells = {}
	local max_x = 0
	local put = function(yy, xx, ch)
		cells[yy .. ':' .. xx] = ch
		max_x = math.max(max_x, xx)
	end
	local get = function(yy, xx)
		return cells[yy .. ':' .. xx]
	end
	local draw = function(yy, xx, ch)
		-- 空きセルだけ塗る (既存の矢頭や罫線を壊さない)
		if get(yy, xx) == nil then
			put(yy, xx, ch)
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
		local from_y = r.from_y
		-- ソース行: 箱から右へ出る
		for x = #box_str(r.from) + 1, col - 1 do
			draw(r.from_y, x, '─')
		end
		for _, t in ipairs(r.targets) do
			if t.yy > from_y then
				-- 下向き: 縦線を下へ
				for yy = from_y + 1, t.yy - 1 do
					draw(yy, col, '│')
				end
				-- ターゲット行: rail から左へ ─、箱の真上へ ↓
				draw(t.yy - 1, col, t.branch)
				for x = box_center(t.name) + 1, col - 1 do
					draw(t.yy - 1, x, '─')
				end
			elseif t.yy < from_y then
				-- 上向き (循環): 縦線を上へ、target の箱の右側から ←
				for yy = t.yy + 1, from_y - 1 do
					draw(yy, col, '│')
				end
				draw(t.yy, col, '┐')
				for x = #box_str(t.name) + 1, col - 1 do
					draw(t.yy, x, '─')
				end
			end
		end
	end
	for _, r in ipairs(rails) do
		for _, t in ipairs(r.targets) do
			if t.yy > r.from_y then
				put(t.yy - 1, box_center(t.name), '↓')
			elseif t.yy < r.from_y then
				put(t.yy, #box_str(t.name), '←')
			end
		end
	end

	-- グリッド → 行
	local out = {}
	for yy = 1, row - 2 do
		local line = {}
		for xx = 0, max_x do
			line[xx + 1] = cells[yy .. ':' .. xx] or ' '
		end
		table.insert(out, (table.concat(line):gsub('%s+$', '')))
	end
	return { lines = out, width = max_x + 1, height = #out }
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
M.lines = function(focus)
	local edges = 0
	for _, p in ipairs(registry.list) do
		edges = edges + #outgoing_of(p.name)
	end
	local lines = { (' hako: %d plugins / %d edges / 循環: %s'):format(#registry.list, edges, has_cycle() and 'あり' or 'なし'), '' }

	if focus then
		vim.list_extend(lines, render_component(cluster_of(focus)).lines)
		return lines
	end

	-- 連結成分ごとに描き、幅が許す限り横に並べる (1 画面に収めるため)
	local comps = components()
	local rendered = {}
	local singletons = {}
	for _, comp in ipairs(comps) do
		if #comp > 1 then
			table.insert(rendered, render_component(comp))
		else
			table.insert(singletons, comp[1])
		end
	end
	table.sort(rendered, function(a, b)
		return a.height > b.height
	end)
	local target_w = math.max(80, math.floor(vim.o.columns * 0.9) - 4)
	local bands = {}
	for _, comp in ipairs(rendered) do
		local band = nil
		for _, b in ipairs(bands) do
			if b.width + comp.width + 2 <= target_w then
				band = b
				break
			end
		end
		if not band then
			band = { width = 0, height = 0, items = {} }
			table.insert(bands, band)
		end
		table.insert(band.items, comp)
		band.width = band.width + comp.width + 2
		band.height = math.max(band.height, comp.height)
	end
	for _, band in ipairs(bands) do
		for yi = 1, band.height do
			local cells = {}
			local x_off = 0
			for _, comp in ipairs(band.items) do
				local l = comp.lines[yi]
				if l then
					for x = 1, #l do
						local ch = l:sub(x, x)
						if ch ~= ' ' then
							cells[x_off + x] = ch
						end
					end
				end
				x_off = x_off + comp.width + 2
			end
			local max_x = 0
			for x in pairs(cells) do
				max_x = math.max(max_x, x)
			end
			local row = {}
			for x = 1, max_x do
				row[x] = cells[x] or ' '
			end
			table.insert(lines, (table.concat(row):gsub('%s+$', '')))
		end
		table.insert(lines, '')
	end

	-- 依存の無いプラグインは箱を詰めてコンパクトに
	table.sort(singletons)
	local row = { '  ' }
	for i, name in ipairs(singletons) do
		table.insert(row, box_str(name))
		if #row > 3 or i == #singletons then
			table.insert(lines, table.concat(row, ' '))
			row = { '  ' }
		end
	end
	return lines
end

--- 依存関係のグラフを浮動ウィンドウで開く
---@param focus? string
M.open = function(focus)
	float.open(M.lines(focus), ' hako graph ')
end

return M
