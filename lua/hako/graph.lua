local float = require('hako.float')
local registry = require('hako.registry')
local status = require('hako.status')

local M = {}

local marks = { loaded = '●', lazy = '○', error = '×' }

--- X の読み込みの次に読まれるもの (X が依存しているもの + X に合わせて読まれる
--- lazy.source の対象)。ツリーではこの方向を下向きの矢印にする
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

--- X を使っているプラグイン (X を depends / lazy.source に持つもの = 被依存)。
--- ツリーでは X の子になる
---@param name string
---@return string[]
local dependents_of = function(name)
	local names = {}
	for _, p in ipairs(registry.list) do
		if vim.list_contains(p.depends, name) then
			table.insert(names, p.name)
		end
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

---@param p table
---@return string
local line_mark = function(p)
	return marks[p.broken and 'error' or status.state(p)]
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

--- ツリーを描く。親 (依存される側) の箱の下に子 (使う側) の箱がぶら下がる。
--- 戻り値: このサブツリーの高さ (行数)。既出のノードは ↪ 参照 (1 行) になる
local render_tree
render_tree = function(canvas, name, x, y, ctx, kids_of)
	if ctx.drawn[name] then
		-- 既出: 参照のみ (展開しない)
		local ref = '↪ ' .. name
		for i = 1, vim.fn.strchars(ref) do
			cput(canvas, y, x + i - 1, vim.fn.strcharpart(ref, i - 1, 1))
		end
		return 1
	end
	ctx.drawn[name] = true

	local p = registry.get(name)
	local mark = p and line_mark(p) or '?'
	local w = vim.fn.strdisplaywidth(mark) + #name + 6

	-- 箱 (3 行)
	for c = 0, w - 1 do
		cput(canvas, y, x + c, c == 0 and '┌' or (c == w - 1 and '┐' or '─'))
	end
	local inner = (' %s %s '):format(mark, name)
	inner = inner .. (' '):rep(w - 2 - vim.fn.strdisplaywidth(inner))
	cput(canvas, y + 1, x, '│')
	for c = 1, w - 2 do
		cput(canvas, y + 1, x + c, vim.fn.strcharpart(inner, c - 1, 1))
	end
	cput(canvas, y + 1, x + w - 1, '│')
	for c = 0, w - 1 do
		cput(canvas, y + 2, x + c, c == 0 and '└' or (c == w - 1 and '┘' or '─'))
	end

	-- 子 (このプラグインを使う側) がいればレールを下ろす
	local kids = kids_of(name)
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
			-- 子の箱の幅は render_tree と同じ式 (mark は表示幅 1)。▼ を箱の中央へ
			local kp = registry.get(kid)
			local kw = vim.fn.strdisplaywidth(kp and line_mark(kp) or '?') + #kid + 6
			local center = kid_x + math.floor(kw / 2)
			for c = rail_x + 1, center - 1 do
				cdraw(canvas, a_row, c, '─')
			end
			cput(canvas, a_row, center, '▼')
			-- 子のサブツリー (箱の上から依存される側が右…ではなく、
			-- 子の箱を描き、その下に孫が続く)
			local h = render_tree(canvas, kid, kid_x, a_row + 1, ctx, kids_of)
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

--- focus から依存 (上) と被依存 (下) を辿ったクラスタのメンバ集合。
--- 循環の輪も同じ集合に収まる
---@param focus string
---@return table<string, boolean>
local cluster_of = function(focus)
	local members = { [focus] = true }
	local grow
	grow = function(name)
		for _, d in ipairs(outgoing_of(name)) do
			if registry.get(d) and not members[d] then
				members[d] = true
				grow(d)
			end
		end
		for _, u in ipairs(dependents_of(name)) do
			if not members[u] then
				members[u] = true
				grow(u)
			end
		end
	end
	grow(focus)
	return members
end

--- 1 本のツリーを独立したキャンバスに描く (後で棚詰めして合成する)
---@param name string
---@param kids_in fun(name: string): string[]
---@return { name: string, canvas: table, disp_w: integer, h: integer }
local render_tree_canvas = function(name, kids_in)
	local canvas = new_canvas()
	render_tree(canvas, name, 0, 1, { drawn = {} }, kids_in)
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

--- 依存関係のグラフを行の配列で返す。focus を渡すとそのクラスタだけ描く
---@param focus? string
---@return string[]
M.lines = function(focus)
	local edges = 0
	for _, p in ipairs(registry.list) do
		edges = edges + #outgoing_of(p.name)
	end
	local summary = (' hako: %d plugins / %d edges / 循環: %s'):format(#registry.list, edges, has_cycle() and 'あり' or 'なし')
	local lines = { summary, '' }

	local kids_in = dependents_of
	local roots = {}
	if focus then
		local members = cluster_of(focus)
		kids_in = function(name)
			local names = {}
			for _, u in ipairs(dependents_of(name)) do
				if members[u] then
					table.insert(names, u)
				end
			end
			return names
		end
		for name in pairs(members) do
			local has_dep = false
			for _, d in ipairs(outgoing_of(name)) do
				if members[d] then
					has_dep = true
					break
				end
			end
			if not has_dep then
				table.insert(roots, name)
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
		-- 読み込みフローの森: 依存を持たない base を root に、使う側を下にぶら下げる
		for _, p in ipairs(registry.list) do
			if #outgoing_of(p.name) == 0 then
				table.insert(roots, p.name)
			end
		end
		table.sort(roots)
		-- root の森から辿れないプラグイン (循環の輪) は root になれないので、
		-- そのままでは描かれない。残りを追加の root にする
		local reachable = {}
		local queue = {}
		for _, root in ipairs(roots) do
			table.insert(queue, root)
		end
		while #queue > 0 do
			local name = table.remove(queue)
			if not reachable[name] then
				reachable[name] = true
				for _, u in ipairs(dependents_of(name)) do
					if registry.get(u) then
						table.insert(queue, u)
					end
				end
			end
		end
		for _, p in ipairs(registry.list) do
			if not reachable[p.name] then
				table.insert(roots, p.name)
			end
		end
	end

	-- 各 root のツリーを独立に描き、端末の幅に合わせて横に棚詰めする。
	-- 縦に積むと 1 画面に収まらず、全体を把握するのにスクロールが要る。
	-- float が幅を columns × 0.9 に制限するので、折り返しもその幅に合わせる
	local trees = {}
	for _, root in ipairs(roots) do
		table.insert(trees, render_tree_canvas(root, kids_in))
	end
	local canvas = pack_forest(trees, math.max(40, math.floor(vim.o.columns * 0.9) - 6))

	-- キャンバス → 行
	for r = 1, canvas.rows do
		local line = {}
		for c = 1, canvas.cols do
			line[c] = canvas.cells[r] and canvas.cells[r][c - 1] or ' '
		end
		table.insert(lines, (table.concat(line):gsub('%s+$', '')))
	end
	return lines
end

--- 依存関係のグラフを浮動ウィンドウで開く
---@param focus? string
M.open = function(focus)
	if focus and not registry.get(focus) then
		vim.notify(('hako: プラグイン %s は登録されていません'):format(focus), vim.log.levels.WARN)
		focus = nil
	end
	float.open(M.lines(focus), ' hako graph ')
end

return M
