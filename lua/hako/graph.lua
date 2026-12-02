local float = require('hako.float')
local registry = require('hako.registry')
local status = require('hako.status')

local M = {}

local marks = { loaded = '●', lazy = '○', error = '×' }

--- X の読み込みの次に読まれるもの (X が依存しているもの + X に合わせて読まれる
--- lazy.source の対象)。レイアウトではこの方向を下向きの矢印にする
---@param name string
---@return string[]
local outgoing_of = function(name)
	local p = registry.get(name)
	if not p then
		return {}
	end
	local set = {}
	for _, d in ipairs(p.depends) do
		set[d] = true
	end
	if p.lazy then
		for _, s in ipairs(p.lazy.source) do
			set[s] = true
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

--- 読み込み順 (依存が上、依存する側が下) に並べる。循環は DFS で壊す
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

--- ノード集合を 2D キャンバス (上 = 依存される側) にレイアウトする。
--- 箱は [ 名前 ]、依存の矢印は右側のレールを経由して配線する
---@param node_names string[] 描画するノード名 (重複なきよう呼び出し側で絞る)
---@return string[]
local render_grid = function(node_names)
	local order = topo_sort(node_names)
	local placed = {} -- name → { y, box_end }
	local cells = {} -- 'y:x' → 文字
	local max_x = 0
	local put = function(y, x, ch)
		cells[y .. ':' .. x] = ch
		max_x = math.max(max_x, x)
	end
	local get = function(y, x)
		return cells[y .. ':' .. x]
	end

	-- 1) 箱を縦に並べる
	local cursor = 1
	for _, name in ipairs(order) do
		local box = '[ ' .. name .. ' ]'
		for i = 1, #box do
			put(cursor, i - 1, box:sub(i, i))
		end
		placed[name] = { y = cursor, box_end = #box - 1 }
		cursor = cursor + 2 -- 箱 + 間隔
	end

	-- 2) エンドポイントが揃った依存の矢印を集める (循環で上向きになるものも含む)
	local edges = {}
	for _, name in ipairs(order) do
		local from = placed[name]
		for _, d in ipairs(outgoing_of(name)) do
			local to = placed[d]
			if to and to.y ~= from.y then
				table.insert(edges, { from_y = from.y, from_end = from.box_end, to_name = d, to = to })
			end
		end
	end
	table.sort(edges, function(a, b)
		return math.min(a.from_y, a.to.y) < math.min(b.from_y, b.to.y)
	end)

	-- 3) 同一ソースの矢印をまとめたレールを 1 本ずつ右側に配線する
	local rails = {}
	local by_source = {}
	for _, e in ipairs(edges) do
		by_source[e.from_y] = by_source[e.from_y] or {}
		table.insert(by_source[e.from_y], e)
	end
	for src_y, list in pairs(by_source) do
		table.sort(list, function(a, b)
			return a.to.y < b.to.y
		end)
		local top, bottom = list[1].to.y, list[#list].to.y
		if src_y < top then
			top = src_y
		end
		if src_y > bottom then
			bottom = src_y
		end
		-- レールの列位置: スパン内の箱の右端 + 2、重なる既存レールとは 2 以上離す
		local col = 0
		for y = top, bottom do
			for _, pl in pairs(placed) do
				if pl.y == y then
					col = math.max(col, pl.box_end + 2)
				end
			end
		end
		local clash = true
		while clash do
			clash = false
			for _, r in ipairs(rails) do
				local overlap = not (bottom < r.y1 or top > r.y2)
				if overlap and math.abs(r.col - col) < 2 then
					col = math.max(r.col, col) + 2
					clash = true
				end
			end
		end
		table.insert(rails, { col = col, y1 = top, y2 = bottom })
		for _, e in ipairs(list) do
			e.col = col
			e.last = nil
		end
		list[#list].last = true -- 最後の target は └ で受ける
	end

	-- 4) レールと矢印を描く。空きセルだけ塗る (既存の矢印・罫線を壊さない)
	local draw = function(y, x, ch)
		if get(y, x) == nil then
			put(y, x, ch)
		end
	end
	for src_y, list in pairs(by_source) do
		local downward = src_y <= list[1].to.y
		for _, e in ipairs(list) do
			local col = e.col
			if downward then
				-- ソース (上) から右に出て、下へ、target (下) で左に曲がって ←
				for x = e.from_end + 1, col - 1 do
					draw(src_y, x, '─')
				end
				draw(src_y, col, '┐')
				for y = src_y + 1, e.to.y - 1 do
					draw(y, col, '│')
				end
				-- ターゲット行: rail から左へ矢印 (rail の最後なら └ で受ける)。
				-- 矢頭は意味の中核なので既存の線があっても上書きする
				draw(e.to.y, col, e.last and '└' or '├')
				for x = col + 1, e.to.box_end do
					draw(e.to.y, x, '─')
				end
				put(e.to.y, e.to.box_end + 1, '←')
			else
				-- 上向き (循環): ソース (下) から上の target へ
				for x = e.from_end + 1, col - 1 do
					draw(src_y, x, '─')
				end
				draw(src_y, col, '┘')
				for y = e.to.y + 1, src_y - 1 do
					draw(y, col, '│')
				end
				draw(e.to.y, col, '┌')
				for x = col + 1, e.to.box_end do
					draw(e.to.y, x, '─')
				end
				put(e.to.y, e.to.box_end + 1, '←')
			end
		end
	end

	-- 5) グリッドを行文字列にする
	local out = {}
	for y = 1, cursor - 2 do
		local row = {}
		for x = 0, max_x do
			row[x + 1] = cells[y .. ':' .. x] or ' '
		end
		local s = table.concat(row)
		local trimmed = s:gsub('%s+$', '')
		table.insert(out, trimmed)
	end
	return out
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

--- 依存関係のグラフを行の配列で返す。focus を渡すと関係する部分だけに絞る
---@param focus? string
---@return string[]
M.lines = function(focus)
	local edges = 0
	for _, p in ipairs(registry.list) do
		edges = edges + #outgoing_of(p.name)
	end
	local summary = ('%d plugins / %d edges / 循環: %s'):format(#registry.list, edges, has_cycle() and 'あり' or 'なし')
	local node_names = focus and cluster_of(focus) or vim.tbl_map(function(p)
		return p.name
	end, registry.list)
	local lines = { (' hako: %s'):format(summary), '' }
	vim.list_extend(lines, render_grid(node_names))
	return lines
end

--- 依存関係のグラフを浮動ウィンドウで開く
---@param focus? string
M.open = function(focus)
	float.open(M.lines(focus), ' hako graph ')
end

return M
