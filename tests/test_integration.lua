-- 統合テスト: 子プロセスで :Hako* を実行する

local eq = MiniTest.expect.equality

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

return T_child
