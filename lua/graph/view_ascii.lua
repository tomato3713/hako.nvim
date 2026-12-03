-- JGF グラフを囲み箱のツリーとして ASCII 描画する。
-- 親 (依存される側) の箱の下に子 (使う側) の箱がぶら下がり、
-- 木を高い順に棚詰めして端末の幅に収める。
-- node.metadata.state ('loaded'|'lazy'|'error') があれば ●○× のマークを付ける
local layout = require('graph.layout')

local marks = { loaded = '●', lazy = '○', error = '×' }

--- 状態マーク。metadata.state が無い (他ソース由来の JGF) ノードはマーク無し
local mark_of = function(node)
	local state = node and node.metadata and node.metadata.state
	return (state and marks[state]) or ''
end

--- 箱の内側。マークが無いノードはマーク分の隙間を空けない
local inner_of = function(mark, name)
	if mark == '' then
		return (' %s '):format(name)
	end
	return (' %s %s '):format(mark, name)
end

--- 箱の幅。マーク有無で式が違うので ▼ の中央寄せと共通化する
local width_of = function(mark, name)
	if mark == '' then
		return #name + 4
	end
	return vim.fn.strdisplaywidth(mark) + #name + 6
end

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
	-- 空きセルだけ塗る (既存の線を壊さない)
	if cget(canvas, y, x) == nil then
		cput(canvas, y, x, ch)
	end
end

--- ツリーを描く。既出のノードは ↪ 参照 (1 行) になる
---@param canvas table
---@param index table
---@param name string
---@param x integer
---@param y integer
---@param ctx table { drawn: table<string, boolean> }
---@param kids_in fun(name: string): string[]
---@return integer このサブツリーの高さ (行数)
local render_tree
render_tree = function(canvas, index, name, x, y, ctx, kids_in)
	if ctx.drawn[name] then
		local ref = '↪ ' .. name
		for i = 1, vim.fn.strchars(ref) do
			cput(canvas, y, x + i - 1, vim.fn.strcharpart(ref, i - 1, 1))
		end
		return 1
	end
	ctx.drawn[name] = true

	local mark = mark_of(index.nodes[name])
	local inner = inner_of(mark, name)
	local w = width_of(mark, name)

	-- 箱 (3 行)
	for c = 0, w - 1 do
		cput(canvas, y, x + c, c == 0 and '┌' or (c == w - 1 and '┐' or '─'))
	end
	inner = inner .. (' '):rep(w - 2 - vim.fn.strdisplaywidth(inner))
	cput(canvas, y + 1, x, '│')
	for c = 1, w - 2 do
		cput(canvas, y + 1, x + c, vim.fn.strcharpart(inner, c - 1, 1))
	end
	cput(canvas, y + 1, x + w - 1, '│')
	for c = 0, w - 1 do
		cput(canvas, y + 2, x + c, c == 0 and '└' or (c == w - 1 and '┘' or '─'))
	end

	-- 子 (このプラグインを使う側) がいなければこれで完成
	local kids = kids_in(name)
	if #kids == 0 then
		return 3
	end
	local rail_x = x + 3
	-- 箱の下境界に出口 ┬ (依存の向き: 親から子へ流れる)
	cput(canvas, y + 2, rail_x, '┬')

	local block_bottom = y + 2
	local last_a_row = nil
	for i, kid in ipairs(kids) do
		local a_row = block_bottom + 2 -- 分岐行 (├─▼ / └─▼)
		last_a_row = a_row
		local branch = (i == #kids) and '└' or '├'
		if ctx.drawn[kid] then
			-- 既出: 参照行 (分岐文字は通常の子と同じ位置に置く)
			local ref = branch .. '──↪ ' .. kid
			for j = 1, vim.fn.strchars(ref) do
				cput(canvas, a_row, rail_x + j - 1, vim.fn.strcharpart(ref, j - 1, 1))
			end
			block_bottom = a_row
		else
			-- 分岐行: レールから右へ ──、子の箱の真上へ ▼
			cput(canvas, a_row, rail_x, branch)
			local kid_x = rail_x + 6
			-- 子の箱の幅は上と同じ式。▼ を箱の中央へ
			local kid_mark = mark_of(index.nodes[kid])
			local kw = width_of(kid_mark, kid)
			local center = kid_x + math.floor(kw / 2)
			for c = rail_x + 1, center - 1 do
				cdraw(canvas, a_row, c, '─')
			end
			cput(canvas, a_row, center, '▼')
			local h = render_tree(canvas, index, kid, kid_x, a_row + 1, ctx, kids_in)
			block_bottom = a_row + h
		end
	end
	-- ┬ から最後の分岐行まで縦のレールを通す。空きセルだけ塗るので
	-- 分岐文字や参照行の横線を壊さない
	for r = y + 3, last_a_row do
		cdraw(canvas, r, rail_x, '│')
	end
	return block_bottom - y + 1
end

--- 1 本のツリーを独立したキャンバスに描く (後で棚詰めして合成する)
---@param index table
---@param name string
---@param kids_in fun(name: string): string[]
---@return { name: string, canvas: table, disp_w: integer, h: integer }
local render_tree_canvas = function(index, name, kids_in)
	local canvas = new_canvas()
	render_tree(canvas, index, name, 0, 1, { drawn = {} }, kids_in)
	-- 幅は表示幅で測る。CJK が混ざると文字数と表示幅がずれ、折り返し判定が狂う
	local disp_w = 0
	for y = 1, canvas.rows do
		local row = canvas.cells[y]
		if row then
			local chars = {}
			for x = 0, canvas.cols - 1 do
				chars[#chars + 1] = row[x] or ' '
			end
			disp_w = math.max(disp_w, vim.fn.strdisplaywidth(table.concat(chars)))
		end
	end
	return { name = name, canvas = canvas, disp_w = disp_w, h = canvas.rows }
end

--- ツリーたちを棚 (同じ高さ帯の横並び) に詰めて 1 枚のキャンバスに合成する。
--- 縦に積むと 1 画面に収まらず把握のためにスクロールが要るので、棚数を減らす:
--- 高い木から順に「入る棚のうち最初の棚」へ置き (FFD)、高い木の棚の余った幅に
--- 低い木を詰める。それでも幅 max_w を超えるなら新しい棚を起こす
---@param trees { name: string, canvas: table, disp_w: integer, h: integer }[]
---@param max_w integer
---@return table
local pack_forest = function(trees, max_w)
	table.sort(trees, function(a, b)
		if a.h ~= b.h then
			return a.h > b.h
		end
		return a.name < b.name
	end)
	local shelves = {}
	for _, t in ipairs(trees) do
		local placed = false
		for _, s in ipairs(shelves) do
			local gap = s.disp > 0 and 2 or 0
			if s.disp + gap + t.disp_w <= max_w then
				table.insert(s.items, t)
				s.disp = s.disp + gap + t.disp_w
				s.h = math.max(s.h, t.h)
				placed = true
				break
			end
		end
		if not placed then
			table.insert(shelves, { items = { t }, disp = t.disp_w, h = t.h })
		end
	end
	local canvas = new_canvas()
	local y = 0
	for _, s in ipairs(shelves) do
		local x = 0
		for _, t in ipairs(s.items) do
			for yy = 1, t.canvas.rows do
				local row = t.canvas.cells[yy]
				if row then
					for xx = 0, t.canvas.cols - 1 do
						local ch = row[xx]
						if ch then
							cput(canvas, y + yy, x + xx, ch)
						end
					end
				end
			end
			-- 次の木の開始は表示幅基準 (文字数 ≤ 表示幅なので必ず右に空く)
			x = x + t.disp_w + 2
		end
		y = y + s.h + 1 -- 棚間の空行
	end
	return canvas
end

---@param g table JGF の graph オブジェクト
---@param opts? { focus?: string }
---@return string[]
return function(g, opts)
	opts = opts or {}
	local index = layout.index(g)
	local members = opts.focus and layout.cluster(index, opts.focus) or nil

	local kids_in
	local roots = {}
	if members then
		kids_in = function(name)
			local names = {}
			for _, u in ipairs(index.inn[name]) do
				if members[u] then
					table.insert(names, u)
				end
			end
			return names
		end
		for id in pairs(members) do
			local has_dep = false
			for _, d in ipairs(index.out[id]) do
				if members[d] then
					has_dep = true
					break
				end
			end
			if not has_dep then
				table.insert(roots, id)
			end
		end
		table.sort(roots)
		if #roots == 0 then
			-- 全員が互いに依存する循環の輪。メンバは focus から辿れるので連結、
			-- 誰か 1 人を root 代わりに描けば輪の残りは ↪ 参照で閉じる
			local names = vim.tbl_keys(members)
			table.sort(names)
			roots[1] = names[1]
		end
	else
		kids_in = function(name)
			return index.inn[name]
		end
		-- 読み込みフローの森: 依存を持たないノードを root に、使う側を下にぶら下げる
		for _, id in ipairs(index.ids) do
			if #index.out[id] == 0 then
				table.insert(roots, id)
			end
		end
		-- root の森から辿れないノード (循環の輪) は root になれないので、
		-- そのままでは描かれない。残りを追加の root にする
		local reachable = {}
		local queue = {}
		for _, root in ipairs(roots) do
			table.insert(queue, root)
		end
		while #queue > 0 do
			local id = table.remove(queue)
			if not reachable[id] then
				reachable[id] = true
				for _, u in ipairs(index.inn[id]) do
					table.insert(queue, u)
				end
			end
		end
		for _, id in ipairs(index.ids) do
			if not reachable[id] then
				table.insert(roots, id)
			end
		end
	end

	local trees = {}
	for _, root in ipairs(roots) do
		table.insert(trees, render_tree_canvas(index, root, kids_in))
	end
	local canvas = pack_forest(trees, math.max(40, math.floor(vim.o.columns * 0.9) - 6))

	local lines = {}
	for r = 1, canvas.rows do
		local line = {}
		for c = 1, canvas.cols do
			line[c] = canvas.cells[r] and canvas.cells[r][c - 1] or ' '
		end
		table.insert(lines, (table.concat(line):gsub('%s+$', '')))
	end
	return lines
end
