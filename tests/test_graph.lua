-- lua/hako/graph.lua (と registry → JGF モデル組立) のテスト
local graph = require('hako.graph')
local spec_mod = require('hako.spec')
local store = require('hako.store')
local registry = require('hako.registry')

local eq = MiniTest.expect.equality

local T = MiniTest.new_set()

T['graph'] = MiniTest.new_set({
	hooks = {
		pre_case = function()
			store.init(vim.fn.tempname())
			registry.clear()
		end,
	},
})

T['graph']['使う側の箱は 1 回だけ描かれる'] = function()
	-- app と other が両方 lib1 を使っていても、lib1 の箱は 1 つ
	registry.add(spec_mod.normalize({ url = 'https://github.com/a/app', name = 'app', depends = { 'lib1', 'lib2' } }))
	registry.add(spec_mod.normalize({ url = 'https://github.com/a/other', name = 'other', depends = 'lib1' }))
	registry.add(spec_mod.normalize({ url = 'https://github.com/a/lib1', name = 'lib1' }))
	registry.add(spec_mod.normalize({ url = 'https://github.com/a/lib2', name = 'lib2' }))
	local lines = graph.lines()
	local boxes = vim.iter(lines):filter(function(l)
		return l:find('○ lib1 ', 1, true) ~= nil
	end):totable()
	eq(#boxes, 1)
end

T['graph']['依存の矢印が使う側の箱の真上に向く'] = function()
	registry.add(spec_mod.normalize({ url = 'https://github.com/a/app', name = 'app', depends = 'lib1' }))
	registry.add(spec_mod.normalize({ url = 'https://github.com/a/lib1', name = 'lib1' }))
	local lines = graph.lines()
	local box_i = 0
	for i, l in ipairs(lines) do
		if l:find('○ lib1', 1, true) then
			box_i = i
		end
	end
	eq(box_i > 0, true)
	-- lib1 の箱の下: 出口 ┬ → レール │ → 矢頭 ▼ (app の箱の真上)
	eq(lines[box_i + 1]:find('┬', 1, true) ~= nil, true)
	eq(lines[box_i + 2]:find('│', 1, true) ~= nil, true)
	eq(lines[box_i + 3]:find('▼', 1, true) ~= nil, true)
end

T['graph']['┬ から子の分岐行まで縦のレールが繋がる'] = function()
	registry.add(spec_mod.normalize({ url = 'https://github.com/a/app', name = 'app', depends = 'lib1' }))
	registry.add(spec_mod.normalize({ url = 'https://github.com/a/other', name = 'other', depends = 'lib1' }))
	registry.add(spec_mod.normalize({ url = 'https://github.com/a/lib1', name = 'lib1' }))
	local lines = graph.lines()
	local box_i = 0
	for i, l in ipairs(lines) do
		if l:find('○ lib1', 1, true) then
			box_i = i
		end
	end
	eq(box_i > 0, true)
	-- レールの列 (lib1 の箱の左辺から 3 文字右) は ┬ の下で途切れない
	local rail = function(offset)
		return vim.fn.strcharpart(lines[box_i + offset], 3, 1)
	end
	eq(rail(1), '┬')
	eq(rail(2), '│')
	eq(rail(3), '├')
	-- 1 つ目の子 (app) のサブツリーの横もレールが続く
	eq(rail(5), '│')
	eq(rail(7), '│')
	eq(rail(8), '└')
end

T['graph']['循環はサマリに表示される'] = function()
	registry.add(spec_mod.normalize({ url = 'https://github.com/a/loop-a', name = 'loop-a', depends = 'loop-b' }))
	registry.add(spec_mod.normalize({ url = 'https://github.com/a/loop-b', name = 'loop-b', depends = 'loop-a' }))
	local lines = graph.lines()
	eq(lines[1]:find('循環: あり', 1, true) ~= nil, true)
end

T['graph']['循環の輪も描かれる'] = function()
	registry.add(spec_mod.normalize({ url = 'https://github.com/a/loop-a', name = 'loop-a', depends = 'loop-b' }))
	registry.add(spec_mod.normalize({ url = 'https://github.com/a/loop-b', name = 'loop-b', depends = 'loop-a' }))
	local joined = table.concat(graph.lines(), '\n')
	eq(joined:find('○ loop-a', 1, true) ~= nil, true)
	eq(joined:find('○ loop-b', 1, true) ~= nil, true)
end

T['graph']['focus の循環の輪は箱が重複しない'] = function()
	registry.add(spec_mod.normalize({ url = 'https://github.com/a/loop-a', name = 'loop-a', depends = 'loop-b' }))
	registry.add(spec_mod.normalize({ url = 'https://github.com/a/loop-b', name = 'loop-b', depends = 'loop-a' }))
	local lines = graph.lines('loop-a')
	local joined = table.concat(lines, '\n')
	eq(joined:find('○ loop-a', 1, true) ~= nil, true)
	eq(joined:find('○ loop-b', 1, true) ~= nil, true)
	-- 輪は 1 回りだけ描く (root 代わりの 1 人から ↪ 参照で閉じる)
	for _, name in ipairs({ 'loop-a', 'loop-b' }) do
		local n = 0
		for _, l in ipairs(lines) do
			if l:find('○ ' .. name, 1, true) then
				n = n + 1
			end
		end
		eq(n, 1)
	end
end

T['graph']['木は横に並べて高さを抑える'] = function()
	registry.add(spec_mod.normalize({ url = 'https://github.com/a/solo-a', name = 'solo-a' }))
	registry.add(spec_mod.normalize({ url = 'https://github.com/a/solo-b', name = 'solo-b' }))
	local lines = graph.lines()
	local ya, yb
	for i, l in ipairs(lines) do
		if l:find('○ solo-a', 1, true) then
			ya = i
		end
		if l:find('○ solo-b', 1, true) then
			yb = i
		end
	end
	eq(ya ~= nil and yb ~= nil, true)
	-- 独立した 2 つのツリーは同じ棚 (行帯) に並ぶ
	eq(math.abs(ya - yb) <= 1, true)
end

T['graph']['依存の無いプラグインも描かれる'] = function()
	registry.add(spec_mod.normalize({ url = 'https://github.com/a/solo', name = 'solo' }))
	local joined = table.concat(graph.lines(), '\n')
	eq(joined:find('│ ○ solo', 1, true) ~= nil, true)
end

T['graph']['focus で関係するクラスタに絞り込める'] = function()
	registry.add(spec_mod.normalize({ url = 'https://github.com/a/app', name = 'app', depends = 'lib1' }))
	registry.add(spec_mod.normalize({ url = 'https://github.com/a/lib1', name = 'lib1' }))
	registry.add(spec_mod.normalize({ url = 'https://github.com/a/unrelated', name = 'unrelated' }))
	local lines = graph.lines('app')
	local joined = table.concat(lines, '\n')
	eq(joined:find('○ app', 1, true) ~= nil, true)
	eq(joined:find('○ lib1', 1, true) ~= nil, true)
	eq(joined:find('unrelated', 1, true) == nil, true)
end

T['model'] = MiniTest.new_set({
	hooks = {
		pre_case = function()
			store.init(vim.fn.tempname())
			registry.clear()
		end,
	},
})

T['model']['JGF 形のノードと辺を持つ'] = function()
	registry.add(spec_mod.normalize({ url = 'https://github.com/a/app', name = 'app', depends = 'lib1' }))
	registry.add(spec_mod.normalize({ url = 'https://github.com/a/lib1', name = 'lib1' }))
	local model = graph.model()
	eq(model.directed, true)
	eq(model.multigraph, false)
	eq(model.type, 'dependency')
	eq(model.label, 'hako')
	-- ノードは id 順
	eq(model.nodes[1].id, 'app')
	eq(model.nodes[2].id, 'lib1')
	-- 辺は使う側 → 依存される側 (読み込みフローの向き)
	eq(#model.edges, 1)
	eq(model.edges[1].source, 'app')
	eq(model.edges[1].target, 'lib1')
	eq(model.edges[1].relation, 'depends')
end

T['model']['同一プラグインの depends と lazy.source は depends を優先する'] = function()
	local spec = { url = 'https://github.com/a/vsnip', name = 'vsnip', depends = 'fs', lazy = { source = 'fs' } }
	registry.add(spec_mod.normalize(spec))
	registry.add(spec_mod.normalize({ url = 'https://github.com/a/fs', name = 'fs' }))
	local model = graph.model()
	eq(#model.edges, 1)
	eq(model.edges[1].relation, 'depends')
end

T['model']['lazy.source 単独の辺は lazy-source になる'] = function()
	registry.add(spec_mod.normalize({ url = 'https://github.com/a/fs', name = 'fs', lazy = { source = 'vsnip' } }))
	registry.add(spec_mod.normalize({ url = 'https://github.com/a/vsnip', name = 'vsnip' }))
	local model = graph.model()
	eq(#model.edges, 1)
	eq(model.edges[1].relation, 'lazy-source')
end

T['model']['未登録の依存は辺に現れない'] = function()
	registry.add(spec_mod.normalize({ url = 'https://github.com/a/app', name = 'app', depends = 'missing' }))
	local model = graph.model()
	eq(#model.nodes, 1)
	eq(#model.edges, 0)
end

T['model']['状態は metadata.state に入る (壊れた spec は error)'] = function()
	registry.add(spec_mod.normalize({ url = 'https://github.com/a/bad', name = 'bad' }))
	registry.get('bad').broken = true
	local model = graph.model()
	eq(model.nodes[1].metadata.state, 'error')
end

return T
