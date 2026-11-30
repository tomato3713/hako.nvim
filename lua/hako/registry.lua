local M = {}

M.by_name = {}
M.list = {}

--- 台帳を空にする
M.clear = function()
	M.by_name = {}
	M.list = {}
end

--- 正規化済み plugin を台帳に登録する。重複名は登録せずエラーを返す
---@param p table
---@return boolean ok
---@return string|nil err
M.add = function(p)
	if M.by_name[p.name] then
		return false, ('hako: プラグイン名 %s が重複しています (%s)。name で別名を指定してください'):format(p.name, p.url or p.path)
	end
	M.by_name[p.name] = p
	table.insert(M.list, p)
	return true
end

---@param name string
---@return table|nil
M.get = function(name)
	return M.by_name[name]
end

--- depends が実在する名前か検査する。不明な名前を持つプラグインは壊れ扱いにする
---@return string|nil err
M.validate_deps = function()
	local err = nil
	for _, p in ipairs(M.list) do
		for _, dep in ipairs(p.depends) do
			if not M.by_name[dep] then
				p.broken = true
				err = ('hako: %s の depends に存在しないプラグイン %s があります'):format(p.name, dep)
			end
		end
	end
	return err
end

--- lazy.source (on_source 相当) の逆引きを作る。待ち側 → 待たれる側
---@return string|nil err
M.link_sources = function()
	local err = nil
	for _, p in ipairs(M.list) do
		if p.lazy then
			for _, target in ipairs(p.lazy.source) do
				local t = M.by_name[target]
				if not t then
					p.broken = true
					err = ('hako: %s の lazy.source に存在しないプラグイン %s があります'):format(p.name, target)
				else
					table.insert(t.loaded_by, p.name)
				end
			end
		end
	end
	return err
end

return M
