local M = {}

local base_dir = nil

--- プラグイン置き場を初期化する
---@param base? string テストなどで置き場を差し替えたいときに渡す
---@return string
M.init = function(base)
	base_dir = base or vim.fs.joinpath(vim.fn.stdpath('data'), 'hako')
	vim.fn.mkdir(base_dir, 'p')
	return base_dir
end

---@return string
M.base = function()
	return base_dir
end

--- URL を保存先の相対パスにする。ホスト名以下をディレクトリにして所有者違いの同名を避ける
--- 例: https://github.com/nvim-treesitter/nvim-treesitter → github.com/nvim-treesitter/nvim-treesitter
---@param url string
---@return string
M.url_to_relpath = function(url)
	local p = url
	p = p:gsub('^https?://', ''):gsub('^ssh://', ''):gsub('^file://', ''):gsub('^git@', '')
	p = p:gsub('^/', '') -- file:///path を base 以下の相対パスにする
	p = p:gsub(':', '/') -- scp 風 git@github.com:owner/repo.git
	p = p:gsub('%.git$', '')
	return p
end

--- URL かパスの末尾からプラグイン名を取り出す
---@param url_or_path string
---@return string
M.plugin_name = function(url_or_path)
	local last = url_or_path:gsub('/+$', ''):gsub('\\+$', '')
	last = last:match('[^/\\]+$') or url_or_path
	return (last:gsub('%.git$', ''))
end

--- プラグインの実ディレクトリ。ローカルパスは in-place、URL は base 以下に展開する
---@param p { url?: string, path?: string }
---@return string
M.plugin_dir = function(p)
	if p.path then
		return vim.fs.normalize(vim.fn.expand(p.path))
	end
	return vim.fs.joinpath(base_dir, M.url_to_relpath(p.url))
end

return M
