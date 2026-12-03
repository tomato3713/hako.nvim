-- lua/hako/renovate.lua のテスト

local eq = MiniTest.expect.equality

local T = MiniTest.new_set()

T['renovate'] = MiniTest.new_set()

T['renovate']['default.json は renovate.lua の生成物と一致する (SSoT)'] = function()
	-- default.json を手で編集したらこのテストが落ちる。変更は lua/hako/renovate.lua
	-- (lockfile の行フォーマットは lock.lua の M.FIELDS) を変えて
	-- scripts/gen-renovate.lua で再生成する
	local renovate = require('hako.renovate')
	local actual = table.concat(vim.fn.readfile(vim.fn.getcwd() .. '/default.json'), '\n')
	eq(renovate.render(), actual)
end


return T
