-- registry (spec の読み込み結果) を JGF に変換して graph モジュールに渡す
-- グラフの描画ロジックは lua/graph/ (独立 plugin 化の対象) にあり、
-- このファイルは hako 固有の部分: model 組立 + サマリビュー + コマンド API
local graph = require('graph')
local registry = require('hako.registry')
local status = require('hako.status')

local M = {}

--- registry を JGF (JSON Graph Format) の graph オブジェクトにする。
--- 辺は読み込みフローの向き (source = 使う側, target = 依存される側)。
--- depends と lazy.source の両方で指された辺は depends を優先して重複排除する。
--- 未登録プラグインへの辺 (壊れた spec) は除外する
---@return table JGF の graph オブジェクト
M.model = function()
	local nodes = {}
	local known = {}
	for _, p in ipairs(registry.list) do
		local state = p.broken and 'error' or status.state(p)
		table.insert(nodes, { id = p.name, metadata = { state = state } })
		known[p.name] = true
	end
	table.sort(nodes, function(a, b)
		return a.id < b.id
	end)

	local relations = {}
	local add_edge = function(source, target, relation)
		if not known[target] or source == target then
			return
		end
		relations[source] = relations[source] or {}
		local current = relations[source][target]
		if current == nil or (current == 'lazy-source' and relation == 'depends') then
			relations[source][target] = relation
		end
	end
	for _, p in ipairs(registry.list) do
		for _, d in ipairs(p.depends) do
			add_edge(p.name, d, 'depends')
		end
		if p.lazy then
			for _, s in ipairs(p.lazy.source) do
				add_edge(p.name, s, 'lazy-source')
			end
		end
	end

	local edges = {}
	for source, targets in pairs(relations) do
		for target, relation in pairs(targets) do
			table.insert(edges, { source = source, target = target, relation = relation })
		end
	end
	table.sort(edges, function(a, b)
		if a.source ~= b.source then
			return a.source < b.source
		end
		return a.target < b.target
	end)

	return { directed = true, multigraph = false, type = 'dependency', label = 'hako', nodes = nodes, edges = edges }
end

--- :HakoGraph の既定ビュー。hako のサマリ行 + ASCII グラフ。
--- 内蔵ビューと同じ register_view で登録する (拡張点の dogfooding)
graph.register_view('hako', function(jgf, opts)
	local summary = (' hako: %d plugins / %d edges / 循環: %s'):format(
		#jgf.nodes,
		#jgf.edges,
		graph.has_cycle(jgf) and 'あり' or 'なし'
	)
	local lines = { summary, '' }
	vim.list_extend(lines, graph.apply('ascii', jgf, { focus = opts and opts.focus }))
	return lines
end)

--- サマリ付き ASCII グラフの行配列 (テストやスクリプトから使う)
---@param focus? string
---@return string[]
M.lines = function(focus)
	return graph.apply('hako', M.model(), { focus = focus })
end

--- グラフを描画して指定先へ出す
---@param opts? { view?: string, sink?: string, file?: string, focus?: string }
M.open = function(opts)
	opts = opts or {}
	local focus = opts.focus
	if focus and not registry.get(focus) then
		vim.notify(('hako: プラグイン %s は登録されていません'):format(focus), vim.log.levels.WARN)
		focus = nil
	end
	graph.render({
		jgf = M.model(),
		view = opts.view or 'hako',
		sink = opts.sink,
		file = opts.file,
		focus = focus,
		title = ' hako graph ',
	})
end

--- コマンド補完用の名前一覧
---@return string[]
M.view_names = function()
	return graph.views()
end

---@return string[]
M.sink_names = function()
	return graph.sinks()
end

return M
