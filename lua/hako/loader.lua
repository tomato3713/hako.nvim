local registry = require('hako.registry')

local M = {}

--- プラグインがインストール済み (ディレクトリが実在) か
---@param p table
---@return boolean
M.is_installed = function(p)
	return vim.uv.fs_stat(p.dir) ~= nil
end

--- rtp に含まれているか。文字列比較の誤爆を避けるため正規化して比べる
---@param p table
---@return boolean
M.activated = function(p)
	local norm = vim.fs.normalize(p.dir)
	for _, entry in ipairs(vim.split(vim.api.nvim_get_option_value('runtimepath', { scope = 'global' }), ',')) do
		if entry ~= '' and vim.fs.normalize(entry) == norm then
			return true
		end
	end
	return false
end

--- runtimepath へ追加・削除
---@param p table
M.activate = function(p)
	if not M.activated(p) then
		vim.opt.runtimepath:append(p.dir)
	end
end

---@param p table
M.deactivate = function(p)
	if M.activated(p) then
		vim.opt.runtimepath:remove(p.dir)
	end
end

--- plugin/ 配下のスクリプトを辞書順で集める
---@param p table
---@return string[]
M.plugin_files = function(p)
	local root = vim.fs.joinpath(p.dir, 'plugin')
	if not vim.uv.fs_stat(root) then
		return {}
	end
	local files = {}
	for rel, typ in vim.fs.dir(root, { depth = 100 }) do
		if typ == 'file' and (rel:match('%.vim$') or rel:match('%.lua$')) then
			table.insert(files, vim.fs.joinpath(root, rel))
		end
	end
	table.sort(files)
	return files
end

--- plugin/ のスクリプトを読み込む。エラーは読み込みを止めない (1 プラグインの不具合で起動全体を壊さない)
---@param p table
M.source_plugin_files = function(p)
	for _, file in ipairs(M.plugin_files(p)) do
		local ok, err = pcall(vim.cmd, { cmd = 'source', args = { file } })
		if not ok then
			vim.notify(('hako: %s の読み込みに失敗: %s'):format(file, err), vim.log.levels.ERROR)
			p.load_error = tostring(err)
		end
	end
end

--- doc/ に txt があるのに tags が無い・古いときだけ helptags を作り直す
--- タグはヘルプ検索に必須なので、起動時と install/update 後に行う
---@param p table
---@return boolean 作り直したか
M.ensure_helptags = function(p)
	local doc = vim.fs.joinpath(p.dir, 'doc')
	if not vim.uv.fs_stat(doc) then
		return false
	end
	local tags_path = vim.fs.joinpath(doc, 'tags')
	local has_txt = false
	local stale = false
	local tags_stat = vim.uv.fs_stat(tags_path)
	for name in vim.fs.dir(doc) do
		if name:match('%.txt$') then
			has_txt = true
			if tags_stat then
				local st = vim.uv.fs_stat(vim.fs.joinpath(doc, name))
				if st and st.mtime.sec > tags_stat.mtime.sec then
					stale = true
				end
			end
		end
	end
	if not has_txt or (tags_stat and not stale) then
		return false
	end
	vim.cmd({ cmd = 'helptags', args = { doc } })
	return true
end

--- 起動後に呼び、インストール済みプラグインをすべて rtp に載せる。
--- 起動時の plugin/ スキャンは終わっているので遅延は保たれ、:h でヘルプが読める
M.activate_installed = function()
	for _, p in ipairs(registry.list) do
		if not p.broken and M.is_installed(p) then
			M.activate(p)
		end
	end
end

--- プラグインが提供する lua モジュールの require キャッシュを外す (reload 用)
---@param p table
M.clear_lua_cache = function(p)
	local lua_dir = vim.fs.joinpath(p.dir, 'lua')
	if not vim.uv.fs_stat(lua_dir) then
		return
	end
	for entry in vim.fs.dir(lua_dir) do
		local root = entry:match('^(.*)%.lua$') or entry
		for name in pairs(package.loaded) do
			if name == root or name:sub(1, #root + 1) == root .. '.' then
				package.loaded[name] = nil
			end
		end
	end
end

--- 1 プラグインを読み込む (依存解決はしない)
---@param p table
---@param reason string 読み込みのきっかけ。status 表示に使う
---@param opts? { source?: boolean } source=false なら plugin/ を読まない (eager は起動時に本体が読む)
M.load_plugin = function(p, reason, opts)
	if p.loaded then
		return
	end
	if not M.is_installed(p) then
		vim.notify(('hako: %s はインストールされていません (:HakoInstall)'):format(p.name), vim.log.levels.ERROR)
		p.broken = true
		return
	end
	p.loaded = true
	p.reason = reason
	local t0 = vim.uv.hrtime()
	M.activate(p)
	if not (opts and opts.source == false) then
		M.source_plugin_files(p)
	end
	if p.conf then
		local ok, err = pcall(p.conf)
		if not ok then
			vim.notify(('hako: %s の conf でエラー: %s'):format(p.name, err), vim.log.levels.ERROR)
			p.load_error = tostring(err)
		end
	end
	p.load_ms = (vim.uv.hrtime() - t0) / 1e6
	M.ensure_helptags(p)
end

--- 依存 (depends) と source 待ち (loaded_by) を先に読んでから target を読む
---@param target table|string プラグインオブジェクトか名前
---@param reason? string
---@param opts? { source?: boolean }
M.load = function(target, reason, opts)
	local p = type(target) == 'table' and target or registry.get(target)
	if not p then
		vim.notify(('hako: プラグイン %s は登録されていません'):format(tostring(target)), vim.log.levels.ERROR)
		return
	end
	if p.broken then
		return
	end
	local stack = {}
	local function load_inner(pl, why)
		-- 読み込み済み・読み込み中 (祖先) は何もしない。
		-- depends と lazy.source が同じ関係を二重に指すと循環になるが、
		-- 依存優先の深さ順で決まった順に読めるため、エラーにはしない
		-- (循環そのものは :HakoGraph で可視化する)
		if pl.loaded or stack[pl.name] then
			return
		end
		stack[pl.name] = true
		for _, dep in ipairs(pl.depends) do
			local dep_plugin = registry.get(dep)
			if dep_plugin then
				load_inner(dep_plugin, 'dep:' .. pl.name)
			end
		end
		-- on_source 相当: pl を読む前に、pl を待っていた側を先に読む
		for _, waiter in ipairs(pl.loaded_by) do
			local waiter_plugin = registry.get(waiter)
			if waiter_plugin then
				load_inner(waiter_plugin, 'source:' .. pl.name)
			end
		end
		-- source=false は eager を起動時の runtime スキャンに任せる指定。lazy な依存はここで読む
		M.load_plugin(pl, why, pl.is_lazy and nil or opts)
		stack[pl.name] = nil
	end
	load_inner(p, reason or 'manual')
end

return M
