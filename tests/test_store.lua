-- lua/hako/store.lua のテスト
local store = require('hako.store')

local eq = MiniTest.expect.equality

local T = MiniTest.new_set()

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

T['store']['file:// や ssh URL も保存先パスにできる'] = function()
	eq(store.url_to_relpath('file:///home/user/my-plugin'), 'home/user/my-plugin')
	eq(store.url_to_relpath('ssh://git@github.com/o/r.git'), 'github.com/o/r')
end

T['store']['plugin_name は .git 拡張子を除く'] = function()
	eq(store.plugin_name('https://github.com/o/r.git'), 'r')
end

T['store']['plugin_dir は URL を base 以下に展開する'] = function()
	store.init(vim.fn.tempname())
	local p = { url = 'https://github.com/o/r' }
	eq(store.plugin_dir(p), vim.fs.joinpath(store.base(), 'github.com/o/r'))
end

return T
