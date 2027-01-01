# DXRuby 1.4.6 参照資料

`source/api` を基にした [互換マトリクス](dxruby-1.4.6-api.csv) には、型10件、メソッド宣言277件、定数名226件を収録する。`source` は同ディレクトリ内のファイルと行番号、`unqualified` は資料上の非修飾名を示す。継承 API、未記載 API（`DXRuby`、`DXRubyError`、`FORMAT_*` など `source/api` 外の公開シンボルを含む）、定数の実際の公開先と値、各 API の挙動は Windows の参照実行による実機ダンプ照合時に補完・確定する。 [公式リファレンスのソース](https://github.com/mirichi/dxruby-doc/tree/7c5a27fb2d0a0e7dcb515737d3a7c911c7751cd0/source)

メソッドの既定値・戻り値はマニュアルの表記に従う。`Shader` の `setter/getter` は実行時に追加されるアクセサーの宣言を示す。パッドボタン定数 `P_BUTTON0`〜`P_BUTTON15` は資料に記載された範囲を展開した。各行は実装、自動試験、参照動作との照合に応じて `implemented`、`tested`、`verified` へ更新する。

## Phase 4 の実行例

`lib` をロードパスに加えると `require "dxruby"` で Hayabusa の互換層を利用できる。サンプルは画像を更新しながら既定で 1200 フレーム描画して終了する。引数にフレーム数を指定できる。CI では 120 フレームで実行する。

```sh
bundle exec ruby -Ilib examples/phase4_dxruby.rb
```

サンプルでは矢印キーで移動方向を変えられる。Sprite が重なると回転する画像の透明度が変わる。マウス位置に円を描き、左ボタンを押すと内側が赤くなる。PNG 読み込み、画像操作、`Window.loop`、画像・図形描画、キーボード・マウス・ゲームパッド入力、Sprite の更新・描画・衝突判定を実装中。点、円、矩形、三角形、複数形状に対応し、円の非等方拡縮は未対応。JPEG・BMP、文字、シェーダー、描画先の変更は未実装。

画像は PNG の読み書き、図形、クリッピング、半透明合成、HLS 色調変更、Perlin ノイズに対応する。`Image.load_tiles` は既定でテクスチャを共有し、編集したタイルには独立したテクスチャを使う。`Window.create` で手動更新を始め、各フレームで `Input.update`、描画予約、`Window.update`、`Window.sync` の順に呼ぶ。終了時は `Window.close` を呼ぶ。タイル・変形描画、`decide` と `discard`、点・線形フィルタに対応する。

`Sound` は WAV の読み込み・再生・停止・破棄、周波数、音量とフェード、全体のループに対応。`loop_count` は追加再生回数として扱い、-1 で無限ループ。MIDI、部分ループ、パンは未実装。`SoundEffect` は正弦波・ノコギリ波・三角波・矩形波の生成、重ね合わせ、再生・停止、WAV 保存に対応する。参照版との比較が必要な項目は定数値、ループ回数の解釈、音量曲線、ノイズの数値、画像合成と境界ピクセル。

ゲームパッドは SDL3 の接続順で番号を付け、左右スティック、十字キー、ボタン、リピートとキー割り当てを扱う。パッド 0 の既定割り当ては矢印キーと Z・X・C。`pad_lstick` と `pad_rstick` は X・Y の配列で返す。方向キーのしきい値は軸の約 50% に設定した。各定数の数値、軸配置、リピートと複数割り当ては参照版での確認が必要。

`Input.set_cursor` は SDL3 のシステムカーソルを利用し、`IDC_HELP` は標準矢印、`IDC_UPARROW` は上方向のリサイズカーソルで代用する。`Window.active?` は入力フォーカスを取得する。

マウスのホイールは SDL3 の縦方向の値を累積し、整数部分を返す。ボタン定数の数値、ホイールの単位、図形の境界ピクセルは参照版との比較が必要。

キー定数は DirectInput の値を使い、SDL3 の物理キー番号から変換する。一部の特殊キー（`K_ABNT_C1`、`K_ABNT_C2`、`K_AT`、`K_AX`、`K_UNLABELED`、`K_COLON`、`K_STOP`、`K_CALCULATOR`、`K_UNDERLINE`、`K_MYCOMPUTER`、`K_MAIL`）は定数のみ定義。日本語配列やキーリピートの挙動は参照版との照合が必要。 [DirectInput 定数](https://github.com/microsoft/win32metadata/blob/main/generation/WinSDK/RecompiledIdlHeaders/um/dinput.h) [SDL3 スキャンコード](https://wiki.libsdl.org/SDL3/SDL_Scancode)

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

自動テストでは Hayabusa の `require "dxruby"` から公開 API を取得し、マトリクスで実装済みとした項目の欠落を検出する。Windows 参照版との挙動比較は別途必要。32-bit Windows Ruby 2.6 + DXRuby 1.4.6 環境が準備できたら、公開 API の実測 JSON を採取し、CSV マトリクスと照合する（実機での採取・照合はまだ未実施）。

```powershell
ruby tools/dxruby/dump_runtime_api.rb --output dxruby-1.4.6-runtime.json
bundle exec ruby tools/dxruby/reconcile_matrix.rb --runtime dxruby-1.4.6-runtime.json
```

`reconcile_matrix.rb` は `--json` で JSON 出力、`--strict` で静的 API に差分がある場合のみ非 0 終了を返す。`Shader` の `setter/getter` は動的アクセサー宣言として照合対象外（`dynamic` 区分）に分類し、`--strict` の不一致判定には含めない。

## ライセンス

公式マニュアルは DXRuby 本体を zlib/libpng ライセンスと記載し、RubyGems メタデータも同ライセンスを示す。資料中の画像には別の著作権条件がある。ライブラリの配布物を同梱する場合は実物のライセンス表示と依存物を確認する。 [公式マニュアル](https://github.com/mirichi/dxruby-doc/blob/7c5a27fb2d0a0e7dcb515737d3a7c911c7751cd0/source/index.md)
