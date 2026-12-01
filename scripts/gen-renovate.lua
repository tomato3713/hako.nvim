-- default.json を生成する。default.json は手で編集せず、
-- lua/hako/renovate.lua (と lock.lua の M.FIELDS) を変えてからこのスクリプトで再生成する
-- 実行: hako.nvim ルートで nvim -l scripts/gen-renovate.lua
local here = vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p')
local root = vim.fs.dirname(vim.fs.dirname(here))
vim.opt.rtp:prepend(root)

local renovate = require('hako.renovate')
local file = vim.fs.joinpath(root, 'default.json')
vim.fn.writefile(vim.split(renovate.render(), '\n'), file)
print('generated: ' .. file)
