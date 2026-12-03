-- JGF グラフを Mermaid flowchart に出力する (GitHub がネイティブ描画する)。
-- 辺は「使う側 → 依存される側」(depends on) の向きで、BT により依存されている側
-- が上に来る (ASCII ビューと同じ読み方)。lazy-source は破線
local layout = require('graph.layout')

local states = { 'loaded', 'lazy', 'error' }
local fills = { loaded = '#c8e6c9', lazy = '#f5f5f5', error = '#ffcdd2' }

--- Mermaid のノード id に使える文字へ正規化する。衝突したら枝番を付ける
---@param g table
---@return table<string, string> node.id → 安全な id
local safe_ids = function(g)
	local ids = {}
	local used = {}
	for _, node in ipairs(g.nodes or {}) do
		local base = tostring(node.id):gsub('%W', '_')
		local safe = base
		local n = 1
		while used[safe] do
			n = n + 1
			safe = ('%s_%d'):format(base, n)
		end
		used[safe] = true
		ids[node.id] = safe
	end
	return ids
end

local label_of = function(node)
	-- ラベルは引用符の中に入る。引用符自身は出力できないので置き換える
	return (tostring(node.label or node.id):gsub('"', "'"))
end

---@param g table JGF の graph オブジェクト
---@param opts? { focus?: string }
---@return string[]
return function(g, opts)
	opts = opts or {}
	local index = layout.index(g)
	local members = opts.focus and layout.cluster(index, opts.focus) or nil
	local ids = safe_ids(g)

	local lines = { 'flowchart BT' }
	for _, node in ipairs(g.nodes or {}) do
		if not members or members[node.id] then
			local state = node.metadata and node.metadata.state
			local class = (state and vim.list_contains(states, state)) and (':::' .. state) or ''
			table.insert(lines, ('\t%s["%s"]%s'):format(ids[node.id], label_of(node), class))
		end
	end
	for _, edge in ipairs(g.edges or {}) do
		local in_cluster = not members or (members[edge.source] and members[edge.target])
		if in_cluster and index.nodes[edge.source] and index.nodes[edge.target] and edge.source ~= edge.target then
			local arrow = edge.relation == 'lazy-source' and '-.->' or '-->'
			table.insert(lines, ('\t%s %s %s'):format(ids[edge.source], arrow, ids[edge.target]))
		end
	end
	for _, state in ipairs(states) do
		table.insert(lines, ('\tclassDef %s fill:%s'):format(state, fills[state]))
	end
	return lines
end
