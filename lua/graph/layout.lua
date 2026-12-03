-- JGF (JSON Graph Format) の graph オブジェクトから隣接索引を組む。
-- 各ビュー (ascii/dot/mermaid) 共通の下回り: 隣接リスト / クラスタ / 循環検出
local M = {}

--- 隣接索引を組む。辺は既知ノード間の自己ループでないものだけ採用する。
--- 隣接リストはソート済み (出力の diff を安定させるため)
---@param g table JGF の graph オブジェクト
---@return table { nodes: table<string, table>, ids: string[], out: table, inn: table }
M.index = function(g)
	local nodes = {}
	local ids = {}
	for _, node in ipairs(g.nodes or {}) do
		if node and node.id ~= nil then
			nodes[node.id] = node
			table.insert(ids, node.id)
		end
	end
	table.sort(ids)
	local out = {}
	local inn = {}
	for _, id in ipairs(ids) do
		out[id] = {}
		inn[id] = {}
	end
	for _, edge in ipairs(g.edges or {}) do
		local s, t = edge.source, edge.target
		if nodes[s] and nodes[t] and s ~= t and not vim.list_contains(out[s], t) then
			table.insert(out[s], t)
			table.insert(inn[t], s)
		end
	end
	for _, id in ipairs(ids) do
		table.sort(out[id])
		table.sort(inn[id])
	end
	return { nodes = nodes, ids = ids, out = out, inn = inn }
end

--- focus から出辺・入辺を双向きに辿ったクラスタのメンバ集合。
--- 循環の輪も同じ集合に収まる
---@param index table
---@param focus string
---@return table<string, boolean>
M.cluster = function(index, focus)
	local members = { [focus] = true }
	local grow
	grow = function(id)
		for _, next_id in ipairs(index.out[id]) do
			if not members[next_id] then
				members[next_id] = true
				grow(next_id)
			end
		end
		for _, prev_id in ipairs(index.inn[id]) do
			if not members[prev_id] then
				members[prev_id] = true
				grow(prev_id)
			end
		end
	end
	grow(focus)
	return members
end

--- 循環があるか (依存グラフを色分け DFS で調べる)
---@param index table
---@return boolean
M.has_cycle = function(index)
	local state = {}
	local visit
	visit = function(id)
		if state[id] == 'gray' then
			return true -- 自分の祖先に戻る = 循環
		end
		if state[id] == 'black' then
			return false
		end
		state[id] = 'gray'
		for _, next_id in ipairs(index.out[id]) do
			if visit(next_id) then
				return true
			end
		end
		state[id] = 'black'
		return false
	end
	for _, id in ipairs(index.ids) do
		if visit(id) then
			return true
		end
	end
	return false
end

return M
