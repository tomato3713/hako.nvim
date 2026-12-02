local M = {}

--- git を引数配列で実行して終了を待つ。シェルを介さないのは Windows でも動かすため
---@param args string[]
---@param opts? { cwd?: string }
---@return string stdout
M.run = function(args, opts)
	opts = opts or {}
	local res = vim.system(args, { cwd = opts.cwd, text = true }):wait()
	if res.code ~= 0 then
		error(('hako: `%s` が失敗しました (code=%d)\n%s'):format(table.concat(args, ' '), res.code, res.stderr or ''))
	end
	return res.stdout or ''
end

--- dir が git リポジトリ (クローン済み) か
---@param dir string
---@return boolean
M.is_repo = function(dir)
	return vim.uv.fs_stat(vim.fs.joinpath(dir, '.git')) ~= nil
end

---@param url string
---@param dir string
M.clone = function(url, dir)
	vim.fn.mkdir(vim.fs.dirname(dir), 'p')
	-- --filter=blob:none で履歴の blob を後回しにし、SHA 指定でもチェックアウト時に取得できる
	M.run({ 'git', 'clone', '--filter=blob:none', url, dir })
end

---@param dir string
---@param rev string SHA / タグ / ブランチ
---@param branch? string 指定時は -B でブランチに載せたままチェックアウトする。
--- SHA への直接 checkout は detached HEAD になり、lockfile に branch を記録できなくなるため
M.checkout = function(dir, rev, branch)
	if branch then
		M.run({ 'git', '-C', dir, 'checkout', '-B', branch, rev })
	else
		M.run({ 'git', '-C', dir, 'checkout', rev })
	end
end

---@param dir string
M.fetch = function(dir)
	M.run({ 'git', '-C', dir, 'fetch', '--tags', '--prune', 'origin' })
end

--- 現在の HEAD 情報を返す。空リポジトリなど失敗時は nil
---@param dir string
---@return { sha?: string, full?: string, branch?: string }|nil
M.head = function(dir)
	local ok, full = pcall(M.run, { 'git', '-C', dir, 'rev-parse', 'HEAD' })
	if not ok then
		return nil
	end
	local sha = vim.trim(M.run({ 'git', '-C', dir, 'rev-parse', '--short', 'HEAD' }))
	local branch = vim.trim(M.run({ 'git', '-C', dir, 'rev-parse', '--abbrev-ref', 'HEAD' }))
	return { sha = sha, full = vim.trim(full), branch = branch }
end

--- 現在の HEAD の完全な SHA。lockfile への記録に使う
---@param dir string
---@return string
M.head_sha = function(dir)
	return vim.trim(M.run({ 'git', '-C', dir, 'rev-parse', 'HEAD' }))
end

return M
