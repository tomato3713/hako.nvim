local lock = require('hako.lock')
local registry = require('hako.registry')

local M = {}

--- 遅延トリガーを人が読める 1 行にする
---@param lazy table
---@return string
local trigger_summary = function(lazy)
	if not lazy then
		return ''
	end
	local parts = {}
	if #lazy.cmd > 0 then
		table.insert(parts, 'cmd:' .. table.concat(lazy.cmd, ','))
	end
	if #lazy.ft > 0 then
		table.insert(parts, 'ft:' .. table.concat(lazy.ft, ','))
	end
	if #lazy.event > 0 then
		table.insert(parts, 'event:' .. table.concat(lazy.event, ','))
	end
	if #lazy.keys > 0 then
		table.insert(parts, 'keys:' .. table.concat(lazy.keys, ','))
	end
	if #lazy.source > 0 then
		table.insert(parts, 'source:' .. table.concat(lazy.source, ','))
	end
	return table.concat(parts, ' ')
end

--- プラグインの現在状態
---@param p table
---@return 'loaded'|'lazy'|'error'
M.state = function(p)
	if p.load_error then
		return 'error'
	end
	if p.loaded then
		return 'loaded'
	end
	return 'lazy'
end

--- status 表示用の行データ。エラー → 読み込み済み (時間の長い順) → 遅延 の順
---@return table[]
M.rows = function()
	local loaded, waiting, broken = {}, {}, {}
	for _, p in ipairs(registry.list) do
		local row = {
			name = p.name,
			state = M.state(p),
			reason = p.reason,
			ms = p.load_ms,
			kind = p.url and 'git' or 'local',
			dir = p.dir,
			triggers = trigger_summary(p.lazy),
			broken = p.broken,
		}
		if p.broken then
			table.insert(broken, row)
		elseif row.state == 'loaded' then
			table.insert(loaded, row)
		else
			table.insert(waiting, row)
		end
	end
	table.sort(loaded, function(a, b)
		return (a.ms or 0) > (b.ms or 0)
	end)
	local rows = {}
	vim.list_extend(rows, broken)
	vim.list_extend(rows, loaded)
	vim.list_extend(rows, waiting)
	return rows
end

--- 1 プラグインの詳細を通知する
---@param name string
M.detail = function(name)
	local p = registry.get(name)
	if not p then
		vim.notify(('hako: プラグイン %s は登録されていません'):format(name), vim.log.levels.WARN)
		return
	end
	local lines = {
		('%s  [%s%s]'):format(p.name, p.url and 'git' or 'local', p.broken and ', broken' or ''),
		('dir: %s'):format(p.dir),
	}
	local entry = lock.entry_for(p, lock.read())
	if entry then
		local label = entry.sha:sub(1, 7)
		if entry.branch then
			label = label .. ' (' .. entry.branch .. ')'
		else
			label = label .. ' (固定)'
		end
		table.insert(lines, ('lock: %s'):format(label))
	end
	if p.url and require('hako.git').is_repo(p.dir) then
		local head = require('hako.git').head(p.dir)
		if head then
			table.insert(lines, ('head: %s (%s)'):format(head.sha, head.branch))
		end
	end
	local triggers = trigger_summary(p.lazy)
	if triggers ~= '' then
		table.insert(lines, ('lazy: %s'):format(triggers))
	end
	if #p.depends > 0 then
		table.insert(lines, ('depends: %s'):format(table.concat(p.depends, ', ')))
	end
	if #p.loaded_by > 0 then
		table.insert(lines, ('source待ち: %s'):format(table.concat(p.loaded_by, ', ')))
	end
	if p.loaded then
		table.insert(lines, ('state: loaded (%s, %.1fms)'):format(p.reason or '?', p.load_ms or 0))
	elseif p.broken then
		table.insert(lines, 'state: broken')
	else
		table.insert(lines, 'state: lazy')
	end
	if p.load_error then
		table.insert(lines, ('error: %s'):format(p.load_error))
	end
	vim.notify(table.concat(lines, '\n'), vim.log.levels.INFO)
end

local state_marks = { loaded = '●', lazy = '○', error = '×' }

--- :HakoStatus 用のバッファ内容
---@return string[]
M.render_lines = function()
	local rows = M.rows()
	local loaded_n = vim.iter(rows):filter(function(r) return r.state == 'loaded' end):totable()
	local lines = { (' hako: %d/%d loaded'):format(#loaded_n, #rows), '' }
	for _, row in ipairs(rows) do
		local info
		if row.state == 'loaded' then
			info = ('%8.1fms  %s'):format(row.ms or 0, row.reason or '')
		elseif row.broken then
			info = 'broken'
		elseif row.state == 'error' then
			info = 'error'
		else
			info = ('lazy  %s'):format(row.triggers)
		end
		local kind = row.kind == 'local' and ' [local]' or ''
		table.insert(lines, (' %s %-30s %s%s'):format(state_marks[row.state], row.name .. kind, info, ''))
	end
	table.insert(lines, '')
	table.insert(lines, ' <CR>: 詳細  q: 閉じる')
	return lines
end

--- 浮動ウィンドウで一覧を開く
M.open = function()
	local rows = M.rows()
	local lines = M.render_lines()
	-- graph.float は起動時のプラグインロード後に rtp に載る。モジュール冒頭で
	-- require すると hako.setup 中 (ロード前) に失敗するため、ここで読む
	local float = require('graph.float')
	-- 行番号 → プラグイン名 (3 行目から一覧)
	local by_line = {}
	for i, row in ipairs(rows) do
		by_line[3 + i - 1] = row.name
	end
	float.open(lines, ' hako status ', {
		on_cr = function(lnum)
			local name = by_line[lnum]
			if name then
				M.detail(name)
			end
		end,
	})
end

return M
