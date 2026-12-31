# DXRuby 1.4.6 参照資料

`source/api` を基にした [初期マトリクス](dxruby-1.4.6-api.csv) には、型10件、メソッド宣言277件、定数名226件を収録する。`source` は同ディレクトリ内のファイルと行番号、`unqualified` は資料上の非修飾名を示す。状態は全件 `unimplemented`。継承 API、未記載 API、定数の実際の公開先と値、各 API の挙動は Windows の参照実行で照合する。 [公式リファレンスのソース](https://github.com/mirichi/dxruby-doc/tree/7c5a27fb2d0a0e7dcb515737d3a7c911c7751cd0/source)

メソッドの既定値・戻り値はマニュアルの表記に従う。`Shader` の `setter/getter` は実行時に追加されるアクセサーの宣言を示す。パッドボタン定数 `P_BUTTON0`〜`P_BUTTON15` は資料に記載された範囲を展開した。各行は実装、自動試験、参照動作との照合に応じて `implemented`、`tested`、`verified` へ更新する。

## 参照実行環境の候補

公式マニュアルは Windows と DirectX 9.0c 以降、32-bit mingw32 Ruby 2.3〜2.6 を挙げる。参照環境候補は Windows x86-64 上の RubyInstaller 2.6 の 32-bit 版と DXRuby 1.4.6。実際の Ruby パッチ版、Windows ビルド、DirectX ランタイム、GPU/ドライバを固定して記録し、以下を実行する。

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

SHA-256 は RubyGems の 1.4.6 公開メタデータを使用する。インストールと参照動作は Windows で未実施で、Ruby のパッチ版はまだ確定していない。比較では同一の独自試験スクリプトを参照 Windows と Hayabusa の Linux/Windows で実行し、環境、結果、画像差分の許容値を記録する。 [RubyGems 1.4.6](https://rubygems.org/gems/dxruby/versions/1.4.6)

## ライセンス

公式マニュアルは DXRuby 本体を zlib/libpng ライセンスと記載し、RubyGems メタデータも同ライセンスを示す。資料中の画像には別の著作権条件がある。ライブラリの配布物を同梱する場合は実物のライセンス表示と依存物を確認する。 [公式マニュアル](https://github.com/mirichi/dxruby-doc/blob/7c5a27fb2d0a0e7dcb515737d3a7c911c7751cd0/source/index.md)
