local float = require('hako.float')
local registry = require('hako.registry')
local status = require('hako.status')

local M = {}

local marks = { loaded = '●', lazy = '○', error = '×' }

--- X が依存しているもの (depends + lazy.source の対象) をソートして返す
---@param name string
---@return string[]
local deps_of = function(name)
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

--- X を使っているプラグイン (X を depends / lazy.source に持つもの) をソートして返す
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

--- X が誰かの子か (何かに依存している / lazy.source で結ばれている)。
--- 子でないプラグインがグラフの root (依存される側の起点) になる
---@param p table
---@return boolean
local is_child = function(p)
	if #p.depends > 0 then
		return true
	end
	return p.lazy ~= nil and #p.lazy.source > 0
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
		for _, kid in ipairs(dependents_of(name)) do
			if visit(kid) then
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

--- ツリーを描く。kids_of で「子」の定義を差し替えられる。
--- 同じプラグインは最初に登場したときだけ展開し、2 回目以降は
--- ↪ (定義位置へのパス) という参照になる。
--- prefix は行頭 (接続子込み)、body は子の接続子に前置する縦線部分
local walk
walk = function(lines, name, prefix, body, ctx, kids_of)
	if ctx.defined[name] then
		table.insert(lines, prefix .. '↪ ' .. ctx.defined[name])
		return
	end
	local p = registry.get(name)
	local mark = p and (marks[p.broken and 'error' or status.state(p)] or '?') or '?'
	-- 定義位置 (root からこのノードまでのパス) を保存する。参照時にそのまま使う
	local path = vim.list_extend(vim.deepcopy(ctx.stack), { name })
	ctx.defined[name] = table.concat(path, ' ▸ ')
	table.insert(lines, prefix .. mark .. ' ' .. name)
	table.insert(ctx.stack, name)
	local kids = kids_of(name)
	for i, kid in ipairs(kids) do
		local last = i == #kids
		-- ─↑ : 依存の向き。子 (下) は親 (上) に依存する
		walk(lines, kid, body .. (last and '└─↑ ' or '├─↑ '), body .. (last and '    ' or '│   '), ctx, kids_of)
	end
	table.remove(ctx.stack)
end

--- 依存関係のグラフを行の配列で返す。focus を渡すと 1 プラグインに絞る
---@param focus? string
---@return string[]
M.lines = function(focus)
	if focus then
		local p = registry.get(focus)
		if not p then
			return { ('hako: プラグイン %s は登録されていません'):format(focus) }
		end
		local lines = {}
		table.insert(lines, ('■ %s を使っているプラグイン (被依存)'):format(focus))
		walk(lines, focus, '', '', { defined = {}, stack = {} }, dependents_of)
		table.insert(lines, '')
		table.insert(lines, ('■ %s が依存しているプラグイン'):format(focus))
		walk(lines, focus, '', '', { defined = {}, stack = {} }, deps_of)
		return lines
	end

	local ctx = { defined = {}, stack = {} }
	local body = {}
	local roots = {}
	for _, p in ipairs(registry.list) do
		if not is_child(p) then
			table.insert(roots, p)
		end
	end
	-- 構造を持つ (子のいる) root を先に表示する
	table.sort(roots, function(a, b)
		local ca = #dependents_of(a.name) > 0
		local cb = #dependents_of(b.name) > 0
		if ca ~= cb then
			return ca
		end
		return a.name < b.name
	end)
	for _, root in ipairs(roots) do
		walk(body, root.name, '', '', ctx, dependents_of)
		table.insert(body, '')
	end
	-- 循環など root から辿れないノードも描く (見逃すと分析から漏れる)
	for _, p in ipairs(registry.list) do
		if not ctx.defined[p.name] then
			walk(body, p.name, '', '', ctx, dependents_of)
			table.insert(body, '')
		end
	end
	while body[#body] == '' do
		body[#body] = nil
	end
	local edges = 0
	for _, p in ipairs(registry.list) do
		edges = edges + #deps_of(p.name)
	end
	local summary = ('%d plugins / %d edges / 循環: %s'):format(#registry.list, edges, has_cycle() and 'あり' or 'なし')
	local lines = {
		(' hako: %s'):format(summary),
		'',
		'● 読み込み済み  ○ 未読み込み   親 = 依存される側  子 = それを使うプラグイン',
		'└─↑ : 依存の向き (子 → 親)。子は親に依存する',
		'↪ = 定義済みノードへの参照 (パスで示す)',
		'',
	}
	vim.list_extend(lines, body)
	return lines
end

--- 依存関係のグラフを浮動ウィンドウで開く
---@param focus? string
M.open = function(focus)
	float.open(M.lines(focus), ' hako graph ')
end

return M
