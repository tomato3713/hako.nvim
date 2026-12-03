-- luacheck の設定。`make lint` で走る
-- 警告の無視 (--luacheck: ignore など) は禁止。出たらその都度直す
std = 'luajit'
globals = { 'vim' }
max_line_length = 120

-- テストが git clone する依存リポジトリは解析対象外
exclude_files = { 'tests/.deps' }

files['tests'] = {
	globals = { 'MiniTest' },
}
