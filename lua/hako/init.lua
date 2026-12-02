local loader = require('hako.loader')
local lazy = require('hako.lazy')
local lock = require('hako.lock')
local registry = require('hako.registry')
local spec_mod = require('hako.spec')
local status = require('hako.status')
local store = require('hako.store')

local M = {}

local git = require('hako.git')
local augroup = vim.api.nvim_create_augroup('hako', { clear = true })
local commands_registered = false

--- spec ファイルの置き場所。ここが唯一の定義源で、default_spec_modules の
--- スキャンと Renovate プリセット (lua/hako/renovate.lua → default.json) の
--- fileMatch がここから派生する
M.SPEC_GLOB = 'lua/spec/*.lua'

--- spec ファイル (M.SPEC_GLOB) のモジュール名を rtp から集める
---@return string[]
local default_spec_modules = function()
	local modules = {}
	local seen = {}
	for _, file in ipairs(vim.api.nvim_get_runtime_file(M.SPEC_GLOB, true)) do
		local name = vim.fs.basename(file):gsub('%.lua$', '')
		if not seen[name] then
			seen[name] = true
			table.insert(modules, 'spec.' .. name)
		end
	end
	table.sort(modules)
	return modules
end

--- spec を収集して正規化し、台帳に登録する
---@param opts table
local build_registry = function(opts)
	registry.clear()
	local raws = {}
	for _, raw in ipairs(opts.plugins or {}) do
		spec_mod.collect_specs(raw, raws)
	end
	for _, mod in ipairs(opts.spec or default_spec_modules()) do
		local ok, value = pcall(require, mod)
		if not ok then
			vim.notify(('hako: spec ファイル %s を読めません: %s'):format(mod, value), vim.log.levels.ERROR)
		else
			local ok2, err = pcall(spec_mod.collect_specs, value, raws)
			if not ok2 then
				vim.notify(('hako: %s: %s'):format(mod, err), vim.log.levels.ERROR)
			end
		end
	end
	local errors = {}
	for i, raw in ipairs(raws) do
		local ok, p = pcall(spec_mod.normalize, raw)
		if not ok then
			table.insert(errors, ('hako: spec[%d]: %s'):format(i, p))
		else
			local added, err = registry.add(p)
			if not added then
				table.insert(errors, err)
			end
		end
	end
	local err = registry.validate_deps() or registry.link_sources()
	if err then
		table.insert(errors, err)
	end
	for _, e in ipairs(errors) do
		vim.notify(e, vim.log.levels.ERROR)
	end
end

--- build フック: install/update の後で走る。Ex コマンドとして実行するので Windows でも同じ書き方が使える。
--- コマンドを定義しているのは plugin/ なので、未読み込みなら一時的に読める状態にする
---@param p table
M.run_build = function(p)
	if not p.build then
		return
	end
	local restore = not p.loaded and not loader.activated(p)
	if not p.loaded then
		loader.activate(p)
		loader.source_plugin_files(p)
	end
	local ok, err
	if type(p.build) == 'function' then
		ok, err = pcall(p.build)
	else
		ok, err = pcall(vim.cmd, p.build)
	end
	if not ok then
		vim.notify(('hako: %s の build でエラー: %s'):format(p.name, err), vim.log.levels.ERROR)
	end
	if restore then
		loader.deactivate(p)
	end
end

--- 1 プラグインをクローンして rev を固定し、build とヘルプタグを整える
---@param p table
---@param locked? table lockfile の内容 { [name] = sha }
local install_one = function(p, locked)
	git.clone(p.url, p.dir)
	-- lockfile がバージョンの SSoT。記録があるときは spec.rev より優先して
	-- どのマシンでも同じ版を再現する。記録が無いときだけ spec.rev / 最新を使う
	local entry = locked and lock.entry_for(p, locked) or nil
	local rev = (entry and entry.sha) or p.rev
	if rev then
		git.checkout(p.dir, rev, entry and entry.branch or nil)
	end
	-- 起動後の :HakoInstall ならすぐ rtp に載せる。起動中は VimEnter 後にまとめて載る
	if vim.v.vim_did_enter == 1 then
		loader.activate(p)
	end
	M.run_build(p)
	loader.ensure_helptags(p)
	vim.notify(('hako: installed %s'):format(p.name))
end

--- プラグインをインストールする。未指定なら未インストールの URL プラグインすべて
---@param names? string[]
M.install = function(names)
	local list = {}
	if names and #names > 0 then
		for _, name in ipairs(names) do
			local p = registry.get(name)
			if not p then
				vim.notify(('hako: プラグイン %s は登録されていません'):format(name), vim.log.levels.WARN)
			else
				table.insert(list, p)
			end
		end
	else
		for _, p in ipairs(registry.list) do
			if p.url and not p.broken and not loader.is_installed(p) then
				table.insert(list, p)
			end
		end
	end
	local locked = #list > 0 and lock.read() or nil
	for _, p in ipairs(list) do
		if p.path then
			vim.notify(('hako: %s はローカルパスなのでインストールは不要です'):format(p.name), vim.log.levels.WARN)
		elseif loader.is_installed(p) then
			vim.notify(('hako: %s はインストール済みです (更新は :HakoUpdate)'):format(p.name))
		else
			local ok, err = pcall(install_one, p, locked)
			if not ok then
				p.broken = true
				vim.notify(('hako: %s のインストールに失敗: %s'):format(p.name, err), vim.log.levels.ERROR)
			end
		end
	end
end

--- インストール済み URL プラグインの現在のバージョンを集めて lockfile に書き込む
---@return table entries
---@return string[] skipped
local write_lockfile = function()
	local entries, skipped = {}, {}
	for _, p in ipairs(registry.list) do
		if p.url and not p.broken and loader.is_installed(p) then
			local ok, head = pcall(git.head, p.dir)
			if ok and head then
				local branch = head.branch ~= 'HEAD' and head.branch or nil
				if not branch then
					-- restore などで detached HEAD になっている。Renovate の比較先を
					-- 失わないよう、前回の lockfile に記録があればブランチを引き継ぐ
					local prev = lock.read()
					local prev_entry = prev and lock.entry_for(p, prev) or nil
					branch = prev_entry and prev_entry.branch or nil
				end
				entries[store.url_to_relpath(p.url)] = {
					branch = branch,
					sha = head.full or head.sha,
				}
			else
				table.insert(skipped, p.name)
			end
		end
	end
	lock.write(entries)
	return entries, skipped
end

--- URL プラグインを最新に更新し、lockfile を書き直す。
--- spec の rev があるプラグインはその rev に追従する。
--- bang では lockfile を書き換えない。試して駄目なら :HakoRestore で戻せる
---@param names? string[] nil なら全 URL プラグイン
---@param no_lock? boolean
M.update = function(names, no_lock)
	local list = {}
	if names and #names > 0 then
		for _, name in ipairs(names) do
			local p = registry.get(name)
			if not p then
				vim.notify(('hako: プラグイン %s は登録されていません'):format(name), vim.log.levels.WARN)
			else
				table.insert(list, p)
			end
		end
	else
		for _, p in ipairs(registry.list) do
			if p.url and not p.broken then
				table.insert(list, p)
			end
		end
	end
	local ok_n = 0
	local failed = {}
	for _, p in ipairs(list) do
		if not loader.is_installed(p) then
			vim.notify(('hako: %s は未インストールです (:HakoInstall)'):format(p.name), vim.log.levels.WARN)
		else
			local ok, err = pcall(function()
				if p.rev then
					git.fetch(p.dir)
					git.checkout(p.dir, p.rev)
					-- rev がブランチのときだけ追跡先まで進める。SHA・タグは checkout で十分
					if git.is_branch(p.dir, p.rev) then
						git.run({ 'git', '-C', p.dir, 'merge', '--ff-only', 'origin/' .. p.rev })
					end
				else
					git.fetch(p.dir)
					local head = git.head(p.dir)
					-- 過去の restore などで detached HEAD になっていることがあるため、その場合はまずブランチへ戻す
					if head and head.branch ~= 'HEAD' then
						git.pull(p.dir)
					else
						local default = git.default_branch(p.dir)
						git.run({ 'git', '-C', p.dir, 'checkout', '-B', default, 'origin/' .. default })
					end
				end
			end)
			if ok then
				M.run_build(p)
				loader.ensure_helptags(p)
				ok_n = ok_n + 1
			else
				table.insert(failed, ('%s: %s'):format(p.name, err))
			end
		end
	end
	local summary = ('hako: updated %d/%d'):format(ok_n, #list)
	if #failed > 0 then
		summary = summary .. '\n' .. table.concat(failed, '\n')
	end
	if not no_lock and #list > 0 then
		local ok, revs, skipped = pcall(write_lockfile)
		if ok then
			summary = summary
				.. ('\nlockfile を更新しました (%d 件%s)'):format(vim.tbl_count(revs), #skipped > 0 and (', 読めず ' .. #skipped .. ' 件') or '')
		else
			summary = summary .. '\nlockfile を書き込めませんでした: ' .. tostring(revs)
		end
	end
	vim.notify(summary)
end

--- インストール済み URL プラグインの現在のバージョンを lockfile に書き出す
M.lock = function()
	local revs, skipped = write_lockfile()
	local msg = ('hako: %d 件を lockfile に書き出しました (%s)'):format(vim.tbl_count(revs), lock.path())
	if #skipped > 0 then
		msg = msg .. '\n読めなかった: ' .. table.concat(skipped, ', ')
	end
	vim.notify(msg)
end

--- インストール済みプラグインを lockfile のバージョンに揃える。
--- lockfile がバージョンの SSoT なので spec.rev があるプラグインも対象になる。
--- 別マシンで dotfiles を pull した後や、更新の取り消し (ロールバック) に使う
---@param names? string[] nil なら全 URL プラグイン
M.restore = function(names)
	local locked = lock.read()
	if not locked then
		vim.notify('hako: lockfile がありません (:HakoLock で作成できます)', vim.log.levels.WARN)
		return
	end
	local targets = {}
	if names and #names > 0 then
		for _, name in ipairs(names) do
			local p = registry.get(name)
			if not p then
				vim.notify(('hako: プラグイン %s は登録されていません'):format(name), vim.log.levels.WARN)
			else
				table.insert(targets, p)
			end
		end
	else
		for _, p in ipairs(registry.list) do
			if p.url and not p.broken then
				table.insert(targets, p)
			end
		end
	end
	local ok_n = 0
	local skipped = 0
	local failed = {}
	for _, p in ipairs(targets) do
		-- ローカルパスと lock 記録の無いプラグインは対象外
		if p.path or not lock.entry_for(p, locked) then
			skipped = skipped + 1
		elseif not loader.is_installed(p) then
			vim.notify(('hako: %s は未インストールです (:HakoInstall)'):format(p.name), vim.log.levels.WARN)
		else
			local ok, err = pcall(function()
				local entry = lock.entry_for(p, locked)
				if not entry then
					return
				end
				local head = git.head(p.dir)
				-- SHA が違うか detached HEAD (rev 固定チェックアウトの後など) なら合わせ直す
				local current = head and (head.full or head.sha) or nil
				if current ~= entry.sha or (head and head.branch == 'HEAD') then
					git.fetch(p.dir)
					git.checkout(p.dir, entry.sha, entry.branch)
					M.run_build(p)
					loader.ensure_helptags(p)
				end
			end)
			if ok then
				ok_n = ok_n + 1
			else
				table.insert(failed, ('%s: %s'):format(p.name, err))
			end
		end
	end
	local summary = ('hako: restored %d/%d (対象外 %d)'):format(ok_n, #targets, skipped)
	if #failed > 0 then
		summary = summary .. '\n' .. table.concat(failed, '\n')
	end
	vim.notify(summary)
end

--- spec に無くなったクローン済みプラグインのディレクトリを列挙する。apply=true で実際に削除する
---@param apply? boolean
---@return string[]
M.clean = function(apply)
	local known = {}
	for _, p in ipairs(registry.list) do
		if p.url then
			known[vim.fs.normalize(p.dir)] = true
		end
	end
	local doomed = {}
	local base = store.base()
	if vim.uv.fs_stat(base) then
		local function scan(dir)
			for name, typ in vim.fs.dir(dir) do
				local full = vim.fs.joinpath(dir, name)
				if typ == 'directory' then
					if git.is_repo(full) then
						if not known[vim.fs.normalize(full)] then
							table.insert(doomed, full)
						end
					else
						scan(full)
					end
				end
			end
		end
		scan(base)
	end
	if apply then
		for _, d in ipairs(doomed) do
			vim.fn.delete(d, 'rf')
		end
	end
	return doomed
end

--- 1 プラグインを読み込み直す。lua の require キャッシュも外すので plugin 開発の確認に使える
---@param name string
M.reload = function(name)
	local p = registry.get(name)
	if not p then
		vim.notify(('hako: プラグイン %s は登録されていません'):format(name), vim.log.levels.WARN)
		return
	end
	if not loader.is_installed(p) then
		vim.notify(('hako: %s はインストールされていません'):format(name), vim.log.levels.WARN)
		return
	end
	p.load_error = nil
	if p.loaded then
		-- rtp に載った状態は維持しつつ、require キャッシュと plugin/ を読み直す
		loader.clear_lua_cache(p)
		loader.source_plugin_files(p)
		if p.conf then
			local ok, err = pcall(p.conf)
			if not ok then
				vim.notify(('hako: %s の conf でエラー: %s'):format(p.name, err), vim.log.levels.ERROR)
				p.load_error = tostring(err)
			end
		end
		p.reason = p.reason or 'reload'
	else
		loader.load(p, 'reload')
	end
	-- ftdetect/ftplugin を現在のバッファに適用し直す
	if vim.bo.filetype ~= '' then
		pcall(vim.api.nvim_exec_autocmds, 'FileType', { buffer = 0 })
	end
	loader.ensure_helptags(p)
end

---@param name_or_plugin table|string
---@param reason? string
M.load = function(name_or_plugin, reason)
	loader.load(name_or_plugin, reason)
end

--- status 表示用の行データ
---@return table[]
M.status = function()
	return status.rows()
end

--- hako を初期化する
---@param opts? { spec?: string[], plugins?: table[], base?: string, lockfile?: string }
---  spec: spec モジュール名のリスト (既定は lua/spec/*.lua をファイル名順に読む)
---  plugins: spec ファイルを介さず直接渡す spec
---  base: プラグイン置き場 (既定は stdpath('data')/hako)。テストで使う
---  lockfile: lockfile の場所 (既定は stdpath('config')/hako-lock.json)
M.setup = function(opts)
	opts = opts or {}
	store.init(opts.base)
	lock.init(opts.lockfile)
	build_registry(opts)

	-- spec.rev (SHA 固定) と lockfile の食い違いがあれば起動時に警告する
	for _, w in ipairs(lock.check_conflicts(registry.list)) do
		vim.notify('hako: ' .. w, vim.log.levels.WARN)
	end

	-- ローカルパスが無いとそのプラグインは読めないので壊れ扱いにする
	for _, p in ipairs(registry.list) do
		if p.path and not loader.is_installed(p) then
			p.broken = true
			vim.notify(('hako: ローカルパス %s が存在しません (%s)'):format(p.path, p.name), vim.log.levels.ERROR)
		end
	end
	-- 未インストールの URL プラグインを入れる。最初の起動で一度だけクローンが走る
	M.install()

	for _, p in ipairs(registry.list) do
		if p.broken then
			goto continue
		end
		if p.add then
			local ok, err = pcall(p.add)
			if not ok then
				vim.notify(('hako: %s の add でエラー: %s'):format(p.name, err), vim.log.levels.ERROR)
				p.load_error = tostring(err)
			end
		end
		if p.is_lazy then
			lazy.register(p)
		else
			-- eager は plugin/ を起動時の runtime スキャンに任せる。ここでは rtp と conf だけ整える
			loader.load(p, 'startup', { source = false })
		end
		::continue::
	end

	-- ヘルプタグが無い・古いプラグインを整える。:h で読めるようにするため
	for _, p in ipairs(registry.list) do
		if not p.broken and loader.is_installed(p) then
			pcall(loader.ensure_helptags, p)
		end
	end
	-- このヘルプ (:h hako) 用のタグも整える
	pcall(loader.ensure_helptags, { dir = vim.fn.stdpath('config') })

	-- 起動完了後に未読み込みプラグインも rtp に載せる。
	-- 起動時の plugin/ スキャンを通過した後なので遅延は保たれ、:h でヘルプが読める
	vim.api.nvim_create_autocmd('VimEnter', {
		group = augroup,
		once = true,
		callback = function()
			loader.activate_installed()
		end,
	})
	if vim.v.vim_did_enter == 1 then
		-- setup を起動後に呼び直したケース向け。通常の起動では VimEnter で載る
		loader.activate_installed()
	end

	if not commands_registered then
		require('hako.commands').setup(M)
		commands_registered = true
	end
end

return M
