local git = require('hako.git')
local store = require('hako.store')

local M = {}

-- lockfile 1 行のフォーマット定義。writer (:HakoLock) と Renovate プリセット
-- (lua/hako/renovate.lua → default.json) の唯一の定義源。
--   key     : JSON のキー
--   group   : Renovate のキャプチャグループ名。無いフィールドは正規表現に入らない
--   pattern : Renovate 正規表現 (RE2) での値のパターン
--   optional: writer が省略できる (例: detached HEAD では branch を書かない)
--   ※ branch は writer には optional だが、group を持つため Renovate の
--     解析対象には含まれる (branch 無しの行は Renovate の対象外)
M.FIELDS = {
	{ key = 'branch', group = 'currentValue', pattern = '[^"]+', optional = true },
	{ key = 'sha', group = 'currentDigest', pattern = '[0-9a-f]{40}' },
}

M.LOCKFILE_NAME = 'hako-lock.json'

local path_override = nil

--- lockfile の場所。setup({ lockfile = ... }) で差し替えられる (テスト用)
---@param path? string
M.init = function(path)
	path_override = path
end

---@return string
M.path = function()
	return path_override or vim.fs.joinpath(vim.fn.stdpath('config'), M.LOCKFILE_NAME)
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
--- 1 エントリ 1 行で出力するのは Renovate の custom manager (default.json) が解析するため。
--- 行の構造は M.FIELDS から組み立てる (フォーマットの定義はそこにしかない)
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
		local values = {}
		for _, f in ipairs(M.FIELDS) do
			local v = entry[f.key]
			if v ~= nil then
				table.insert(values, ('%s: %s'):format(vim.json.encode(f.key), vim.json.encode(v)))
			elseif not f.optional then
				error(('hako: lockfile エントリ %s に必須の %s がありません'):format(key, f.key))
			end
		end
		local comma = i < #keys and ',' or ''
		table.insert(lines, ('  %s: { %s }%s'):format(vim.json.encode(key), table.concat(values, ', '), comma))
	end
	table.insert(lines, '}')
	-- テストなどで親ディレクトリがまだ無いこともある
	vim.fn.mkdir(vim.fs.dirname(M.path()), 'p')
	vim.fn.writefile(lines, M.path())
end

--- Renovate (default.json) の lockfile マネージャー定義。行フォーマットは M.FIELDS から生成する
---@return { file_pattern: string, match_string: string }
M.renovate_manager = function()
	local file_pattern = ('/(^|/)%s/$/'):format(M.LOCKFILE_NAME:gsub('%.', '\\.'))
	local fields = {}
	for _, f in ipairs(M.FIELDS) do
		if f.group then
			table.insert(fields, ('"%s"\\s*:\\s*"(?<%s>%s)"'):format(f.key, f.group, f.pattern))
		end
	end
	local match_string = ('"github\\.com/(?<depName>[^/@]+/[^"]+)"\\s*:\\s*\\{\\s*%s\\s*\\}'):format(table.concat(fields, '\\s*,\\s*'))
	return { file_pattern = file_pattern, match_string = match_string }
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
				table.insert(warnings, ('spec.rev と lockfile が一致しません: %s (spec: %s, lock: %s) - :HakoUpdate で spec.rev に合わせてください'):format(p.name, p.rev:sub(1, 7), entry.sha:sub(1, 7)))
			end
		end
	end
	return warnings
end

return M
