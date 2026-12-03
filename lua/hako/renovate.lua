-- Renovate プリセット (default.json) の生成器。
-- default.json はこのモジュールの render() の出力そのものであり、手で編集しない。
-- 変更したいときはここ (必要に応じて lock.lua の M.FIELDS や init.lua の M.SPEC_GLOB) を
-- 変えて scripts/gen-renovate.lua で再生成する。test_hako.lua が生成結果との
-- 差分 (drift) を CI で検出する
local lock = require('hako.lock')
local M = {}

local str = vim.json.encode

-- lockfile マネージャー。行フォーマットは lock.lua の M.FIELDS が唯一の定義源。
-- branch を持つエントリだけが対象 (branch 無し = 固定 は Renovate も対象外)
local lockfile_manager = function()
	local lm = lock.renovate_manager()
	return {
		customType = 'regex',
		description = 'hako-lock.json: SHA 固定を各リポジトリのブランチ最新に追従させる',
		managerFilePatterns = { lm.file_pattern },
		matchStrings = { lm.match_string },
		packageNameTemplate = 'https://github.com/{{{depName}}}',
		datasourceTemplate = 'git-refs',
		versioningTemplate = 'git',
	}
end

-- マネージャー 1 件を JSON にする。キー順は固定 (git diff を安定させるため)
local render_manager = function(m)
	local order = {
		'customType',
		'description',
		'managerFilePatterns',
		'matchStrings',
		'packageNameTemplate',
		'datasourceTemplate',
		'versioningTemplate',
	}
	local parts = {}
	for _, key in ipairs(order) do
		local v = m[key]
		if v ~= nil then
			if type(v) == 'string' then
				table.insert(parts, ('\t\t\t%s: %s'):format(str(key), str(v)))
			elseif key == 'matchStrings' then
				-- 1 行 1 要素で出す (正規表現が長いので diff を読みやすくするため)
				local items = {}
				for _, s in ipairs(v) do
					table.insert(items, '\t\t\t\t' .. str(s))
				end
				table.insert(parts, ('\t\t\t%s: [\n%s\n\t\t\t]'):format(str(key), table.concat(items, ',\n')))
			else
				local items = {}
				for _, s in ipairs(v) do
					table.insert(items, str(s))
				end
				table.insert(parts, ('\t\t\t%s: [%s]'):format(str(key), table.concat(items, ', ')))
			end
		end
	end
	return '\t\t{\n' .. table.concat(parts, ',\n') .. '\n\t\t}'
end

--- default.json の内容を生成する
---@return string
M.render = function()
	local managers = {}
	for _, m in ipairs({ lockfile_manager() }) do
		table.insert(managers, render_manager(m))
	end
	local lines = {
		'{',
		'\t' .. str('$schema') .. ': ' .. str('https://docs.renovatebot.com/renovate-schema.json') .. ',',
		'\t'
			.. str('description')
			.. ': '
			.. str('hako.nvim の Renovate プリセット。renovate.json に "extends": ["github>tomato3713/hako.nvim"] を足して使う')
			.. ',',
		'\t' .. str('customManagers') .. ': [',
		table.concat(managers, ',\n'),
		'\t],',
		'\t' .. str('packageRules') .. ': [',
		'\t\t{',
		'\t\t\t' .. str('description') .. ': ' .. str('lockfile の更新は 1 PR にまとめる') .. ',',
		'\t\t\t' .. str('matchManagers') .. ': [' .. str('custom.regex') .. '],',
		'\t\t\t' .. str('matchDatasources') .. ': [' .. str('git-refs') .. '],',
		'\t\t\t' .. str('groupName') .. ': ' .. str('hako.nvim plugins'),
		'\t\t}',
		'\t]', -- packageRules が最後のプロパティなのでカンマを付けない
		'}',
	}
	return table.concat(lines, '\n')
end

return M
