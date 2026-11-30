local git = require('hako.git')
local store = require('hako.store')

local M = {}

local path_override = nil

--- lockfile の場所。setup({ lockfile = ... }) で差し替えられる (テスト用)
---@param path? string
M.init = function(path)
	path_override = path
end

---@return string
M.path = function()
	return path_override or vim.fs.joinpath(vim.fn.stdpath('config'), 'hako-lock.json')
end

--- lockfile を読む。無い・空・壊れている場合は nil
---@return table|nil
M.read = function()
	local file = io.open(M.path(), 'r')
	if not file then
		return nil
	end
	local content = file:read('*a')
	file:close()
	if not content or vim.trim(content) == '' then
		return nil
	end
	local ok, data = pcall(vim.json.decode, content)
	if not ok or type(data) ~= 'table' then
		vim.notify(('hako: lockfile %s を読めませんでした'):format(M.path()), vim.log.levels.WARN)
		return nil
	end
	return data
end

--- プラグインに対応する lockfile エントリを返す。
--- v2 はリポジトリパス (github.com/owner/repo) 基準。旧形式 (v1: プラグイン名基準) も読める
---@param p table
---@param locked? table
---@return { branch?: string, sha: string }|nil
M.entry_for = function(p, locked)
	if not locked then
		return nil
	end
	local entry = p.url and locked[store.url_to_relpath(p.url)] or nil
	if entry == nil then
		entry = locked[p.name] -- 旧形式 (v1)
	end
	if entry == nil then
		return nil
	end
	if type(entry) == 'string' then
		-- 旧形式: 値は SHA のみ
		return { sha = entry }
	end
	return entry
end

--- リポジトリパス → { branch, sha } を書き出す。キーのソートは git diff を安定させるため。
--- 1 エントリ 1 行で出力するのは Renovate の custom manager (default.json) が解析するため
---@param entries table { [リポジトリパス]: { branch?: string, sha: string } }
M.write = function(entries)
	local keys = vim.tbl_keys(entries)
	table.sort(keys)
	local lines = { '{' }
	for i, key in ipairs(keys) do
		local entry = entries[key]
		if type(entry) == 'string' then
			entry = { sha = entry } -- 旧形式 (値が SHA 文字列) も受け付ける
		end
		local comma = i < #keys and ',' or ''
		local value
		if entry.branch then
			value = ('{ "branch": %s, "sha": %s }'):format(vim.json.encode(entry.branch), vim.json.encode(entry.sha))
		else
			value = ('{ "sha": %s }'):format(vim.json.encode(entry.sha))
		end
		table.insert(lines, ('  %s: %s%s'):format(vim.json.encode(key), value, comma))
	end
	table.insert(lines, '}')
	-- テストなどで親ディレクトリがまだ無いこともある
	vim.fn.mkdir(vim.fs.dirname(M.path()), 'p')
	vim.fn.writefile(lines, M.path())
end

--- spec.rev を SHA で固定しているプラグインについて、lockfile の記録との
--- 食い違いを検査する。ブランチ・タグ固定は移動する前提なので対象外
---@param list table registry.list
---@return string[] warnings
M.check_conflicts = function(list)
	local locked = M.read()
	if not locked then
		return {}
	end
	local warnings = {}
	for _, p in ipairs(list) do
		local entry = M.entry_for(p, locked)
		if p.url and p.rev and git.is_sha(p.rev) and entry then
			if entry.sha:lower() ~= p.rev:lower() then
				table.insert(warnings, ('spec.rev と lockfile が一致しません: %s (spec: %s, lock: %s) - :HakoLock で lockfile を更新してください'):format(p.name, p.rev:sub(1, 7), entry.sha:sub(1, 7)))
			end
		end
	end
	return warnings
end

return M
