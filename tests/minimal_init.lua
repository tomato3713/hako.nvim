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

-- :HakoGraph の依存モジュール。手元に worktree があればそれを優先する
local repo_root = vim.fs.dirname(vim.fn.getcwd())
local graph_path = vim.fs.joinpath(repo_root, 'graph.nvim')
if vim.fn.isdirectory(graph_path) == 0 then
	graph_path = vim.fs.joinpath(vim.fn.getcwd(), 'tests', '.deps', 'graph.nvim')
	if vim.fn.isdirectory(graph_path) == 0 then
		local repo = 'https://github.com/tomato3713/graph.nvim'
		vim.fn.system({ 'git', 'clone', '--filter=blob:none', '--depth', '1', repo, graph_path })
	end
end
vim.opt.rtp:append(graph_path)

-- 子プロセスでは不要。テストを走らせる親プロセスでだけ有効にする
if #vim.api.nvim_list_uis() == 0 then
	require('mini.test').setup()
end
