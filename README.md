# hako.nvim

自作の Neovim プラグインマネージャー。プラグインを「箱」にしまって、必要なときに取り出す。

Windows / macOS / Linux で動作する。依存は git のみ。

## 仕組み

3 つの層があり、依存は一方通行。バージョンの SSoT は lockfile。

```text
lua/spec/*.lua        プラグインの存在と振る舞い (lazy / conf / build)
      │ :HakoInstall が lockfile に登録
      ▼
hako-lock.json        バージョンの SSoT (git で共有)
      entry = { branch?, sha }
        branch あり → 追跡中 (:HakoUpdate が origin/branch へ前進、Renovate も監視)
        branch なし → 固定 (:HakoUpdate も Renovate も対象外)
      │ :HakoRestore が適用
      ▼
実機 (stdpath('data')/hako/)   lockfile の通りに再現された状態
```

- lockfile を書くコマンドは 2 つだけ: `:HakoUpdate`(前進)と `:HakoInstall`(新規登録)
- 固定・ロールバック・追跡再開は lockfile を手で編集して `:HakoRestore`

### spec と lockfile の役割

| | spec | lockfile |
|---|---|---|
| 答える質問 | 何を入れて、どう動かすか | 今どのコミットにいるか |
| 中身 | プラグインの存在と振る舞い (lazy / conf / build) | 解決済みのバージョン (branch + sha) |
| 書く人 | 人間 | コマンド (手で編集するのは固定・ロールバック・追跡再開のときだけ) |
| 変わる理由 | 欲しいものや設定が変わった | 進めた・戻した |

**spec は意図、lockfile は記録。** spec にはバージョンを書く場所がなく、バージョンを
決めるのはコマンドで、その結果を lockfile に書く。lockfile だけがバージョンの SSoT で、
実機は `:HakoRestore` がそれを再現した状態になる。

分かれていることで:

- 更新の diff は lockfile のバージョン差分だけになる (意図は変わらないので spec は動かない)
- 別マシンの再現は lockfile だけで完結する (解決をやり直す必要がない)
- ロールバックは spec ではなく記録を戻す操作になる (意図はそのまま、現実だけ戻る)

## インストール

Neovim 0.10 以降。依存は git のみ。

init.lua に次の 1 ブロックを足す。初回起動時に hako.nvim 自身を `stdpath('data')/hako/` に
クローンし、rtp に載せて setup まで進む。

```lua
-- init.lua
local hako_dir = vim.fs.joinpath(vim.fn.stdpath('data'), 'hako', 'github.com', 'tomato3713', 'hako.nvim')
if not vim.uv.fs_stat(hako_dir) then
	vim.fn.mkdir(vim.fs.dirname(hako_dir), 'p')
	local res = vim.system({ 'git', 'clone', '--filter=blob:none', 'https://github.com/tomato3713/hako.nvim', hako_dir }):wait()
	if res.code ~= 0 then
		vim.notify(('hako.nvim のブートストラップに失敗: %s'):format(res.stderr or ''), vim.log.levels.ERROR)
	end
end
vim.opt.rtp:prepend(hako_dir)
require('hako').setup()
```

hako 自身も spec (`lua/spec/hako.lua`) に書けば、他のプラグインと同じく lockfile 経由で
更新・ヘルプ管理を hako に任せられる。

なお `:HakoGraph` は描画モジュールとして [graph.nvim](https://github.com/tomato3713/graph.nvim) を使う。
spec に書いて `:HakoInstall` で入れる (なくてもインストールや更新は動く)。

## 使い方

### セットアップ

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
		build = 'TSUpdate',  -- install/update 後に実行
	},
}
```

初回起動でクローンと lockfile の作成が済む。

`setup()` のオプションはすべて任意:

| オプション | 説明 | 既定 |
|---|---|---|
| `base` | プラグインの保存先ディレクトリ | `stdpath('data')/hako` |
| `lockfile` | lockfile のパス | `stdpath('config')/hako-lock.json` |
| `spec` | 読み込む spec モジュール名のリスト | `lua/spec/*.lua` を rtp から収集 |
| `plugins` | spec ファイルの代わりに直接渡す定義のリスト | なし |

詳細は `:h hako`。

### 日々の更新

```text
1. :HakoUpdate         追跡中のプラグインを branch 先まで進め、lockfile を書き直す
2. 動作確認             駄目なら :HakoRestore で元に戻る
3. dotfiles をコミット  lockfile ごと
```

特定のプラグインだけ試すときは `:HakoUpdate --no-lockfile-update <name>`。
lockfile が変わらないので、駄目なら `:HakoRestore`、気に入ればもう一度 `:HakoUpdate`。

### 別マシンとの同期

```text
git pull → :HakoRestore
```

### プラグインの追加・削除

- 追加: spec に書く → `:HakoInstall` (クローン + lockfile に登録) → コミット
- 削除: spec から消す → `:HakoClean!`

### 固定 / ロールバック / 追跡再開

lockfile を手で編集して `:HakoRestore`。

| やりたいこと | lockfile の編集 |
|---|---|
| 固定する (更新対象外にする) | `"branch"` を消す |
| ロールバック | `"sha"` を戻す |
| 追跡を再開 | `"branch"` を戻す |

### 動作確認

- `:HakoStatus` — 一覧。遅延ロードのきっかけと所要時間が見える
- `:HakoReload {name}` — 開発中の再読み込み (未読み込みなら読み込む)
- `:checkhealth hako` — git・保存先・lockfile との整合を確認

## コマンド

| コマンド | 説明 | lockfile |
|---|---|---|
| `:HakoStatus [name]` | 読み込み状態の一覧を開く | 読むだけ |
| `:HakoReload {name}` | 依存クラスタごと読み込み直す (spec定義の再取り込みを含む) | 読むだけ |
| `:HakoInstall [names...]` | 未インストールのプラグインを入れる | 新規エントリを追加 |
| `:HakoUpdate [--no-lockfile-update] [names...]` | 追跡中の branch 先まで進める | 進めた分だけ書き換え |
| `:HakoRestore [names...]` | lockfile の通りに揃える | 読むだけ |
| `:HakoGraph [--view=… --sink=… --file=PATH] [name]` | 依存関係を囲み箱のツリーで表示。`--view=dot/mermaid/jgf` で出力、`--clip` / `--file=PATH` で受け取り先を指定 | 読むだけ |
| `:HakoClean[!]` | spec に無いプラグインを消す (! で実行) | 読むだけ |

### グラフの出力

依存グラフは JSON Graph Format (JGF) のモデルとして組み立てられ、view (描画) と sink (出力先) の組合せで出力されます。

```vim
:HakoGraph                                   " サマリ + 囲み箱ツリーを浮動ウィンドウで開く
:HakoGraph denops.vim                        " denops.vim のクラスタだけ表示
:HakoGraph --view=mermaid --sink=clip        " README や PR に貼れる Mermaid をコピー
:HakoGraph --view=dot --file=graph.dot       " graphviz 用の DOT をファイルに保存
:HakoGraph --view=jgf                        " JGF モデルをそのまま JSON で
```

view と sink は登録制で、内蔵 (`ascii` / `dot` / `mermaid` / `jgf`、`float` / `clip` / `file`) もユーザー定義も同じ API で登録できます。描画部分は [graph.nvim](https://github.com/tomato3713/graph.nvim) (hako に依存しない汎用の JGF レンダラー) が担当し、hako は registry を JGF モデルに変換して渡します。

## Renovate 連携

追跡中の lockfile エントリの SHA 更新を Renovate に任せられる。
renovate.json に 1 行足すだけ。

```json
{
  "extends": ["github>tomato3713/hako.nvim"]
}
```

- 更新は **1 PR にまとめて**提案される。マージ後に `:HakoRestore` で適用する
- 固定 (branch 無し) のエントリは対象外

`default.json` は生成物である (SSoT)。lockfile の行フォーマットの定義は `lua/hako/lock.lua` の `M.FIELDS`、生成器は `lua/hako/renovate.lua`。変更後は `nvim -l scripts/gen-renovate.lua` で再生成する (テストが drift を検出する)。

## 開発

```sh
make test
make lint
```

mini.test によるテスト。ローカルの git リポジトリ fixture を使うため、ネットワークなしで動く。

Lint は luacheck (`.luacheckrc` 設定)。警告の無視 (`--luacheck: ignore` など) は禁止。出たらその都度直す。CI で test と併せて走る。

## License

MIT
