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

	vim.api.nvim_create_user_command('HakoReload', function(o)
		hako.reload(o.args)
	end, { nargs = 1, complete = plugin_names, desc = 'hako: プラグインを読み込み直す (未読み込みなら読み込む)' })

	--- HakoGraph の引数をフラグと focus に分ける
	--- フラグ: --view=NAME --sink=NAME --file=PATH --clip --float --dot --mermaid --jgf
	local parse_graph_args = function(fargs)
		local opts = {}
		for _, arg in ipairs(fargs) do
			if arg:find('^%-%-') then
				local key, value = arg:match('^%-%-([%w-]+)=(.*)$')
				if arg == '--dot' or arg == '--mermaid' or arg == '--jgf' then
					-- 内蔵ビューの糖衣構文
					opts.view = arg:sub(3)
				elseif key == 'view' or key == 'sink' then
					opts[key] = value
				elseif arg == '--clip' or arg == '--float' then
					opts.sink = arg:sub(3)
				elseif key == 'file' then
					opts.sink = 'file'
					opts.file = value
				else
					vim.notify(('hako: 不明なフラグ %s を無視します'):format(arg), vim.log.levels.WARN)
				end
			elseif opts.focus then
				vim.notify(('hako: focus は 1 つだけ指定できます (%s を無視します)'):format(arg), vim.log.levels.WARN)
			else
				opts.focus = arg
			end
		end
		return opts
	end

	vim.api.nvim_create_user_command('HakoGraph', function(o)
		require('hako.graph').open(parse_graph_args(o.fargs))
	end, {
		nargs = '*',
		complete = function(arglead)
			local graph_cmd = require('hako.graph')
			if arglead:find('^%-%-view=') then
				return vim.tbl_map(function(name)
					return '--view=' .. name
				end, graph_cmd.view_names())
			elseif arglead:find('^%-%-sink=') then
				return vim.tbl_map(function(name)
					return '--sink=' .. name
				end, graph_cmd.sink_names())
			elseif arglead:find('^%-%-') then
				return { '--view=', '--sink=', '--clip', '--float', '--file=', '--dot', '--mermaid', '--jgf' }
			end
			return plugin_names()
		end,
		desc = 'hako: 依存関係のグラフを表示する (--view=ascii|dot|mermaid|jgf --sink=float|clip|file --file=PATH)',
	})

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
