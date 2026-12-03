-- JGF グラフをそのまま JSON 文字列にする。
-- モデルの検査・ファイル出力・CI での drift 検査に使える
---@param g table JGF の graph オブジェクト
---@return string[]
return function(g)
	return { vim.json.encode(g) }
end
