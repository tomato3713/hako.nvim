-- lua/hako/lock.lua のテスト
local lock = require('hako.lock')
local spec_mod = require('hako.spec')
local store = require('hako.store')

local eq = MiniTest.expect.equality

local T = MiniTest.new_set()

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

T['lock']['固定エントリ (branch 無し) の entry_for は branch を持たない'] = function()
	lock.write({ ['github.com/o/r'] = { sha = string.rep('c', 40) } })
	local p = spec_mod.normalize('https://github.com/o/r')
	local entry = lock.entry_for(p, lock.read())
	eq(entry.sha, string.rep('c', 40))
	eq(entry.branch, nil)
end

T['lock']['renovate_manager は lockfile を解析するパターンを返す'] = function()
	local manager = lock.renovate_manager()
	eq(manager.file_pattern:find('lock', 1, true) ~= nil, true)
	eq(manager.match_string:find('depName', 1, true) ~= nil, true)
end

return T
