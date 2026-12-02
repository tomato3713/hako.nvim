local M = {}

--- スクラッチバッファを中央の浮動ウィンドウで開く。q で閉じる。
--- on_cr があれば <CR> でカーソル行番号 (1 始まり) とともに呼ぶ
---@param lines string[]
---@param title string
---@param opts? { on_cr?: fun(lnum: integer) }
---@return integer buf
M.open = function(lines, title, opts)
	opts = opts or {}
	local buf = vim.api.nvim_create_buf(false, true)
	vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
	vim.bo[buf].modifiable = false

	local width = 0
	for _, line in ipairs(lines) do
		width = math.max(width, vim.fn.strdisplaywidth(line))
	end
	width = math.min(width + 2, math.floor(vim.o.columns * 0.9))
	local height = math.min(#lines + 2, math.floor(vim.o.lines * 0.9))
	local win = vim.api.nvim_open_win(buf, true, {
		relative = 'editor',
		width = width,
		height = height,
		row = math.floor((vim.o.lines - height) / 2),
		col = math.floor((vim.o.columns - width) / 2),
		style = 'minimal',
		border = 'single',
		title = title,
		title_pos = 'center',
	})
	vim.keymap.set('n', 'q', function()
		vim.api.nvim_win_close(win, true)
	end, { buffer = buf, nowait = true })
	if opts.on_cr then
		vim.keymap.set('n', '<CR>', function()
			local lnum = vim.api.nvim_win_get_cursor(win)[1]
			opts.on_cr(lnum)
		end, { buffer = buf })
	end
	return buf
end

return M
