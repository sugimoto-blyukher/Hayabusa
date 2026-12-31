# DXRuby 1.4.6 参照資料

`source/api` を基にした [互換マトリクス](dxruby-1.4.6-api.csv) には、型10件、メソッド宣言277件、定数名226件を収録する。`source` は同ディレクトリ内のファイルと行番号、`unqualified` は資料上の非修飾名を示す。継承 API、未記載 API（`DXRuby`、`DXRubyError`、`FORMAT_*` など `source/api` 外の公開シンボルを含む）、定数の実際の公開先と値、各 API の挙動は Windows の参照実行による実機ダンプ照合時に補完・確定する。 [公式リファレンスのソース](https://github.com/mirichi/dxruby-doc/tree/7c5a27fb2d0a0e7dcb515737d3a7c911c7751cd0/source)

メソッドの既定値・戻り値はマニュアルの表記に従う。`Shader` の `setter/getter` は実行時に追加されるアクセサーの宣言を示す。パッドボタン定数 `P_BUTTON0`〜`P_BUTTON15` は資料に記載された範囲を展開した。各行は実装、自動試験、参照動作との照合に応じて `implemented`、`tested`、`verified` へ更新する。

## Phase 4 の実行例

`lib` をロードパスに加えると `require "dxruby"` で Hayabusa の互換層を利用できる。サンプルは画像を更新しながら 120 フレーム描画して終了する。

```sh
bundle exec ruby -Ilib examples/phase4_dxruby.rb
```

現時点では PNG 読み込み、色定数、画像操作、`Window.loop`、基本的な画像描画、終了要求の取得を実装中。画像の範囲外アクセスや例外、ブレンド結果、フレーム制御は参照版との照合が必要。JPEG・BMP、文字、Sprite、音声、キーボード・マウス・パッド入力などは未実装。

## 参照実行環境の候補

公式マニュアルは Windows と DirectX 9.0c 以降、32-bit mingw32 Ruby 2.3〜2.6 を挙げる。参照環境候補は Windows x86-64 上の RubyInstaller 2.6 の 32-bit 版と DXRuby 1.4.6。Windows 10/11 では `require 'dxruby'` の前に DirectX End-User Runtimes (June 2010)（32-bit `d3dx9_40.dll`）の導入が必要になる。実際の Ruby パッチ版、Windows ビルド、DirectX ランタイム、GPU/ドライバを固定して記録し、以下を実行する。

```powershell
ruby -v
ruby -e "puts RUBY_PLATFORM; puts [0].pack('J').bytesize * 8"
gem fetch dxruby -v 1.4.6
if ((Get-FileHash dxruby-1.4.6.gem -Algorithm SHA256).Hash.ToLowerInvariant() -ne 'df643a83f430e1f0913b3b5924689f13b968e9e2270e223a4bcf6217af615a8f') {
    throw 'Unexpected DXRuby 1.4.6 gem checksum'
}
gem install --local dxruby-1.4.6.gem
ruby -e "require 'dxruby'; p Gem.loaded_specs['dxruby'].version"
```

Ruby 2.6 環境で `gem fetch` が TLS 証明書エラーになる場合は、代わりに以下で `.gem` を取得してから同じ SHA-256 検証と `gem install --local` を行う。

```powershell
Invoke-WebRequest https://rubygems.org/downloads/dxruby-1.4.6.gem -OutFile dxruby-1.4.6.gem
```

SHA-256 は RubyGems の 1.4.6 公開メタデータを使用する。インストールと参照動作は Windows で未実施で、Ruby のパッチ版はまだ確定していない。比較では同一の独自試験スクリプトを参照 Windows と Hayabusa の Linux/Windows で実行し、環境、結果、画像差分の許容値を記録する。 [RubyGems 1.4.6](https://rubygems.org/gems/dxruby/versions/1.4.6)

## API 照合ツールの実行手順

CSV マトリクスの書式検証は Linux / Windows のどちらでも単体実行できる。Ruby 3.4+ 環境では `csv` が bundled gem のため `bundle exec` を経由する。

```sh
bundle exec ruby tools/dxruby/reconcile_matrix.rb
```

32-bit Windows Ruby 2.6 + DXRuby 1.4.6 環境が準備できたら、公開 API の実測 JSON を採取し、CSV マトリクスと照合する（実機での採取・照合はまだ未実施）。

```powershell
ruby tools/dxruby/dump_runtime_api.rb --output dxruby-1.4.6-runtime.json
bundle exec ruby tools/dxruby/reconcile_matrix.rb --runtime dxruby-1.4.6-runtime.json
```

`reconcile_matrix.rb` は `--json` で JSON 出力、`--strict` で静的 API に差分がある場合のみ非 0 終了を返す。`Shader` の `setter/getter` は動的アクセサー宣言として照合対象外（`dynamic` 区分）に分類し、`--strict` の不一致判定には含めない。

## ライセンス

公式マニュアルは DXRuby 本体を zlib/libpng ライセンスと記載し、RubyGems メタデータも同ライセンスを示す。資料中の画像には別の著作権条件がある。ライブラリの配布物を同梱する場合は実物のライセンス表示と依存物を確認する。 [公式マニュアル](https://github.com/mirichi/dxruby-doc/blob/7c5a27fb2d0a0e7dcb515737d3a7c911c7751cd0/source/index.md)
