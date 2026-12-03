-- lua/hako/spec.lua のテスト
local spec_mod = require('hako.spec')

local eq = MiniTest.expect.equality

local T = MiniTest.new_set()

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

T['spec']['name を明示できる'] = function()
	local p = spec_mod.normalize({ url = 'https://github.com/x/y', name = 'z' })
	eq(p.name, 'z')
end

T['spec']['lazy にテーブルを渡すと cmd になる'] = function()
	local p = spec_mod.normalize({ url = 'https://github.com/x/y', lazy = { cmd = 'X' } })
	eq(p.lazy.cmd, { 'X' })
	eq(p.is_lazy, true)
end

return T
