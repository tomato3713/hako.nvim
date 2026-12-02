# hako.nvim

自作の Neovim プラグインマネージャー。プラグインを「箱」にしまって、必要なときに取り出す。

Windows / macOS / Linux で動作する。依存は git のみ。

## 特徴

- プラグインはフル URL かローカルパスで指定する (spec は Lua で書く)
- `cmd` / `ft` / `event` / `keys` / `source` による遅延ロード
- `rev` による SHA・タグ・ブランチ固定と、lockfile によるマシン間の再現
- 読み込み状態の一覧表示 (`:HakoStatus`) と個別再読み込み (`:HakoReload`)
- 未読み込みのプラグインも含め、全プラグインのヘルプを `:h` で読める
- `:checkhealth hako` での動作確認

## 使い方

`lua/spec/*.lua` にプラグインを書いて、init.lua から setup を呼ぶ。

```lua
-- init.lua
require('hako').setup()
```

```lua
-- lua/spec/editor.lua
return {
	{
		'https://github.com/tyru/capture.vim', -- URL かローカルパス
		lazy = { cmd = 'Capture' },            -- 遅延ロードのトリガー
		conf = function() end,                 -- 読み込み直後に実行
	},
	{
		'https://github.com/nvim-treesitter/nvim-treesitter',
		rev = 'main',        -- SHA・タグ・ブランチで固定
		build = 'TSUpdate',  -- install/update 後に実行
	},
}
```

詳細は `:h hako`。

## コマンド

| コマンド | 説明 |
|---|---|
| `:HakoStatus [name]` | 読み込み状態の一覧を開く |
| `:HakoLoad {name}` | 遅延プラグインを読み込む |
| `:HakoReload {name}` | プラグインを読み込み直す |
| `:HakoInstall [names...]` | 未インストールのプラグインを入れる |
| `:HakoUpdate [--no-lockfile-update] [names...]` | 最新に更新し lockfile を書き直す |
| `:HakoRestore [names...]` | lockfile のバージョンに揃える |
| `:HakoLock` | 現在のバージョンを lockfile に書き出す |
| `:HakoClean[!]` | spec に無いプラグインを消す (! で実行) |

## Renovate 連携

lockfile の SHA 更新と spec のタグ固定 (`rev = 'v1.2.3'`) を Renovate に任せられる。
renovate.json に 1 行足すだけ。

```json
{
  "extends": ["github>tomato3713/hako.nvim"]
}
```

- lockfile の SHA は各リポジトリのブランチ最新に追従し、**1 PR にまとめて**提案される。マージ後に `:HakoRestore` で適用する (**rev 固定も含む全プラグイン**が lockfile に揃う)
- spec のタグ固定はプラグインごとの個別 PR になる
- `rev = 'main'` (ブランチ追従) は更新の必要がないため対象外

`default.json` は生成物である (SSoT)。lockfile の行フォーマットの定義は `lua/hako/lock.lua` の `M.FIELDS`、生成器は `lua/hako/renovate.lua`。変更後は `nvim -l scripts/gen-renovate.lua` で再生成する (テストが drift を検出する)。

## 開発

```sh
make test
```

mini.test によるテスト。ローカルの git リポジトリ fixture を使うため、ネットワークなしで動く。

## License

MIT
