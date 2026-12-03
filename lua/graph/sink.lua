-- 内蔵の sink (行配列の受け皿)。view と直交する: どの view の出力も
-- どの sink に流せる。新しい出力先は graph.register_sink(name, fn) で足せる
local M = {}

M.float = function(lines, ctx)
	local float = require('graph.float')
	float.open(lines, ctx.title or (' graph: %s '):format(ctx.view or 'graph'))
end

M.clip = function(lines, _)
	vim.fn.setreg('+', table.concat(lines, '\n'))
	vim.notify(('graph: %d 行をクリップボード (+) にコピーしました'):format(#lines), vim.log.levels.INFO)
end

M.file = function(lines, ctx)
	if not ctx.file or ctx.file == '' then
		vim.notify('graph: --file=PATH で出力先を指定してください', vim.log.levels.ERROR)
		return
	end
	vim.fn.writefile(lines, ctx.file)
	vim.notify(('graph: %s に出力しました'):format(ctx.file), vim.log.levels.INFO)
end

return M
