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

--- ツリーを描く。kids_of で「子」の定義を差し替えられる (依存方向 / 被依存方向)
local walk
walk = function(lines, name, prefix, ctx, kids_of)
	if ctx.path[name] then
		table.insert(lines, prefix .. '↻ ' .. name .. ' (循環)')
		ctx.cycle = true
		return
	end
	local p = registry.get(name)
	local mark = p and (marks[p.broken and 'error' or status.state(p)] or '?') or '?'
	table.insert(lines, prefix .. mark .. ' ' .. name)
	ctx.drawn[name] = true
	ctx.path[name] = true
	local kids = kids_of(name)
	for i, kid in ipairs(kids) do
		walk(lines, kid, prefix .. (i == #kids and '└── ' or '├── '), ctx, kids_of)
	end
	ctx.path[name] = nil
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
		local ctx = { path = {}, drawn = {} }
		local lines = {}
		table.insert(lines, ('■ %s が読み込むプラグイン (depends / lazy.source)'):format(focus))
		walk(lines, focus, '', ctx, children_of)
		table.insert(lines, '')
		table.insert(lines, ('■ %s に依存するプラグイン (被依存)'):format(focus))
		walk(lines, focus, '', ctx, dependents_of)
		return lines
	end

	local ctx = { path = {}, drawn = {} }
	local body = {}
	local roots = {}
	for _, p in ipairs(registry.list) do
		if not is_child(p.name) then
			table.insert(roots, p.name)
		end
	end
	table.sort(roots)
	for _, root in ipairs(roots) do
		walk(body, root, '', ctx, children_of)
		table.insert(body, '')
	end
	-- 循環など root から辿れないノードも描く (見逃すと分析から漏れる)
	for _, p in ipairs(registry.list) do
		if not ctx.drawn[p.name] then
			walk(body, p.name, '', ctx, children_of)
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
	local summary = ('%d plugins / %d edges / 循環: %s'):format(#registry.list, edges, ctx.cycle and 'あり' or 'なし')
	local lines = { (' hako: %s'):format(summary), '', '● 読み込み済み  ○ 未読み込み  子 = 一緒に読み込まれるプラグイン', '' }
	vim.list_extend(lines, body)
	return lines
end

--- 依存関係のグラフを浮動ウィンドウで開く
---@param focus? string
M.open = function(focus)
	float.open(M.lines(focus), ' hako graph ')
end

return M
