local store = require('hako.store')

local M = {}

--- 文字列なら 1 要素のテーブルに揃える
---@param v string|table|nil
---@return table
local to_list = function(v)
	if v == nil then
		return {}
	end
	if type(v) == 'string' then
		return { v }
	end
	if type(v) == 'table' then
		return v
	end
	error('hako: lazy の各値は文字列かテーブルで指定してください')
end

-- プラグイン固有のフィールド。先頭 shorthand と併存していたら「1 プラグインのテーブル」とみなす
local SPEC_FIELDS = { 'rev', 'depends', 'lazy', 'add', 'conf', 'build' }
local has_spec_field = function(t)
	for _, field in ipairs(SPEC_FIELDS) do
		if t[field] ~= nil then
			return true
		end
	end
	return false
end

--- spec ファイルの戻り値を個々の spec に展開する
--- 1 プラグインのテーブルを直接 return しても、spec のリストを return してもよい
---@param value any
---@param out table 収集先
M.collect_specs = function(value, out)
	if type(value) == 'string' then
		table.insert(out, value)
		return
	end
	if type(value) ~= 'table' then
		error('hako: spec は文字列かテーブルで指定してください: ' .. vim.inspect(value))
	end
	if next(value) == nil then
		error('hako: 空の spec があります')
	end
	local has_shorthand = type(value[1]) == 'string'
	if value.url or value.path or value.name or (has_shorthand and has_spec_field(value)) then
		table.insert(out, value) -- 1 プラグインのテーブル
		return
	end
	if has_shorthand then
		table.insert(out, value) -- { 'url' } 形式
		return
	end
	-- spec のリスト
	for _, item in ipairs(value) do
		if type(item) == 'table' and not item[1] and not item.url and not item.path and has_spec_field(item) then
			error('hako: spec に url も path もありません: ' .. vim.inspect(item))
		end
		M.collect_specs(item, out)
	end
end

--- ユーザーが書いた 1 プラグインの spec を正規形にする
---@param raw string|table 'url' か 'path' の文字列、またはテーブル
---@return table plugin
M.normalize = function(raw)
	if type(raw) == 'string' then
		raw = { raw }
	end
	if type(raw) ~= 'table' then
		error('hako: spec は文字列かテーブルで指定してください')
	end

	local p = {}
	if raw[1] ~= nil then
		if type(raw[1]) ~= 'string' then
			error('hako: 先頭要素は url か path の文字列にしてください')
		end
		-- 位置指定 shorthand: URL なら url、それ以外はローカルパスとみなす
		if raw[1]:find('://') or raw[1]:find('^git@') then
			p.url = raw[1]
		else
			p.path = raw[1]
		end
	end
	if raw.url and raw.path then
		error('hako: url と path は同時に指定できません')
	end
	p.url = p.url or raw.url
	p.path = p.path or raw.path
	if not p.url and not p.path then
		error('hako: url か path のどちらかは必須です')
	end
	p.name = raw.name or store.plugin_name(p.url or p.path)
	p.rev = raw.rev
	p.depends = to_list(raw.depends)
	p.add = raw.add
	p.conf = raw.conf
	p.build = raw.build

	local lazy = raw.lazy
	if lazy == true then
		lazy = {}
	end
	if type(lazy) == 'string' then
		lazy = { event = lazy }
	end
	if lazy ~= nil and type(lazy) ~= 'table' then
		error('hako: lazy はテーブルか true で指定してください')
	end
	p.lazy = lazy and {
		cmd = to_list(lazy.cmd),
		ft = to_list(lazy.ft),
		event = to_list(lazy.event),
		keys = to_list(lazy.keys),
		source = to_list(lazy.source),
	} or nil
	p.is_lazy = p.lazy ~= nil

	p.dir = store.plugin_dir(p)
	p.loaded = false
	p.broken = false
	p.load_error = nil
	p.reason = nil
	p.load_ms = nil
	p.loaded_by = {} -- 自分が読み込まれる前に読むべき source 待ち (lazy.source) の逆引き
	return p
end

return M
