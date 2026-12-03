-- hako (自作プラグインマネージャー) のテスト
-- 実行: nvim/ で `make test`
local graph = require('hako.graph')
local spec_mod = require('hako.spec')
local store = require('hako.store')
local git = require('hako.git')
local registry = require('hako.registry')
local lock = require('hako.lock')
local graphlib = require('graph')
local layout = require('graph.layout')

local eq = MiniTest.expect.equality

local T = MiniTest.new_set()

-- ---- 純粋な関数のテスト ----
T['store'] = MiniTest.new_set()

T['store']['URL を保存先の相対パスにする'] = function()
	eq(
		store.url_to_relpath('https://github.com/nvim-treesitter/nvim-treesitter'),
		'github.com/nvim-treesitter/nvim-treesitter'
	)
	eq(store.url_to_relpath('https://github.com/uga-rosa/utf8.nvim.git'), 'github.com/uga-rosa/utf8.nvim')
	eq(store.url_to_relpath('git@github.com:owner/repo.git'), 'github.com/owner/repo')
end

T['store']['末尾からプラグイン名を取り出す'] = function()
	eq(store.plugin_name('https://github.com/uga-rosa/utf8.nvim'), 'utf8.nvim')
	eq(store.plugin_name('~/src/vim/my-plugin/'), 'my-plugin')
end

T['git'] = MiniTest.new_set()

T['git']['is_repo は .git の有無を見る'] = function()
	eq(git.is_repo('/tmp'), false)
end

T['spec'] = MiniTest.new_set()

T['spec']['URL の shorthand は url になる'] = function()
	local p = spec_mod.normalize('https://github.com/uga-rosa/utf8.nvim')
	eq(p.url, 'https://github.com/uga-rosa/utf8.nvim')
	eq(p.name, 'utf8.nvim')
	eq(p.is_lazy, false)
end

T['spec']['URL 以外の shorthand はローカルパスになる'] = function()
	local p = spec_mod.normalize('~/src/my-plugin')
	eq(p.path, '~/src/my-plugin')
	eq(p.name, 'my-plugin')
end

T['spec']['lazy に文字列を渡すと event になる'] = function()
	local p = spec_mod.normalize({ 'https://github.com/x/y', lazy = 'InsertEnter' })
	eq(p.lazy.event, { 'InsertEnter' })
	eq(p.is_lazy, true)
end

T['spec']['url と path の同時指定はエラー'] = function()
	local ok, err = pcall(spec_mod.normalize, { url = 'https://x/y', path = '~/y' })
	eq(ok, false)
	eq(err:find('url と path は同時に指定', 1, true) ~= nil, true)
end

T['spec']['url も path も無い spec はエラー'] = function()
	local ok, err = pcall(spec_mod.normalize, { lazy = { cmd = 'X' } })
	eq(ok, false)
	eq(err:find('url か path のどちらかは必須', 1, true) ~= nil, true)
end

T['spec.collect_specs'] = MiniTest.new_set()

T['spec.collect_specs']['spec のリストを展開する'] = function()
	local out = {}
	spec_mod.collect_specs({ { 'https://a/one' }, { 'https://a/two' } }, out)
	eq(#out, 2)
	eq(out[1][1], 'https://a/one')
end

T['spec.collect_specs']['1 プラグインのテーブルを直接受け付ける'] = function()
	local out = {}
	spec_mod.collect_specs({ url = 'https://a/one' }, out)
	eq(#out, 1)
end

T['spec.collect_specs']['shorthand とフィールドを併せたテーブルは 1 プラグイン'] = function()
	local out = {}
	spec_mod.collect_specs({ { 'https://a/one', lazy = { cmd = 'X' } } }, out)
	eq(#out, 1)
	-- collect_specs は正規化しないので lazy.cmd は生の値のまま
	eq(out[1].lazy.cmd, 'X')
end

T['registry'] = MiniTest.new_set({
	hooks = {
		pre_case = function()
			registry.clear()
		end,
	},
})

T['registry']['重複名は登録できない'] = function()
	local ok1, _ = registry.add(spec_mod.normalize('https://github.com/a/one'))
	local ok2, err2 = registry.add(spec_mod.normalize({ url = 'https://b/one', name = 'one' }))
	eq(ok1, true)
	eq(ok2, false)
	eq(err2:find('重複', 1, true) ~= nil, true)
end

T['registry']['lazy.source の逆引きを作る'] = function()
	registry.add(spec_mod.normalize({ url = 'https://a/vsnip', lazy = { event = 'InsertEnter' } }))
	registry.add(spec_mod.normalize({ url = 'https://a/snippets', lazy = { source = 'vsnip' } }))
	eq(registry.link_sources(), nil)
	eq(registry.get('vsnip').loaded_by, { 'snippets' })
end

T['lock'] = MiniTest.new_set({
	hooks = {
		pre_case = function()
			store.init(vim.fn.tempname()) -- normalize が保存先パスを計算するため
			lock.init(vim.fn.tempname() .. '/lock.json')
		end,
	},
})

T['lock']['v2 形式 (branch + sha) を読み戻せる'] = function()
	lock.write({ ['github.com/o/r'] = { branch = 'main', sha = string.rep('a', 40) } })
	local p = spec_mod.normalize('https://github.com/o/r')
	local entry = lock.entry_for(p, lock.read())
	eq(entry.branch, 'main')
	eq(entry.sha, string.rep('a', 40))
end

T['lock']['1 エントリ 1 行で出力される (Renovate プリセットとの契約)'] = function()
	lock.write({ ['github.com/o/r'] = { branch = 'main', sha = string.rep('a', 40) } })
	local expected = ('  "github.com/o/r": { "branch": "main", "sha": "%s" }'):format(string.rep('a', 40))
	eq(vim.fn.readfile(lock.path())[2], expected)
	-- detached HEAD で lock した場合は branch を省く (Renovate の対象外になる)
	lock.write({ ['github.com/o/r'] = { sha = string.rep('b', 40) } })
	eq(vim.fn.readfile(lock.path())[2], ('  "github.com/o/r": { "sha": "%s" }'):format(string.rep('b', 40)))
end

T['lock']['旧形式 (プラグイン名 → SHA) も読める'] = function()
	lock.write({ gitfix = '1111' })
	local p = spec_mod.normalize({ url = 'https://github.com/o/r', name = 'gitfix' })
	eq(lock.entry_for(p, lock.read()).sha, '1111')
end

T['lock']['ファイルが無ければ nil を返す'] = function()
	eq(lock.read(), nil)
end

T['lock']['ファイルが無ければ nil を返す'] = function()
	eq(lock.read(), nil)
end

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

-- ---- JGF モデル (registry → JSON Graph Format) のテスト ----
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

-- ---- graph モジュール (view / sink の登録 API と各ビュー) のテスト ----
T['view'] = MiniTest.new_set()

T['view']['view は登録して使える'] = function()
	graphlib.register_view('test-only', function()
		return { 'hello' }
	end)
	eq(vim.list_contains(graphlib.views(), 'test-only'), true)
	eq(graphlib.apply('test-only', {})[1], 'hello')
end

T['view']['未知の view は一覧付きのエラーになる'] = function()
	local ok, err = pcall(graphlib.apply, 'nope', {})
	eq(ok, false)
	eq(tostring(err):find('ascii', 1, true) ~= nil, true)
end

T['view']['ascii は state の無いノードをマーク無しで描く'] = function()
	local jgf = { nodes = { { id = 'solo' } }, edges = {} }
	local lines = graphlib.apply('ascii', jgf)
	local joined = table.concat(lines, '\n')
	eq(joined:find('│ solo', 1, true) ~= nil, true)
	eq(joined:find('●', 1, true) == nil, true)
end

T['view']['dot は依存が上に来て lazy-source を破線にする'] = function()
	local jgf = {
		label = 'test',
		nodes = { { id = 'fs' }, { id = 'vsnip', metadata = { state = 'lazy' } } },
		edges = { { source = 'vsnip', target = 'fs', relation = 'lazy-source' } },
	}
	local lines = graphlib.apply('dot', jgf)
	local joined = table.concat(lines, '\n')
	eq(joined:find('digraph "test"', 1, true) ~= nil, true)
	eq(joined:find('rankdir = "BT"', 1, true) ~= nil, true)
	eq(joined:find('"vsnip" -> "fs" [style = "dashed"]', 1, true) ~= nil, true)
	eq(joined:find('fillcolor = "#f5f5f5"', 1, true) ~= nil, true)
end

T['view']['mermaid は id をサニタイズして lazy-source を破線にする'] = function()
	local jgf = {
		nodes = { { id = 'a.b', metadata = { state = 'loaded' } }, { id = 'c-d' } },
		edges = { { source = 'a.b', target = 'c-d', relation = 'depends' } },
	}
	local lines = graphlib.apply('mermaid', jgf)
	local joined = table.concat(lines, '\n')
	eq(joined:find('flowchart BT', 1, true) ~= nil, true)
	eq(joined:find('a_b["a.b"]:::loaded', 1, true) ~= nil, true)
	eq(joined:find('a_b --> c_d', 1, true) ~= nil, true)
	eq(joined:find('classDef loaded', 1, true) ~= nil, true)
end

T['view']['jgf は JSON に round-trip できる'] = function()
	local jgf = { nodes = { { id = 'x', metadata = { state = 'lazy' } } }, edges = {} }
	local lines = graphlib.apply('jgf', jgf)
	local decoded = vim.json.decode(lines[1])
	eq(decoded.nodes[1].id, 'x')
	eq(decoded.nodes[1].metadata.state, 'lazy')
end

T['view']['layout は循環とクラスタを検出する'] = function()
	local cyclic = {
		nodes = { { id = 'a' }, { id = 'b' } },
		edges = { { source = 'a', target = 'b' }, { source = 'b', target = 'a' } },
	}
	eq(layout.has_cycle(layout.index(cyclic)), true)
	-- c → b のみ。クラスタは双向きに辿るので b を含むが、無関係な a は含まない
	local chain = { nodes = { { id = 'a' }, { id = 'b' }, { id = 'c' } }, edges = { { source = 'c', target = 'b' } } }
	local index = layout.index(chain)
	eq(layout.has_cycle(index), false)
	local members = layout.cluster(index, 'c')
	eq(members.c, true)
	eq(members.b, true)
	eq(members.a, nil)
end

T['renovate'] = MiniTest.new_set()

T['renovate']['default.json は renovate.lua の生成物と一致する (SSoT)'] = function()
	-- default.json を手で編集したらこのテストが落ちる。変更は lua/hako/renovate.lua
	-- (lockfile の行フォーマットは lock.lua の M.FIELDS) を変えて
	-- scripts/gen-renovate.lua で再生成する
	local renovate = require('hako.renovate')
	local actual = table.concat(vim.fn.readfile(vim.fn.getcwd() .. '/default.json'), '\n')
	eq(renovate.render(), actual)
end

-- ---- 統合テスト (子プロセス) ----
local child = MiniTest.new_child_neovim()

-- ダミープラグインを作る。plugin/ は読み込み回数を数え、lua/ は require キャッシュの確認に使う
local fixture_dir = nil
local ensure_fixture = function()
	if fixture_dir then
		return fixture_dir
	end
	local dir = vim.fn.tempname() .. '-hako-fixture'
	vim.fn.mkdir(dir .. '/plugin', 'p')
	vim.fn.mkdir(dir .. '/lua', 'p')
	vim.fn.mkdir(dir .. '/doc', 'p')
	local hello = "vim.api.nvim_create_user_command('HakoFixtureHello', function()"
		.. ' vim.g.PM_FIX_HELLO = (vim.g.PM_FIX_HELLO or 0) + 1 end, { force = true })'
	vim.fn.writefile({
		'_G.PM_FIX_LOADED = (_G.PM_FIX_LOADED or 0) + 1',
		hello,
	}, dir .. '/plugin/fixture.lua')
	vim.fn.writefile({ 'return { n = 1 }' }, dir .. '/lua/fixturemod.lua')
	vim.fn.writefile({ '*fixture-plugin*', '', 'hako のテスト用のダミープラグイン。' }, dir .. '/doc/fixture.txt')
	-- Windows では realpath が \ 区切りで返るため、rtp (normalize 済み) と比較できるよう揃える
	fixture_dir = vim.fs.normalize(vim.uv.fs_realpath(dir))
	return fixture_dir
end

local T_child = MiniTest.new_set({
	hooks = {
		pre_case = function()
			child.restart({ '--noplugin', '-u', 'tests/minimal_init.lua' })
		end,
		post_once = child.stop,
	},
})

-- spec={} を渡すのは、lua/spec/*.lua の本物の定義を読ませないため。
-- extra_opts は setup に渡す追加オプション (lockfile など)
local child_setup = function(plugins_code, extra_opts)
	local extra = extra_opts and (', ' .. extra_opts) or ''
	child.lua('_G.pm_base = vim.fn.tempname()')
	child.lua(('_G.fixture = %q'):format(ensure_fixture()))
	child.lua('_G.hako = require("hako")')
	child.lua(('_G.hako.setup({ base = _G.pm_base, spec = {}, plugins = %s%s })'):format(plugins_code, extra))
end

local fix_loaded = function()
	return child.lua_get([[type(_G.PM_FIX_LOADED) == 'number' and _G.PM_FIX_LOADED or -1]])
end

local fixture_name = function()
	return vim.fs.basename(ensure_fixture())
end

-- lockfile テスト用の git リポジトリ。file:// 経由でクローンさせるのでネットワーク不要
local git_fixture = nil
local ensure_git_fixture = function()
	if git_fixture then
		return git_fixture
	end
	local origin = vim.fn.tempname() .. '-hako-origin'
	local run = function(args)
		local out = vim.fn.system(args)
		if vim.v.shell_error ~= 0 then
			error('git failed: ' .. table.concat(args, ' ') .. '\n' .. out)
		end
		return out
	end
	local counter = 0
	local commit = function(message)
		counter = counter + 1
		-- 同じ内容のコミットは nothing to commit で失敗するため、毎回変える
		vim.fn.writefile({ message .. ' ' .. counter }, origin .. '/file.txt')
		run({ 'git', '-C', origin, 'add', '.' })
		local no_sign = { '-c', 'user.email=hako@test', '-c', 'user.name=hako', '-c', 'commit.gpgsign=false' }
		local args = vim.list_extend({ 'git', '-C', origin }, no_sign)
		run(vim.list_extend(args, { 'commit', '-m', message }))
		return vim.trim(run({ 'git', '-C', origin, 'rev-parse', 'HEAD' }))
	end
	run({ 'git', 'init', origin })
	run({ 'git', '-C', origin, 'checkout', '-b', 'main' })
	-- file:// 越しでも --filter=blob:none のクローンが失敗しないようにする
	run({ 'git', '-C', origin, 'config', 'uploadpack.allowfilter', 'true' })
	run({ 'git', '-C', origin, 'config', 'uploadpack.allowanysha1inwant', 'true' })
	local sha1 = commit('v1')
	git_fixture = { origin = origin, sha1 = sha1, commit = commit }
	return git_fixture
end

--- 子プロセス内でプラグイン dir の HEAD の完全な SHA を取る
local child_head = function(name)
	local code = [[vim.trim(require('hako.git').run(
		{ 'git', '-C', require('hako.registry').get(%q).dir, 'rev-parse', 'HEAD' }))]]
	return child.lua_get((code):format(name))
end

T_child['setup'] = MiniTest.new_set()

T_child['setup']['eager プラグインは rtp に載り loaded 扱いになる'] = function()
	child_setup('{ { path = _G.fixture } }')
	eq(child.lua_get([[vim.fn.stridx(vim.api.nvim_get_option_value('runtimepath', {}), _G.fixture) >= 0]]), true)
	eq(child.lua_get([[require('hako.registry').list[1].loaded]]), true)
	eq(child.lua_get([[require('hako.registry').list[1].reason]]), 'startup')
end

T_child['setup']['存在しないローカルパスは壊れ扱いになる'] = function()
	child_setup('{ { path = "/nonexistent-hako-broken" } }')
	local rows = child.lua_get([[require('hako').status()]])
	eq(rows[1].broken, true)
end

T_child['lazy'] = MiniTest.new_set()

T_child['lazy']['cmd トリガーで本物のコマンドに差し替わる'] = function()
	child_setup('{ { path = _G.fixture, lazy = { cmd = "HakoFixtureHello" } } }')
	eq(child.lua_get([[vim.fn.exists(':HakoFixtureHello')]]), 2)
	eq(fix_loaded(), -1)
	child.cmd('HakoFixtureHello')
	eq(fix_loaded(), 1)
	eq(child.lua_get([[vim.g.PM_FIX_HELLO]]), 1)
	eq(child.lua_get([[require('hako.registry').list[1].reason]]), 'cmd:HakoFixtureHello')
end

T_child['lazy']['event トリガーで読み込まれる'] = function()
	child_setup('{ { path = _G.fixture, lazy = { event = "User" } } }')
	child.lua([[vim.api.nvim_exec_autocmds('User', { pattern = 'X' })]])
	eq(fix_loaded(), 1)
end

T_child['lazy']['HakoReload で未読み込みのプラグインを読み込める'] = function()
	child_setup('{ { path = _G.fixture, lazy = true } }')
	child.cmd('HakoReload ' .. fixture_name())
	eq(fix_loaded(), 1)
end

T_child['lazy']['depends は読み込む前に解決される'] = function()
	child_setup('{ { path = _G.fixture, name = "dep-a", lazy = true }, '
		.. '{ path = _G.fixture, name = "dep-b", depends = "dep-a", lazy = true } }')
	child.cmd('HakoReload dep-b')
	eq(child.lua_get([[require('hako.registry').get("dep-a").loaded]]), true)
	eq(child.lua_get([[require('hako.registry').get("dep-b").loaded]]), true)
end

T_child['lazy']['depends と lazy.source が同じ関係を指しても読める'] = function()
	-- dein 時代の spec にあった形: vsnip depends fs + fs の lazy.source = vsnip
	child_setup('{ { path = _G.fixture, name = "vsnip", lazy = true, depends = "fs" }, '
		.. '{ path = _G.fixture, name = "fs", lazy = { source = "vsnip" } } }')
	child.cmd('HakoReload vsnip')
	eq(child.lua_get([[require('hako.registry').get("vsnip").loaded]]), true)
	eq(child.lua_get([[require('hako.registry').get("fs").loaded]]), true)
end

T_child['reload'] = MiniTest.new_set()

T_child['reload']['plugin/ を読み直し require キャッシュを外す'] = function()
	child_setup('{ { path = _G.fixture, lazy = true } }')
	child.cmd('HakoReload ' .. fixture_name())
	eq(fix_loaded(), 1)
	-- 一度 require してから書き換え、reload でキャッシュが外れたか確かめる
	child.lua([[require('fixturemod').n = 99]])
	child.cmd('HakoReload ' .. fixture_name())
	-- キャッシュが外れていれば require はファイルから読み直す
	eq(child.lua_get([[require('fixturemod').n]]), 1)
	eq(fix_loaded(), 2)
end

T_child['reload']['spec の conf 変更を spec 再読み込みで取り込む'] = function()
	-- テスト用の spec モジュールを一時ディレクトリに置いて rtp に載せる
	local spec_root = vim.fn.tempname() .. '-specroot'
	vim.fn.mkdir(spec_root .. '/lua', 'p')
	local module_file = spec_root .. '/lua/spec_reload_test.lua'
	vim.fn.writefile(
		{ 'return { { path = _G.fixture, name = "gitfix", conf = function() _G.CONF_V = 1 end } }' },
		module_file
	)
	child.lua(('vim.opt.rtp:prepend(%q)'):format(spec_root))
	child_setup('{}', 'spec = { "spec_reload_test" }')
	eq(child.lua_get([[_G.CONF_V]]), 1)
	-- spec の conf を書き換えて reload すると新しい conf が走る
	vim.fn.writefile(
		{ 'return { { path = _G.fixture, name = "gitfix", conf = function() _G.CONF_V = 2 end } }' },
		module_file
	)
	child.cmd('HakoReload gitfix')
	eq(child.lua_get([[_G.CONF_V]]), 2)
end

T_child['reload']['依存と読み込み済みの被依存も一緒にリロードする'] = function()
	child_setup('{ { path = _G.fixture, name = "dep-a", lazy = true, conf = function() _G.A = (_G.A or 0) + 1 end }, '
		.. '{ path = _G.fixture, name = "dep-b", lazy = true, depends = "dep-a", '
		.. 'conf = function() _G.B = (_G.B or 0) + 1 end } }')
	-- dep-b を読むと依存 dep-a も一緒に読まれる
	child.cmd('HakoReload dep-b')
	eq(child.lua_get([[_G.A]]), 1)
	eq(child.lua_get([[_G.B]]), 1)
	-- dep-a をリロードすると読み込み済みの被依存 dep-b も一緒にリロードされる
	child.cmd('HakoReload dep-a')
	eq(child.lua_get([[_G.A]]), 2)
	eq(child.lua_get([[_G.B]]), 2)
end

T_child['help'] = MiniTest.new_set()

T_child['help']['未読み込みでも :h でヘルプを開ける'] = function()
	child_setup('{ { path = _G.fixture, lazy = true } }')
	-- テストでは VimEnter 前に検査するため、本物の VimEnter 相当を直接呼ぶ
	child.lua([[require('hako.loader').activate_installed()]])
	eq(child.lua_get([[vim.fn.stridx(vim.api.nvim_get_option_value('runtimepath', {}), _G.fixture) >= 0]]), true)
	eq(child.lua_get([[vim.fn.filereadable(_G.fixture .. '/doc/tags')]]), 1)
	child.cmd('h fixture-plugin')
	eq(child.lua_get([[vim.bo.buftype]]), 'help')
end

T_child['status'] = MiniTest.new_set()

T_child['status']['読み込みで state が変わる'] = function()
	child_setup('{ { path = _G.fixture, lazy = { cmd = "HakoFixtureHello" } } }')
	local rows = child.lua_get([[require('hako').status()]])
	eq(rows[1].state, 'lazy')
	child.cmd('HakoFixtureHello')
	rows = child.lua_get([[require('hako').status()]])
	eq(rows[1].state, 'loaded')
end

T_child['clean'] = MiniTest.new_set()

T_child['clean']['spec に無いディレクトリを ! で消す'] = function()
	child_setup('{}')
	child.lua([[
		local stray = _G.pm_base .. '/github.com/stray/repo'
		vim.fn.mkdir(stray .. '/.git', 'p')
		_G.stray = stray
	]])
	local doomed = child.lua_get([[require('hako').clean(false)]])
	eq(#doomed, 1)
	eq(child.lua_get([[vim.fn.isdirectory(_G.stray)]]), 1)
	child.cmd('HakoClean!')
	eq(child.lua_get([[vim.fn.isdirectory(_G.stray)]]), 0)
end

--- 子プロセス内で lockfile に記録された SHA を取る (v2/旧形式どちらでも)
local child_lock_sha = function(name)
	local code = [[((function()
		local p = require('hako.registry').get(%q)
		local e = require('hako.lock').entry_for(p, require('hako.lock').read())
		return e and e.sha or nil
	end)())]]
	return child.lua_get((code):format(name))
end

--- 子プロセス内で lockfile に記録された branch を取る
local child_lock_branch = function(name)
	local code = [[((function()
		local p = require('hako.registry').get(%q)
		local e = require('hako.lock').entry_for(p, require('hako.lock').read())
		return e and e.branch or nil
	end)())]]
	return child.lua_get((code):format(name))
end

T_child['lock'] = MiniTest.new_set()

T_child['lock']['update は最新に進み lockfile も更新する。! では書き換えない'] = function()
	local fx = ensure_git_fixture()
	child.lua(('_G.lockfile = %q'):format(vim.fn.tempname() .. '/lock.json'))
	child.lua(('_G.url = %q'):format('file://' .. fx.origin))
	child_setup('{ { url = _G.url, name = "gitfix" } }', 'lockfile = _G.lockfile')
	eq(child_head('gitfix'), fx.sha1)
	-- lockfile が無い状態からの HakoUpdate が基線を作る
	child.cmd('HakoUpdate')
	local sha2 = fx.commit('v2')
	child.cmd('HakoUpdate')
	-- 最新に進み、lockfile も新しいバージョンで書き換わる
	eq(child_head('gitfix'), sha2)
	eq(child_lock_sha('gitfix'), sha2)
	-- bang の代わりに --no-lockfile-update フラグで lockfile を書き換えない
	child.lua([[local p = require('hako.registry').get('gitfix')
require('hako.lock').write({ [require('hako.store').url_to_relpath(p.url)] = { branch = 'main', sha = 'old' } })]])
	child.cmd('HakoUpdate --no-lockfile-update')
	eq(child_head('gitfix'), sha2)
	eq(child_lock_sha('gitfix'), 'old')
end

T_child['lock']['restore は lockfile のバージョンに戻す'] = function()
	local fx = ensure_git_fixture()
	child.lua(('_G.lockfile = %q'):format(vim.fn.tempname() .. '/lock.json'))
	child.lua(('_G.url = %q'):format('file://' .. fx.origin))
	child_setup('{ { url = _G.url, name = "gitfix" } }', 'lockfile = _G.lockfile')
	child.cmd('HakoUpdate')
	local sha2 = fx.commit('v2')
	child.cmd('HakoUpdate')
	eq(child_head('gitfix'), sha2)
	-- lockfile を古いバージョンに戻して restore すると、プラグインも戻る (ロールバック)
	child.lua(('_G.sha1 = %q'):format(fx.sha1))
	child.lua([[local p = require('hako.registry').get('gitfix')
require('hako.lock').write({ [require('hako.store').url_to_relpath(p.url)] = { branch = 'main', sha = _G.sha1 } })]])
	child.cmd('HakoRestore')
	eq(child_head('gitfix'), fx.sha1)
	-- restore 後も detached HEAD にならず、lockfile の branch に載ったまま
	eq(child.lua_get([[require('hako.git').head(require('hako.registry').get('gitfix').dir).branch]]), 'main')
end

T_child['lock']['lockfile を手で編集して固定/解除できる'] = function()
	local fx = ensure_git_fixture()
	local sha2 = fx.commit('v2')
	child.lua(('_G.lockfile = %q'):format(vim.fn.tempname() .. '/lock.json'))
	child.lua(('_G.url = %q'):format('file://' .. fx.origin))
	child_setup('{ { url = _G.url, name = "gitfix" } }', 'lockfile = _G.lockfile')
	-- HakoUpdate が lockfile を書く唯一のコマンド (基線を作る)
	child.cmd('HakoUpdate')
	local baseline = child_lock_sha('gitfix')
	-- lockfile から branch を消すと固定になり、restore で detached にできる
	child.lua([[local p = require('hako.registry').get('gitfix')
local e = require('hako.lock').entry_for(p, require('hako.lock').read())
require('hako.lock').write({ [require('hako.store').url_to_relpath(p.url)] = { sha = e.sha } })]])
	child.cmd('HakoRestore')
	eq(child.lua_get([[require('hako.git').head(require('hako.registry').get('gitfix').dir).branch]]), 'HEAD')
	-- 固定のままでは HakoUpdate は進めない
	child.cmd('HakoUpdate')
	eq(child_head('gitfix'), baseline)
	eq(child_lock_branch('gitfix'), vim.NIL)
	-- branch を戻せば追跡を再開する
	child.lua([[local p = require('hako.registry').get('gitfix')
local e = require('hako.lock').entry_for(p, require('hako.lock').read())
e.branch = 'main'
require('hako.lock').write({ [require('hako.store').url_to_relpath(p.url)] = e })]])
	child.cmd('HakoRestore')
	eq(child.lua_get([[require('hako.git').head(require('hako.registry').get('gitfix').dir).branch]]), 'main')
	child.cmd('HakoUpdate')
	eq(child_head('gitfix'), sha2)
end

T_child['lock']['lockfile があれば install もそのバージョンに入る'] = function()
	local fx = ensure_git_fixture()
	fx.commit('v2')
	child.lua(('_G.lockfile = %q'):format(vim.fn.tempname() .. '/lock.json'))
	child.lua(('_G.url = %q'):format('file://' .. fx.origin))
	child.lua(('_G.sha1 = %q'):format(fx.sha1))
	-- setup の前に古いバージョン (v1) を lockfile に書いておく
	child.lua([[require('hako.lock').init(_G.lockfile)]])
	child.lua([[require('hako.lock').write({ gitfix = _G.sha1 })]])
	child_setup('{ { url = _G.url, name = "gitfix" } }', 'lockfile = _G.lockfile')
	-- origin の HEAD は v2 だが、lockfile の v1 で入る
	eq(child_head('gitfix'), fx.sha1)
end

T_child['lock']['lockfile がバージョンの SSoT (install/update/restore)'] = function()
	local fx = ensure_git_fixture()
	local sha2 = fx.commit('v2')
	child.lua(('_G.lockfile = %q'):format(vim.fn.tempname() .. '/lock.json'))
	child.lua(('_G.url = %q'):format('file://' .. fx.origin))
	child.lua(('_G.sha1 = %q'):format(fx.sha1))
	child.lua([[require('hako.lock').init(_G.lockfile)]])
	-- lockfile に v1 を記録しておく (origin の HEAD は v2)
	child.lua([[require('hako.lock').write({
	[require('hako.store').url_to_relpath(_G.url)] = { branch = 'main', sha = _G.sha1 },
})]])
	child_setup('{ { url = _G.url, name = "gitfix" } }', 'lockfile = _G.lockfile')
	-- install は lockfile の SHA で入る
	eq(child_head('gitfix'), fx.sha1)
	-- HakoUpdate だけが branch (main) の最新に進めて lockfile を書き直す
	child.cmd('HakoUpdate')
	eq(child_head('gitfix'), sha2)
	eq(child_lock_sha('gitfix'), sha2)
	-- restore は lockfile 側に揃える (ロールバック)
	child.lua([[local p = require('hako.registry').get('gitfix')
require('hako.lock').write({ [require('hako.store').url_to_relpath(p.url)] = { branch = 'main', sha = _G.sha1 } })]])
	child.cmd('HakoRestore')
	eq(child_head('gitfix'), fx.sha1)
	eq(child.lua_get([[require('hako.git').head(require('hako.registry').get('gitfix').dir).branch]]), 'main')
end

T_child['lock']['HakoUpdate は branch 無し (固定) のエントリを進めない'] = function()
	local fx = ensure_git_fixture()
	child.lua(('_G.lockfile = %q'):format(vim.fn.tempname() .. '/lock.json'))
	child.lua(('_G.url = %q'):format('file://' .. fx.origin))
	child_setup('{ { url = _G.url, name = "gitfix" } }', 'lockfile = _G.lockfile')
	child.cmd('HakoUpdate')
	-- origin を進めておく。それでも固定によって進まないことの証明になる
	fx.commit('v2')
	-- lockfile から branch を消して固定にする
	child.lua([[local p = require('hako.registry').get('gitfix')
local e = require('hako.lock').entry_for(p, require('hako.lock').read())
require('hako.lock').write({ [require('hako.store').url_to_relpath(p.url)] = { sha = e.sha } })]])
	child.cmd('HakoRestore')
	eq(child.lua_get([[require('hako.git').head(require('hako.registry').get('gitfix').dir).branch]]), 'HEAD')
	local frozen = child_head('gitfix')
	child.cmd('HakoUpdate')
	eq(child_head('gitfix'), frozen)
	eq(child_lock_branch('gitfix'), vim.NIL)
end

T_child['health'] = MiniTest.new_set()

T_child['health']['問題がなければ error を報告しない'] = function()
	child_setup('{ { path = _G.fixture } }')
	child.lua([[
		_G.health_errors = {}
		local orig = vim.health.error
		vim.health.error = function(msg) table.insert(_G.health_errors, msg) end
		local ok, err = pcall(require('hako.health').check)
		vim.health.error = orig
		_G.health_ok = ok
		_G.health_err = tostring(err)
	]])
	eq(child.lua_get([[_G.health_ok]]), true)
	eq(child.lua_get([[_G.health_err]]), 'nil')
	eq(child.lua_get([[#_G.health_errors]]), 0)
end

T['統合テスト'] = T_child

return T
