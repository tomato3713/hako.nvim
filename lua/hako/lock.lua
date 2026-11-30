local git = require('hako.git')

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
---@return table|nil { [plugin name] = sha }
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

--- 名前 → SHA の対応を書き出す。キーをソートするのは git diff を安定させるため
---@param revs table { [plugin name] = sha }
M.write = function(revs)
	local names = vim.tbl_keys(revs)
	table.sort(names)
	local lines = { '{' }
	for i, name in ipairs(names) do
		local comma = i < #names and ',' or ''
		table.insert(lines, ('  %s: %s%s'):format(vim.json.encode(name), vim.json.encode(revs[name]), comma))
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
		if p.url and p.rev and git.is_sha(p.rev) and locked[p.name] then
			if locked[p.name]:lower() ~= p.rev:lower() then
				table.insert(warnings, ('spec.rev と lockfile が一致しません: %s (spec: %s, lock: %s) - :HakoLock で lockfile を更新してください'):format(p.name, p.rev:sub(1, 7), locked[p.name]:sub(1, 7)))
			end
		end
	end
	return warnings
end

return M
