local M = {}

--- :Hako* コマンドを登録する
---@param hako table hako.init モジュール
M.setup = function(hako)
	local registry = require('hako.registry')
	local status = require('hako.status')

	--- コマンド補完用にプラグイン名を列挙する
	local plugin_names = function()
		return vim.tbl_map(function(p)
			return p.name
		end, registry.list)
	end

	vim.api.nvim_create_user_command('HakoStatus', function(o)
		if o.args ~= '' then
			status.detail(o.args)
		else
			status.open()
		end
	end, { nargs = '?', complete = plugin_names, desc = 'hako: 読み込み状態を表示する' })

	vim.api.nvim_create_user_command('HakoLoad', function(o)
		hako.load(o.args, 'command')
	end, { nargs = 1, complete = plugin_names, desc = 'hako: 遅延プラグインを読み込む' })

	vim.api.nvim_create_user_command('HakoReload', function(o)
		hako.reload(o.args)
	end, { nargs = 1, complete = plugin_names, desc = 'hako: プラグインを読み込み直す' })

	vim.api.nvim_create_user_command('HakoInstall', function(o)
		hako.install(o.fargs)
	end, { nargs = '*', complete = plugin_names, desc = 'hako: 未インストールのプラグインを入れる' })

	--- fargs を --フラグ とプラグイン名に分ける
	local parse_flags = function(fargs)
		local flags, names = {}, {}
		for _, arg in ipairs(fargs) do
			if arg:find('^%-%-') then
				flags[arg] = true
			else
				table.insert(names, arg)
			end
		end
		return flags, names
	end

	local UPDATE_FLAGS = { ['--no-lockfile-update'] = true }

	vim.api.nvim_create_user_command('HakoUpdate', function(o)
		local flags, names = parse_flags(o.fargs)
		for flag in pairs(flags) do
			if not UPDATE_FLAGS[flag] then
				vim.notify(('hako: 不明なフラグ %s を無視します'):format(flag), vim.log.levels.WARN)
			end
		end
		hako.update(names, flags['--no-lockfile-update'])
	end, {
		nargs = '*',
		complete = function(arglead)
			if arglead:find('^%-%-') then
				return vim.tbl_keys(UPDATE_FLAGS)
			end
			return plugin_names()
		end,
		desc = 'hako: プラグインを最新に更新する (--no-lockfile-update で lockfile を更新しない)',
	})

	vim.api.nvim_create_user_command('HakoRestore', function(o)
		hako.restore(o.fargs)
	end, { nargs = '*', complete = plugin_names, desc = 'hako: lockfile のバージョンに揃える' })

	vim.api.nvim_create_user_command('HakoLock', function()
		hako.lock()
	end, { desc = 'hako: 現在のバージョンを lockfile に書き出す' })

	vim.api.nvim_create_user_command('HakoClean', function(o)
		local doomed = hako.clean(o.bang)
		if #doomed == 0 then
			vim.notify('hako: 削除候補はありません')
		elseif o.bang then
			vim.notify('hako: removed:\n' .. table.concat(doomed, '\n'))
		else
			vim.notify('hako: 削除候補:\n' .. table.concat(doomed, '\n') .. '\n削除するには :HakoClean!')
		end
	end, { bang = true, desc = 'hako: spec に無いプラグインを消す (! で実行)' })
end

return M
