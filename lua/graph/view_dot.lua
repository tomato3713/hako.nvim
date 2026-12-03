-- JGF グラフを graphviz DOT に出力する。
-- 辺は「使う側 → 依存される側」(depends on) の向きで、rankdir BT により
-- 依存されている側が上に来る (ASCII ビューと同じ読み方)
local layout = require('graph.layout')

local colors = { loaded = '#c8e6c9', lazy = '#f5f5f5', error = '#ffcdd2' }

local esc = function(s)
	return (tostring(s):gsub('\\', '\\\\'):gsub('"', '\\"'))
end

local state_of = function(node)
	return node and node.metadata and node.metadata.state or nil
end

---@param g table JGF の graph オブジェクト
---@param opts? { focus?: string }
---@return string[]
return function(g, opts)
	opts = opts or {}
	local index = layout.index(g)
	local members = opts.focus and layout.cluster(index, opts.focus) or nil

	local lines = {
		('digraph "%s" {'):format(esc(g.label or 'graph')),
		'\trankdir = "BT";',
		'\tnode [shape = "box"];',
	}
	for _, node in ipairs(g.nodes or {}) do
		if not members or members[node.id] then
			local attrs = { ('label = "%s"'):format(esc(node.label or node.id)) }
			local color = colors[state_of(node)]
			if color then
				table.insert(attrs, 'style = "filled"')
				table.insert(attrs, ('fillcolor = "%s"'):format(color))
			end
			table.insert(lines, ('\t"%s" [%s];'):format(esc(node.id), table.concat(attrs, ', ')))
		end
	end
	for _, edge in ipairs(g.edges or {}) do
		local in_cluster = not members or (members[edge.source] and members[edge.target])
		if in_cluster and index.nodes[edge.source] and index.nodes[edge.target] and edge.source ~= edge.target then
			-- lazy-source は破線 (後から読まれる辺であることを表す)
			local style = edge.relation == 'lazy-source' and ' [style = "dashed"]' or ''
			table.insert(lines, ('\t"%s" -> "%s"%s;'):format(esc(edge.source), esc(edge.target), style))
		end
	end
	table.insert(lines, '}')
	return lines
end
