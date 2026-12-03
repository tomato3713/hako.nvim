-- lua/hako/registry.lua のテスト
local registry = require('hako.registry')
local spec_mod = require('hako.spec')

local eq = MiniTest.expect.equality

local T = MiniTest.new_set()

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

T['registry']['validate_deps は未登録の depends で broken になる'] = function()
	registry.add(spec_mod.normalize({ url = 'https://a/one', depends = 'missing' }))
	local err = registry.validate_deps()
	eq(err:find('存在しない', 1, true) ~= nil, true)
	eq(registry.get('one').broken, true)
end

T['registry']['validate_deps は全員登録済みならエラーにならない'] = function()
	registry.add(spec_mod.normalize('https://a/one'))
	registry.add(spec_mod.normalize({ url = 'https://a/two', depends = 'one' }))
	eq(registry.validate_deps(), nil)
	eq(registry.get('two').broken, false)
end

T['registry']['link_sources の未登録 target で broken になる'] = function()
	registry.add(spec_mod.normalize({ url = 'https://a/x', lazy = { source = 'missing' } }))
	local err = registry.link_sources()
	eq(err:find('存在しない', 1, true) ~= nil, true)
	eq(registry.get('x').broken, true)
end

T['registry']['get は未登録なら nil を返す'] = function()
	eq(registry.get('nope'), nil)
end

return T
