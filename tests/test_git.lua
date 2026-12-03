-- lua/hako/git.lua のテスト
local git = require('hako.git')

local eq = MiniTest.expect.equality

local T = MiniTest.new_set()

T['git'] = MiniTest.new_set()

T['git']['is_repo は .git の有無を見る'] = function()
	eq(git.is_repo('/tmp'), false)
end

--- テスト用のローカルリポジトリを作る (ネットワーク不要)
local make_repo = function(dir, message)
	vim.fn.mkdir(dir, 'p')
	git.run({ 'git', 'init', '-b', 'main', dir })
	vim.fn.writefile({ message }, dir .. '/f.txt')
	git.run({ 'git', '-C', dir, 'add', '.' })
	git.run({
		'git', '-C', dir,
		'-c', 'user.email=hako@test', '-c', 'user.name=hako', '-c', 'commit.gpgsign=false',
		'commit', '-m', message,
	})
end

T['git']['head は short SHA と branch を返す'] = function()
	local dir = vim.fn.tempname() .. '-git'
	make_repo(dir, 'first')
	local head = git.head(dir)
	eq(head.branch, 'main')
	eq(#head.sha, 7)
	eq(#head.full, 40)
end

T['git']['head は git リポジトリでないと nil を返す'] = function()
	eq(git.head(vim.fn.tempname()), nil)
end

T['git']['clone はローカルのリポジトリを複製する'] = function()
	local origin = vim.fn.tempname() .. '-origin'
	make_repo(origin, 'first')
	local dest = vim.fn.tempname() .. '-dest'
	git.clone(origin, dest)
	eq(git.is_repo(dest), true)
	eq(git.head(dest).branch, 'main')
end

T['git']['checkout は SHA に移動でき、branch 指定なら載ったままになる'] = function()
	local dir = vim.fn.tempname() .. '-git'
	make_repo(dir, 'first')
	local sha1 = git.head_sha(dir)
	vim.fn.writefile({ 'second' }, dir .. '/f.txt')
	git.run({ 'git', '-C', dir, 'add', '.' })
	git.run({
		'git', '-C', dir,
		'-c', 'user.email=hako@test', '-c', 'user.name=hako', '-c', 'commit.gpgsign=false',
		'commit', '-m', 'second',
	})
	-- SHA への直接 checkout は detached HEAD になる
	git.checkout(dir, sha1)
	eq(git.head(dir).branch, 'HEAD')
	-- branch 指定付きなら branch に載ったまま
	git.checkout(dir, sha1, 'main')
	eq(git.head(dir).branch, 'main')
	eq(git.head(dir).full, sha1)
end

T['git']['run は失敗時にエラーを投げる'] = function()
	local dir = vim.fn.tempname()
	local ok, err = pcall(git.run, { 'git', '-C', dir, 'status' })
	eq(ok, false)
	eq(tostring(err):find('hako:', 1, true) ~= nil, true)
end

return T
