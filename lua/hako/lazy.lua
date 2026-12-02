local loader = require('hako.loader')

local M = {}

local augroup = vim.api.nvim_create_augroup('hako-lazy', { clear = true })

--- cmd を遅延トリガーにする。一旦ダミーのコマンドを置き、最初の実行で本物に差し替える。
--- 注: -count / -register は -range と併用できないため、範囲だけを引き継ぐ
---@param p table
---@param cmd string
local register_cmd = function(p, cmd)
	vim.api.nvim_create_user_command(cmd, function(o)
		vim.api.nvim_del_user_command(cmd)
		loader.load(p, 'cmd:' .. cmd)
		-- plugin/ の読み込みで本物のコマンド定義が済んでいるはず。無ければここでエラーになる
		local ok, err = pcall(vim.api.nvim_cmd, {
			cmd = cmd,
			args = o.fargs,
			bang = o.bang,
			range = o.range > 0 and { o.line1, o.line2 } or nil,
			mods = o.smods,
		}, {})
		if not ok then
			vim.notify(('hako: %s の実行に失敗: %s'):format(cmd, err), vim.log.levels.ERROR)
		end
	end, {
		nargs = '*',
		bang = true,
		range = true,
		force = true,
		desc = 'hako: lazy stub (' .. p.name .. ')',
	})
end

--- keys の各要素を { keys, mode } に揃える
---@param k string|table
---@return string keys
---@return string mode
local parse_keys = function(k)
	if type(k) == 'string' then
		return k, 'n'
	end
	if type(k) == 'table' and type(k[1]) == 'string' then
		return k[1], k.mode or 'n'
	end
	error('hako: lazy.keys の要素は文字列か { keys, mode = ... } で指定してください')
end

--- 遅延トリガーを登録する。1 つも無い lazy (lazy = true) は :HakoReload での手動読み込み専用
---@param p table
M.register = function(p)
	if not p.lazy then
		return
	end
	for _, cmd in ipairs(p.lazy.cmd) do
		register_cmd(p, cmd)
	end

	if #p.lazy.ft > 0 then
		local id
		id = vim.api.nvim_create_autocmd('FileType', {
			group = augroup,
			pattern = p.lazy.ft,
			callback = function(o)
				vim.api.nvim_del_autocmd(id)
				loader.load(p, 'ft:' .. o.match)
				-- 読み込み前に FileType を取り逃したバッファ向けに、plugin の ftplugin を適用し直す
				pcall(vim.api.nvim_exec_autocmds, 'FileType', { buffer = o.buf })
			end,
		})
	end

	for _, event in ipairs(p.lazy.event) do
		local id
		id = vim.api.nvim_create_autocmd(event, {
			group = augroup,
			pattern = '*',
			callback = function()
				vim.api.nvim_del_autocmd(id)
				loader.load(p, 'event:' .. event)
			end,
		})
	end

	for _, k in ipairs(p.lazy.keys) do
		local keys, mode = parse_keys(k)
		vim.keymap.set(mode, keys, function()
			vim.keymap.del(mode, keys)
			loader.load(p, 'keys:' .. keys)
			-- 元のキーを remap 付きで再生する。plugin が定義した <Plug> 等に繋がる
			vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(keys, true, false, true), 'm', false)
		end, { silent = true })
	end
end

return M
