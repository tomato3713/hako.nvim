local float = require('hako.float')
local registry = require('hako.registry')
local status = require('hako.status')

local M = {}

local marks = { loaded = '●', lazy = '○', error = '×' }

--- name が読み込むとき一緒に読まれるプラグイン名 (depends + lazy.source 待ち)。
--- ソートと重複排除を済ませて返す
---@param name string
---@return string[]
local children_of = function(name)
	local p = registry.get(name)
	if not p then
		return {}
	end
	local set = {}
	for _, d in ipairs(p.depends) do
		set[d] = true
	end
	if p.lazy then
		for _, w in ipairs(p.lazy.source) do
			set[w] = true
		end
	end
	local names = vim.tbl_keys(set)
	table.sort(names)
	return names
end

--- name を子として参照している (誰かの depends / lazy.source 先) か
---@param name string
---@return boolean
local is_child = function(name)
	for _, p in ipairs(registry.list) do
		if vim.list_contains(children_of(p.name), name) then
			return true
		end
	end
	return false
end

--- name を depends / lazy.source に持つプラグイン (被依存) をソートして返す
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

--- ツリーを描く。kids_of で「子」の定義を差し替えられる (依存方向 / 被依存方向)。
--- 同じプラグインは最初に登場したときだけ展開し、2 回目以降は ↪ [n] 参照になる。
--- prefix は行頭 (接続子込み)、body は子の接続子に前置する縦線部分
local walk
walk = function(lines, name, prefix, body, ctx, kids_of)
	if ctx.defined[name] then
		table.insert(lines, prefix .. '↪ [' .. ctx.defined[name] .. ']')
		return
	end
	local p = registry.get(name)
	local mark = p and (marks[p.broken and 'error' or status.state(p)] or '?') or '?'
	ctx.count = ctx.count + 1
	ctx.defined[name] = ctx.count
	ctx.drawn[name] = true
	table.insert(lines, prefix .. mark .. ' ' .. name .. ' [' .. ctx.count .. ']')
	local kids = kids_of(name)
	for i, kid in ipairs(kids) do
		local last = i == #kids
		walk(lines, kid, body .. (last and '└── ' or '├── '), body .. (last and '    ' or '│   '), ctx, kids_of)
	end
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
		for _, kid in ipairs(children_of(name)) do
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
		table.insert(lines, ('■ %s が読み込むプラグイン (depends / lazy.source)'):format(focus))
		walk(lines, focus, '', '', { defined = {}, count = 0, drawn = {} }, children_of)
		table.insert(lines, '')
		table.insert(lines, ('■ %s に依存するプラグイン (被依存)'):format(focus))
		walk(lines, focus, '', '', { defined = {}, count = 0, drawn = {} }, dependents_of)
		return lines
	end

	local ctx = { defined = {}, count = 0, drawn = {} }
	local body = {}
	local roots = {}
	for _, p in ipairs(registry.list) do
		if not is_child(p.name) then
			table.insert(roots, p.name)
		end
	end
	table.sort(roots)
	for _, root in ipairs(roots) do
		walk(body, root, '', '', ctx, children_of)
		table.insert(body, '')
	end
	-- 循環など root から辿れないノードも描く (見逃すと分析から漏れる)
	for _, p in ipairs(registry.list) do
		if not ctx.drawn[p.name] then
			walk(body, p.name, '', '', ctx, children_of)
			table.insert(body, '')
		end
	end
	while body[#body] == '' do
		body[#body] = nil
	end
	local edges = 0
	for _, p in ipairs(registry.list) do
		edges = edges + #children_of(p.name)
	end
	local summary = ('%d plugins / %d edges / 循環: %s'):format(#registry.list, edges, has_cycle() and 'あり' or 'なし')
	local lines = { (' hako: %s'):format(summary), '', '● 読み込み済み  ○ 未読み込み  子 = 一緒に読み込まれるプラグイン', '↪ [n] = 定義済みノードへの参照 (同じプラグインは 1 回しか描かない)', '' }
	vim.list_extend(lines, body)
	return lines
end

--- 依存関係のグラフを浮動ウィンドウで開く
---@param focus? string
M.open = function(focus)
	float.open(M.lines(focus), ' hako graph ')
end

return M
