-- テストはこのリポジトリと mini.nvim だけを読み込む。ユーザー設定に左右されないようにする
-- 実行: hako.nvim/ で `make test`
vim.opt.rtp:prepend(vim.fn.getcwd())

local mini_path = vim.fs.joinpath(vim.fn.getcwd(), 'tests', '.deps', 'mini.nvim')
if vim.fn.isdirectory(mini_path) == 0 then
	-- git clone は親ディレクトリも作ってくれる
	local repo = 'https://github.com/nvim-mini/mini.nvim'
	vim.fn.system({ 'git', 'clone', '--filter=blob:none', '--depth', '1', repo, mini_path })
end
vim.opt.rtp:append(mini_path)

-- 子プロセスでは不要。テストを走らせる親プロセスでだけ有効にする
if #vim.api.nvim_list_uis() == 0 then
	require('mini.test').setup()
end
