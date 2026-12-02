local loader = require('hako.loader')
local lock = require('hako.lock')
local registry = require('hako.registry')
local store = require('hako.store')

local M = {}

--- :checkhealth hako の本体。環境とインストール状態・lockfile との整合を報告する
M.check = function()
	vim.health.start('hako')

	if vim.fn.has('nvim-0.10') == 1 then
		vim.health.ok(('Neovim %d.%d'):format(vim.version().major, vim.version().minor))
	else
		vim.health.error('Neovim 0.10 以上が必要です (vim.system を使用します)')
	end

	if vim.fn.executable('git') == 1 then
		vim.health.ok(vim.trim(vim.fn.system({ 'git', '--version' })))
	else
		vim.health.error('git が見つかりません。URL プラグインのインストール・更新に必要です')
		return
	end

	-- setup 前は台帳が空なので、環境の確認だけでよしとする
	local base = store.base()
	if not base or #registry.list == 0 then
		vim.health.info('hako は setup されていません (require("hako").setup())')
		return
	end

	if vim.uv.fs_stat(base) then
		if vim.fn.filewritable(base) == 2 then
			vim.health.ok('プラグイン置き場: ' .. base)
		else
			vim.health.error('プラグイン置き場に書き込めません: ' .. base)
		end
	else
		vim.health.warn('プラグイン置き場がありません: ' .. base .. ' (:HakoInstall で作ります)')
	end

	local broken, missing = {}, {}
	for _, p in ipairs(registry.list) do
		if p.broken then
			table.insert(broken, p.name)
		elseif p.url and not loader.is_installed(p) then
			table.insert(missing, p.name)
		end
	end
	if #broken > 0 then
		vim.health.error('壊れているプラグイン: ' .. table.concat(broken, ', ') .. ' (:HakoStatus で詳細)')
	end
	if #missing > 0 then
		vim.health.warn('未インストール: ' .. table.concat(missing, ', ') .. ' (:HakoInstall)')
	end
	if #broken == 0 and #missing == 0 then
		vim.health.ok(('spec どおりにインストールされています (%d 件)'):format(#registry.list))
	end

	-- lockfile との整合。 drift しているとマシン間でバージョンがずれる
	local locked = lock.read()
	if not locked then
		vim.health.info('lockfile がありません (:HakoLock で作ると別マシンでバージョンを再現できます)')
	else
		local drift = {}
		for _, p in ipairs(registry.list) do
			-- lockfile がバージョンの SSoT なので rev 固定のプラグインも drift を見る
			local entry = lock.entry_for(p, locked)
			if p.url and not p.broken and entry and loader.is_installed(p) then
				local ok, sha = pcall(require('hako.git').head_sha, p.dir)
				if ok and sha ~= entry.sha then
					table.insert(drift, p.name)
				end
			end
		end
		if #drift > 0 then
			vim.health.warn('lockfile と異なるバージョン: ' .. table.concat(drift, ', ') .. ' (:HakoRestore で揃えられます)')
		else
			vim.health.ok('lockfile と一致しています (' .. lock.path() .. ')')
		end
	end

	-- spec.rev (SHA 固定) と lockfile の矛盾
	for _, w in ipairs(lock.check_conflicts(registry.list)) do
		vim.health.warn('spec.rev と lockfile の矛盾: ' .. w)
	end
end

return M
