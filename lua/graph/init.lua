-- JGF (JSON Graph Format) のグラフを描画・出力する汎用モジュール。
-- hako.nvim 依存なし。将来は独立 plugin (graph.nvim) として切り出す。
--
--   jgf (graph オブジェクト) ──► view (純関数) ──► string[] ──► sink (出力先)
--
-- view / sink はどちらも登録制: 内蔵の実装もユーザー定義も同じ API
-- (register_view / register_sink) で登録され、自由に組み合わせられる
local M = {}

local views = {}
local sinks = {}

--- view を登録する。fn は fun(jgf: table, opts: table): string[] の純関数。
--- 同名の登録は上書きする (内蔵の元実装は graph.view_* モジュールから参照できる)
---@param name string
---@param fn fun(jgf: table, opts: table): string[]
M.register_view = function(name, fn)
	views[name] = fn
end

--- sink を登録する。fn は fun(lines: string[], ctx: table)。
--- ctx = { view, focus?, file?, title? }
---@param name string
---@param fn fun(lines: string[], ctx: table)
M.register_sink = function(name, fn)
	sinks[name] = fn
end

--- 登録されている view 名の一覧 (ソート済み)
---@return string[]
M.views = function()
	local names = vim.tbl_keys(views)
	table.sort(names)
	return names
end

--- 登録されている sink 名の一覧 (ソート済み)
---@return string[]
M.sinks = function()
	local names = vim.tbl_keys(sinks)
	table.sort(names)
	return names
end

--- view を実行して行配列を返す
---@param name string
---@param jgf table
---@param opts? table
---@return string[]
M.apply = function(name, jgf, opts)
	local fn = views[name]
	if not fn then
		error(('graph: view "%s" は登録されていません (available: %s)'):format(name, table.concat(M.views(), ', ')))
	end
	return fn(jgf, opts or {})
end

--- sink を実行する
---@param name string
---@param lines string[]
---@param ctx? table
M.emit = function(name, lines, ctx)
	local fn = sinks[name]
	if not fn then
		error(('graph: sink "%s" は登録されていません (available: %s)'):format(name, table.concat(M.sinks(), ', ')))
	end
	fn(lines, ctx or {})
end

--- view と sink をつなげて実行する。エラーは通知して握りつぶす
--- (コマンドから呼ぶ前提。直接使うなら apply を推奨)
---@param opts { jgf: table, view?: string, sink?: string, focus?: string, file?: string, title?: string }
M.render = function(opts)
	opts = opts or {}
	local view_name = opts.view or 'ascii'
	local ok, lines = pcall(M.apply, view_name, opts.jgf, { focus = opts.focus })
	if not ok then
		vim.notify(tostring(lines), vim.log.levels.ERROR)
		return
	end
	local sink_ok, err = pcall(M.emit, opts.sink or 'float', lines, {
		view = view_name,
		focus = opts.focus,
		file = opts.file,
		title = opts.title,
	})
	if not sink_ok then
		vim.notify(tostring(err), vim.log.levels.ERROR)
	end
end

M.register_view('ascii', require('graph.view_ascii'))
M.register_view('dot', require('graph.view_dot'))
M.register_view('mermaid', require('graph.view_mermaid'))
M.register_view('jgf', require('graph.view_jgf'))
local builtin_sinks = require('graph.sink')
for name, fn in pairs(builtin_sinks) do
	M.register_sink(name, fn)
end

--- 循環があるか (ビューを出す前の要約表示などに使う)
---@param jgf table
---@return boolean
M.has_cycle = function(jgf)
	local layout = require('graph.layout')
	return layout.has_cycle(layout.index(jgf))
end

return M
