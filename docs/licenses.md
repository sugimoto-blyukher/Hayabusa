# Phase 0〜1 依存ライセンス台帳

Phase 0〜1 時点で確定済みの構成要素・外部依存・参照資料のライセンス一覧と、後続 Phase で決定予定（TBD）の依存分類をまとめる（[実装仕様書 §16](implementation-spec.md#16-ライセンス貢献保守)）。

## 1. Phase 0〜1 時点で確定済みの構成要素・依存

| 対象 | 版・固定状態 | ライセンス | 用途・配布上の位置づけ | 参照 |
|---|---|---|---|---|
| Hayabusa 本体 | 開発中（Phase 0〜1） | MIT | エンジン本体・GUI エディタ・自作検証コード | [LICENSE](../LICENSE) |
| CRuby | 実行環境依存（Linux/Windows 検証中、最低・推奨版は TBD-03） | BSD-2-Clause / Ruby License | エンジンの標準実行ランタイム | [implementation-spec.md §12](implementation-spec.md#12-cliruby-ランタイム配布) |
| Ruby-FFI | `Gemfile` で `~> 1.17.0` 指定（`Gemfile.lock` は未コミット、Phase 0 検証時は `1.17.0`。Linux CI は `ruby-ffi` パッケージを使用） | BSD-3-Clause | SDL3 / Vulkan 1.2 の直接呼び出し | [Gemfile](../Gemfile), [phase0-probe.md](phase0-probe.md), [phase0.yml](../.github/workflows/phase0.yml) |
| SDL3 | Windows CI は `3.2.10`（`SDL3-3.2.10-win32-x64.zip`、SHA-256: `197bb53ce30428c35c84058a3e64215458e9025b5f29cd93c110c2b41f2cfa03`）を固定取得。Linux CI（Debian 13）は `libsdl3-0` / `libsdl3-dev`、Linux セットアップスクリプトは未導入時に `SDL3-3.2.10.tar.gz`（SHA-256: `f87be7b4dec66db4098e9c167b2aa34e2ca10aeb5443bdde95ae03185ed513e0`）を CMake 導入 | zlib | ウィンドウ生成、入力、プラットフォーム抽象化 | [phase0-probe.md](phase0-probe.md), [phase0.yml](../.github/workflows/phase0.yml) |
| Vulkan-Headers | 生成済み Ruby-FFI 構造体定義は `v1.4.309` の `registry/vk.xml`（SHA-256: `1adbeb17c00be04771aac41bbb33850ff83c3503b42dcb2a25a96b4fd79c7e07`）基準。Linux CI（Debian 13）は `libvulkan-dev` を版固定なしで導入して ABI 照合を実施 | Apache-2.0 または MIT（ファイルの SPDX 表記に従う） | Ruby-FFI 構造体定義生成元・ABI 照合用ヘッダ（実行時は OS/GPU ベンダー提供の Vulkan ローダーおよびドライバを利用） | [bindings/vulkan/README.md](../bindings/vulkan/README.md), [phase0-probe.md](phase0-probe.md), [phase0.yml](../.github/workflows/phase0.yml) |

### 開発・ビルド・検証時のみ利用する依存

ゲーム配布物には含めない。

| 対象 | 用途 | ライセンス | 参照 |
|---|---|---|---|
| `csv` / `minitest` / `rexml` | Ruby gem（DXRuby 互換マトリクス照合、テスト実行、`vk.xml` 解析）。Linux CI では `ruby-minitest` / `ruby-rexml` パッケージを利用 | BSD-2-Clause / MIT | [Gemfile](../Gemfile), [phase0.yml](../.github/workflows/phase0.yml) |
| `glslang`（`glslangValidator`） / `glslc` | ビルド時の GLSL → SPIR-V（Vulkan 1.2）コンパイラ（生成済み `.spv` を同梱） | Apache-2.0（glslang は BSD-3-Clause 等も含む） | [tools/compile_shaders.rb](../tools/compile_shaders.rb) |
| `vulkan-validationlayers` / `mesa-vulkan-drivers` | CI・開発時の Vulkan Validation とソフトウェアレンダラ（lavapipe）検証 | Apache-2.0 / MIT | [phase0.yml](../.github/workflows/phase0.yml) |

## 2. 互換参照環境・参照資料

| 対象 | 版 | ライセンス | 用途・制約 | 参照 |
|---|---|---|---|---|
| DXRuby（参照 gem / 公式マニュアル） | `1.4.6` | zlib/libpng | Windows 参照実行および互換仕様確認のみに使用。Hayabusa のゲーム配布物には同梱しない | [dxruby-1.4.6.md](compatibility/dxruby-1.4.6.md) |

- 公式マニュアル内の画像および既存ゲームのアセットには別の著作権条件が存在するため、Hayabusa の独自資産やテスト素材として再配布しない（[実装仕様書 §9.2](implementation-spec.md#92-実装方法)）。

## 3. 後続 Phase で決定予定（TBD）の依存分類

以下のライブラリおよび固定版は、Phase 0〜1 時点では未採用・未確定であり、必要となる Phase で性能・ライセンス・配布条件を比較して確定する（[実装仕様書 §17](implementation-spec.md#17-未決事項リスク登録)）。

| 分類 | 想定用途 | 関連 TBD | 決定予定時期・制約 |
|---|---|---|---|
| 画像デコーダ | PNG / JPEG および DXRuby 1.4.6 互換で必要な画像形式のデコード | TBD-05 | Phase 2〜3 までに選定 |
| 音声デコーダ / ミキシング | WAV / OGG Vorbis 等のデコード・再生補助 | TBD-05 | Phase 3 までに選定 |
| フォントラスタライザ | TTF / OTF 読み込み、グリフキャッシュ、UTF-8・日本語描画 | TBD-05 | Phase 2〜3 までに選定 |
| 3D アセットローダー | glTF 2.0 / GLB の読み込み | TBD-05 | Phase 2〜3 までに選定 |
| cimgui / Dear ImGui およびバックエンド | インプロセス GUI エディタおよび SDL3 / Vulkan バックエンド | TBD-06 | Phase 5 までに選定。エディタビルド専用とし、ゲーム配布ビルド（`ENGINE_WITH_EDITOR=0` 相当）には含めない |

## 4. 配布・保守上の遵守事項

- 配布ビルドには、同梱するすべての外部ライブラリ・フォント・アセットの著作権表記、ライセンス本文、必要な notices を含める。
- ゲーム配布ビルドにエディタ専用モジュール（Dear ImGui / cimgui 関連ファイルおよびネイティブ依存）を混入させない。
- 生成バインディング（`bindings/vulkan/generated_structs.rb` 等）は生成元のバージョン/ハッシュと生成手順を記録し、手修正を避ける。
