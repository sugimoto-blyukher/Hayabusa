# Ruby製軽量2D・3Dゲームエンジン 実装仕様書

| 項目 | 内容 |
|---|---|
| 文書番号 | ENG-IMPL-001 |
| 版 | v0.4 |
| 策定日 | 2026-12-31 |
| 状態 | R1〜R4 決定済み・実装前レビュー用（未実装） |
| プロジェクト名 | 未定（本文・コード例では仮に `Engine` と表記） |
| ライセンス | MIT |

本書はこれまで合意した設計方針を、実装の責務・インターフェース・処理順序・受け入れ条件へ落とし込んだものである。実装済み機能を記録した文書ではない。v0.2 では GUI エディタをインプロセス Dear ImGui（cimgui）方式に変更した。v0.3 では §17.1 の4論点を決定し、各実装章、MVP 範囲、試験条件を更新した。Vulkan 直接制御を採用し、最低バージョンは従来の 1.2 を維持する。v0.4 では DXRuby 互換対象を 64-bit 対応前の 1.4.6 に固定した。

- **必須**：MVP のリリース条件。ユーザーと合意した機能・制約を含む。
- **設計案**：実装を開始できるよう本書で具体化した初期案。実装前レビューで変更可能。
- **将来**：モジュール境界を考慮するが、MVP の実装・試験対象外。
- **TBD**：決定に実測・調査または追加合意を要する事項。

## 1. 目的と範囲

### 1.1 目的

DXRuby の簡潔なゲーム制作体験を継承しつつ、Ruby を主実装言語とする軽量な Vulkan ベースの 2D・3D ゲームエンジンを開発する。教育専用ではなく実用的な代替基盤を目指す。低性能な CPU・内蔵 GPU・限られたメモリでもゲームを制作・実行しやすくすることを設計の優先事項とする。

### 1.2 設計原則

1. 2D と 3D を初期リリースから併用可能にする。
2. ゲームコードは Ruby。エンジン本体も Ruby を中心とし、C は測定で特定した性能上のボトルネックに限定する。Ruby-FFI を基本とし、必要箇所をランタイム非依存の共通 C ABI ライブラリとして実装する。
3. DXRuby ライクな命令型 API と DSL を提供する。独立した DXRuby 完全互換レイヤーを MVP から搭載する。
4. OOP の簡易 API とコンポーネント型の高度な API は同じ内部コアを利用する。
5. GUI エディタは Dear ImGui（cimgui）を使用したインプロセスの Ruby 実装とする。エンジンと描画デバイスを共有し、リリースビルドではエディタ専用モジュール・ネイティブ依存を除外する。
6. 不使用機能を初期化しない。高度な描画、外部物理エンジン、ネットワーク等は必要時のみ有効にする。
7. 実装コスト・移植性・実測性能のバランスを取り、単なる機能数を競わない。

### 1.3 動作環境

| 対象 | MVP | 将来 |
|---|---|---|
| Linux x86-64 | エンジン・GUI・配布 | 継続 |
| Windows x86-64 | エンジン・GUI・配布 | 継続 |
| Linux ARM64 | 対象外 | エンジン・配布を拡張 |
| Android ARM64 | 対象外 | エンジン・配布を拡張 |
| Vulkan 1.2 対応 SBC | 対象外 | 実機評価・対応 |
| **macOS** | **対象外** | **対象外** |

MoltenVK・Metal・macOS 向け CI は実装しない。将来の SBC 対応は CPU アーキテクチャだけで保証せず、GPU、ドライバ、OS、必要な Vulkan 機能を実機で確認する。モバイル向け GUI エディタは必須としない。

## 2. 機能要件とリリース境界

| ID | 機能 | MVP の実装範囲 | 将来の拡張 |
|---|---|---|---|
| F01 | Runtime | CRuby、ゲームループ、ログ、設定、エラー処理 | mruby 対応プロファイル |
| F02 | Platform | SDL3、ウィンドウ、入力、音声デバイス | Android、ARM64 |
| F03 | Graphics | Vulkan 1.2 直接制御、Forward Rendering、動作機能検査 | Forward+ 等の任意拡張 |
| F04 | 2D | 基本図形、画像、スプライト、文字、バッチ描画 | タイルマップ等 |
| F05 | 3D | メッシュ、カメラ、テクスチャ、基本照明、深度、2D 合成 | PBR、影、アニメーション |
| F06 | Math | 固定次元のベクトル、行列、四元数、変換 | 実測に応じ C 高速化 |
| F07 | Entity/Scene | OOP、コンポーネント、任意シーン管理 | 高度な ECS 最適化 |
| F08 | Resource | 実行時ロード、共有キャッシュ、非同期ロード、寿命管理 | 事前変換・パッケージ化 |
| F09 | Collision | 独自 2D/3D 基本衝突判定、レイキャスト、トリガー、物理バックエンドの拡張境界 | 剛体、摩擦・反発、外部物理バックエンド |
| F10 | Audio | BGM、効果音、音量・停止 | 高度な音響処理 |
| F11 | Network | TCP/UDP、クライアント・サーバー、非同期通信 | LAN 自動検出、状態同期、ラグ補償、マッチメイキング等 |
| F12 | DXRuby | 独立した完全互換レイヤー（DXRuby 1.4.6 の全公開 API・観測可能な挙動） | 対象版追加 |
| F13 | Editor | インプロセス Dear ImGui/cimgui、シーン編集、GPU テクスチャ直接プレビュー、実行・停止 | 高度な制作・解析支援 |
| F14 | Packaging | Gem、CLI、ランタイム同梱配布 | 追加 OS・CPU |
| F15 | Observability | FPS・フレーム時間・メモリ・描画統計 | 詳細トレース |

F01〜F15 を記載の範囲で MVP 必須とする。LAN 自動検出、高度なネットコード、本格的な物理演算は後期に移す。互換レイヤーが要求する挙動の実装を除き、簡易重力・移動処理は任意とする。DXRuby 完全互換と GUI エディタは MVP から除外しない。途中の PoC・開発者向けアルファとは区別する。

## 3. 全体アーキテクチャ

```text
One engine process (CRuby)
  Game application (Ruby)        Editor UI (Ruby, editor build only)
           |                       | cimgui → Dear ImGui
  DXRuby adapter (required; optional use)          | EditorSession / EditCommand
           |                       |
  +--------+-----------------------+-------------------+
           Public API / DSL / Scene / Entity / Component
                             |
  Runtime / Resource / Math / Collision / Audio / Network
                             |
              Renderer2D / Renderer3D / Render queue
                             |
       Vulkan 1.2 direct / Ruby-FFI             Platform backend
       Offscreen game texture → ImGui draw        SDL3
                             |                      |
                             +--------- OS/GPU -----+
```

エディタは同一 CRuby プロセス内の任意モジュール。ゲーム用 Renderer / Graphics / SDL3 を再利用し、エディタとゲームは同一グラフィックスデバイスで動作する。通常のゲーム配布ビルドではエディタモジュール・cimgui・ImGui バックエンドを組み込まない。各モジュールは公開 API または明示された内部インターフェースを通じて接続し、ゲームコードにネイティブ GPU ハンドルを要求しない。独立した完全互換アダプターを標準機能とし、利用する場合にロードする。Vulkan は SDL3 GPU API を経由せず直接制御する。

### 3.1 モジュール責務

| モジュール | 責務 | 依存方向 |
|---|---|---|
| Core | ライフサイクル、設定、時計、イベント、ワーカー | OS 抽象層 |
| Platform | SDL3 の初期化・ウィンドウ・入力・オーディオデバイス | SDL3 binding |
| Graphics | デバイス、キュー、メモリ、画像、バッファ、パイプライン、同期 | Vulkan Ruby-FFI binding、Platform |
| Renderer | 描画キュー、2D/3D 描画、バッチ、描画ターゲット | Graphics、Math、Resource |
| Resource | ローダー、キャッシュ、共有ハンドル、予算、解放 | Core、用途別ローダー |
| Math | Vector/Matrix/Quaternion/Transform 等 | Ruby 標準機能、任意の C 高速化 |
| Entity | ID、コンポーネントストア、システム登録 | Core、Math |
| Scene | シーンスタック、入退場、所属エンティティとリソース | Entity、Resource |
| Collision | 形状・交差・レイキャスト・空間検索 | Math、Entity |
| Audio | 音声ロード、再生キュー、ミキシング制御 | Platform、Resource |
| Network | TCP/UDP、フレーミング、接続、受信イベント | Ruby Socket、Core |
| Compat | DXRuby 公開 API の写像、互換挙動 | Public API、内部互換用アダプター |
| Editor（editor build のみ） | cimgui UI、編集セッション、シーン操作、テクスチャ直接プレビュー、診断 | Core、Scene、Renderer、Platform、Graphics、cimgui binding |

下位モジュールから Compat や Editor を参照しない。エディタは描画済みテクスチャと公開/内部 API を借りる。依存の循環は原則禁止する。

### 3.2 リポジトリ構成（設計案）

```text
engine/
├── lib/
│   ├── engine.rb
│   ├── dxruby.rb                  # 互換エントリポイント（仮）
│   └── engine/
│       ├── core/                 # runtime, config, clock, worker
│       ├── platform/             # SDL3 backend
│       ├── graphics/             # Vulkan backend
│       ├── renderer/             # 2D, 3D, render queue
│       ├── resource/
│       ├── math/
│       ├── entity/
│       ├── scene/
│       ├── collision/
│       ├── audio/
│       ├── network/
│       ├── compat/dxruby/
│       └── editor/                # Ruby UI、EditSession（editor build のみ）
├── bindings/
│   ├── vulkan/                   # registry, generator, generated Ruby FFI
│   ├── sdl3/                     # native declarations
│   └── cimgui/                   # editor 専用 C ABI bindings
├── native/                       # 共通 C ABI による任意の高速化ライブラリ
├── editor/                       # cimgui/ImGui build config、backend integration
├── shaders/                      # GLSL sources + generated SPIR-V
├── schemas/                      # project, scene definitions
├── tools/                        # CLI、配布、バインディング生成
├── examples/
├── spec/                         # Ruby test suite
├── benchmarks/
├── docs/
├── Gemfile / engine.gemspec
└── LICENSE
```

MVP は標準機能を単一 Gem とする構成案を維持する。エディタ用とゲーム配布用は同じエンジンコードから別ビルドプロファイルで生成する（§10.2）。エディタは別プロセスではなくエディタビルド内の機能である。外部物理や事前変換ツールは独立 Gem に分割できる構造とする。

## 4. API とゲーム実行モデル

### 4.1 公開 API の初期案

クラス名・引数・戻り値の例は新規 API の設計案であり、DXRuby 互換 API の正確な定義とは別である。

| API | 責務・基本契約 |
|---|---|
| `Engine.configure { ... }` | 起動前に設定。実行中の変更は許可された項目のみ |
| `Window.loop { |dt| ... }` | 簡易命令型ループ。dt は秒、ブロックは描画フレームごとに実行 |
| `Window.run { fixed_update / update / draw }` | 固定ロジック・可変更新・描画の登録 |
| `Window.draw2d { ... }` | 2D 描画コマンドをキューへ追加 |
| `Window.draw3d(camera) { ... }` | カメラを指定した 3D 描画をキューへ追加 |
| `Image.load(path)` / `Model.load(path)` | 共有アセットハンドル取得、失敗時は型付き例外 |
| `Sprite.new(image)` / `Model.new(mesh)` | 描画可能エンティティの簡易ファサード |
| `Input.key_down?(key)` / `key_pressed?(key)` | 継続状態と押下エッジを区別 |
| `world.create_entity` / `entity.add_component(c)` | 高度なコンポーネント管理 |
| `SceneManager.push/pop/replace` | 安全点でシーン遷移を適用 |
| `Sound.load(path)` / `sound.play` | 音声資産を取得し再生ハンドルを返す |
| `handle.dispose` | このハンドルの所有参照を解放。二重呼び出しは安全 |
| `Engine.stats` | フレーム時間、描画回数、メモリ等の読み取り専用スナップショット |

```ruby
require "engine"  # 仮名

Engine.configure do
  runtime.tick_rate = 60
  runtime.worker_threads = 2
  graphics.preset = :low
  graphics.render_scale = 1.0
end

Window.width = 1280
Window.height = 720
player = Sprite.new(Image.load("assets/player.png"))
model = Model.load("assets/player.glb")
camera = Camera.new(0, 3, 8)

Window.run do
  fixed_update do |dt|
    player.x += 120 * dt if Input.key_down?(:right)
  end
  update do |dt|
    model.rotation.y += dt
  end
  draw do
    Window.draw3d(camera) { model.draw }
    Window.draw2d { player.draw }
  end
end
```

簡易モードではプロジェクトファイルもシーンファイルも必須としない。ゲーム側から GPU の draw 命令を即時発行せず、Ruby API はフレーム内の描画キューを作る。

### 4.2 ゲームループ

標準は単一のメインスレッドで固定更新と可変更新・描画を行う。単調増加時計を使用し、時刻の変更による影響を避ける。

```text
start / initialize
while running:
    elapsed = monotonic_time - previous_time
    elapsed = clamp(elapsed, 0, max_delta)
    poll SDL events and collect input state
    drain worker/network result queues (bounded)
    apply pending scene changes at safe point
    accumulator += elapsed
    while accumulator >= fixed_dt and steps < max_fixed_steps:
        fixed_update(fixed_dt)
        accumulator -= fixed_dt
    if step limit exceeded:
        discard excess whole ticks; record overload metric
    update(elapsed)
    collect render commands (interpolation alpha = accumulator / fixed_dt)
    submit rendering / present when drawable
    reap completed GPU resources
    apply frame limiter
shutdown in reverse dependency order
```

初期値案：固定更新 60 Hz、描画上限 60 FPS、最大固定更新 5 回/フレーム、最大 dt 250 ms。遅延時は処理の無制限な追いつき（spiral of death）を防止する。時刻の切り捨ては統計に記録する。入力の押下エッジは固定更新が 0 回のフレームでも消えないよう消費規則を定義する。物理・衝突の更新は固定更新側を推奨し、DXRuby 互換モードのタイミング規則は別途対象版に合わせる。

### 4.3 スレッド・非同期

- メインスレッド：SDL ウィンドウ及びイベント操作、ゲームロジック、コンポーネント変更、描画命令の記録、GPU キュー投入を所有する。
- ワーカー：ファイル I/O、アセットのデコード、ネットワーク I/O 等。GPU オブジェクトを勝手に更新しない。結果はスレッドセーフなキューに返し、メインスレッドで反映する。
- ワーカー数は設定可能（設計案：既定 2、0 なら同期経路）。キュー上限とキャンセルを実装する。無制限なタスク投入を許さない。
- CRuby の GVL を考慮する。I/O と CPU 並列処理を区別し、CPU 重処理を無条件に Ruby Thread へ移すことはしない。FFI の blocking 指定や C 拡張で GVL を解放する場合は Ruby オブジェクトへのアクセス規約を守る。
- C 高速化はベンチマーク比較で効果が確認された範囲だけ採用。フォールバック Ruby 実装と同一のテストを用意する。

### 4.4 ネイティブ境界とランタイム移植性

標準 CRuby では Ruby-FFI によって Vulkan・SDL3・cimgui などの C ABI を直接呼び出す。Vulkan 全 API を C で再ラップしない。性能測定で必要となった計算・バッチ処理は `native/` の小さな共通 C ABI ライブラリへ切り出し、Ruby ランタイムの内部表現・Ruby オブジェクト・GVL に依存させない。必要な外部 C ABI ラッパー（cimgui backend 等）は別途薄く保つ。

```text
CRuby                       mruby (future)
  | Ruby-FFI                   | dedicated adapter
  +-------------+--------------+
                |
          common C ABI library (optional acceleration)

CRuby → Ruby-FFI → Vulkan / SDL3 / cimgui (direct binding)
```

共通 C ABI の契約（設計案）：固定幅の整数、明示長のバッファとポインタ、サイズ/アラインメント、エラーコード、所有者・解放 API を明記する。ランタイム固有オブジェクトを ABI に渡さない。関数がブロックするか、スレッドセーフかを定義する。Ruby を実行中の C callback や GVL 解放中に Ruby オブジェクトを不正に操作しない。将来 mruby 側は専用バインディングから同一 ABI を再利用する。mruby 向けの Vulkan/SDL3 連携や Gem 互換性は別途実装・検証を要し、共通 C ABI の採用だけで保証しない。

## 5. グラフィックス実装（Vulkan 1.2 直接制御）

Vulkan の直接制御を採用する。最低バージョンは既定の 1.2 を維持し、Vulkan 1.3 を必須としない。SDL3 はプラットフォーム層に限定し、SDL3 GPU API と SDL Renderer は描画バックエンドに使用しない。

### 5.1 バインディング・デバイス初期化

Vulkan 1.2 を最低要件とし、1.1 へのフォールバックは実装しない。Linux/Windows の ABI、ポインタ幅、構造体アラインメント、列挙値を正確に扱う。公式 `vk.xml` を固定リビジョンで管理し、必要な Ruby-FFI 定義を生成する。関数ポインタはグローバル・Instance・Device の各ディスパッチ区分でロードする。SDL3 の FFI 定義も固定版ヘッダに基づく。

初期化順序：

1. SDL3 を初期化し、ウィンドウを Vulkan 向けに作成する。エディタモードではエディタ用のウィンドウとスワップチェーンを一つ持ち、シーンを別のオフスクリーン描画ターゲットに描画する。独立したゲームプレビュー用ウィンドウは必須としない。
2. SDL が要求する Instance extension を取得し、Vulkan loader の対応版を確認、Instance を作成する。
3. 通常表示では SDL 経由で Surface を作成する。
4. Physical Device、API version、Queue Family、Surface 対応、拡張、個別 feature bits、limits、メモリヒープを列挙する。
5. 要件を満たす GPU を選択し、Logical Device と Queue を作る。Window モードでは `VK_KHR_swapchain` が必須。Graphics / Present が同一 queue family であれば優先する。
6. CommandPool、各フレーム用 CommandBuffer、同期オブジェクト、メモリ管理、スワップチェーン/オフスクリーンターゲット、深度画像、RenderPass、Framebuffer、Pipeline を初期化する。

Timeline Semaphore を使用するため有効化する。Descriptor Indexing 等の追加機能は対応 feature bits を確認して利用する。1.2 準拠であることと特定のオプション機能が利用可能であることを混同しない。Descriptor Indexing 非対応時も同じ Forward Renderer が通常の descriptor set を用いて動作する。1.3 の Dynamic Rendering / Synchronization2 は必須にしない。MVP では RenderPass と Vulkan 1.2 の同期 API を利用する。

### 5.2 フレーム処理と同期

- Frames in flight：設計案 2。メモリ制約に応じて 1 に変更可能。
- GPU 完了追跡・遅延解放には Timeline Semaphore の増加値を用いる。
- Swapchain の acquire/present では Binary Semaphore を使用する。Acquire 用はフレームの再利用と整合させ、present 待ち semaphore はスワップチェーン画像単位で再利用するなど、present による消費が完了したことを保証してから再利用する。
- `VK_ERROR_OUT_OF_DATE_KHR` / `VK_SUBOPTIMAL_KHR` / ウィンドウサイズ変更を処理し、必要時にスワップチェーンを再作成する。最小化等で描画サイズが 0 の間は描画を休止する。
- フレームごとの `vkDeviceWaitIdle` は禁止。例外的な再構築・終了時は安全性を優先する。
- `VK_ERROR_DEVICE_LOST` は明示的な致命エラーとして報告する。MVP で自動復旧は保証しない。

通常のフレーム：待機済みフレームスロット取得 → イメージ取得 → 描画キューのソート・バッチ → コマンド記録 → Submit → Present → 完了値に基づく遅延解放。エディタのオフスクリーンシーンパス自体では acquire/present を行わない。GUI パスでシーン画像を直接サンプリングし、エディタ用スワップチェーンに合成して提示する（§10.4）。

### 5.3 Forward Renderer

初期描画順（設計案）：クリア → 不透明 3D（深度テスト/書き込み）→ 透過 3D（深度テスト、深度書き込みなしを基本とし遠方からソート）→ 2D/HUD（明示的なレイヤー順、必要なブレンド）→ 出力。2D 専用ゲームでは不要な 3D の深度・パイプラインを初期化しない。

| 項目 | 仕様 |
|---|---|
| 2D 描画 | Sprite / 線・矩形・円等 / Text、UV、色、回転、スケール、レイヤー、クリッピング |
| 2D バッチ | 同一描画状態・テクスチャの隣接コマンドをまとめる。透過の描画順序を勝手に変更しない |
| 3D メッシュ | 頂点 position/normal/UV、index buffer、モデル変換 |
| 3D カメラ | 透視投影・平行投影、view matrix、near/far |
| 照明 | 環境光、方向光を必須。点光源の上限は初期実測で定める |
| マテリアル | unlit と簡易 diffuse（設計案）、テクスチャ・色・透明度 |
| インスタンシング | 同一 mesh/material/pipeline の繰り返し描画を集約 |
| シェーダー | GLSL からビルド時 SPIR-V を生成。Vulkan 1.2 ターゲット。配布ゲームにコンパイラ不要 |
| パイプライン管理 | shader、vertex layout、blend/depth、render pass 等をキーとして再利用 |
| 画質 | render_scale、MSAA、FPS 上限等を変更可能。低負荷を既定とする |

後期の Forward+、PBR、影、ポストプロセス、スケルタルアニメーションは任意。MVP の描画に必須としない。2D と 3D は同一の Graphics Context を共有する。

### 5.4 メモリ・描画負荷の制御

- 大きな GPU メモリブロックから用途・memory type 別にサブアロケーションする。alignment、memoryTypeBits、専用割り当て要件、non-coherent atom size を尊重する。
- GPU の device-local 領域と host-visible 領域を使い分ける。UMA を前提に固定コピー経路を強制しない。非 coherent メモリの flush/invalidate を行う。
- フレーム一時データはリングバッファ等で再利用し、完了前に上書きしない。
- FFI::Struct、ネイティブバッファ、描画コマンドを再利用し、毎フレームの大量 Ruby オブジェクト生成を避ける。
- `draw_calls`、`triangles`、`pipeline_binds`、`descriptor_updates`、転送バイト数、GPU 割当量を統計に含める。
- Virtual memory・RSS 含めた OS のメモリ値と、エンジンが把握する Vulkan 割り当て量を別々に報告する。

## 6. 数学・座標・シーンモデル

| 項目 | 実装方針 |
|---|---|
| 型 | Vector2/3/4、Matrix3/4、Quaternion、Transform、AABB、Ray |
| 2D | 左上原点、+X 右、+Y 下、論理ピクセル単位 |
| 3D | 右手系、+Y 上、カメラ前方 -Z、メートルを基本単位 |
| 行列 | column-major 格納。列ベクトル、`clip = P * V * M * position` を標準とする（設計案） |
| 精度 | Ruby Float、GPU への転送時に FP32 に変換 |
| 角度 | 内部ラジアン、公開 API では明示的な度/ラジアン変換を提供 |
| Vulkan clip-space | 深度 0〜1。画面 Y の変換は射影または viewport の一箇所で行い、二重反転しない |

演算結果を返す非破壊 API と、アロケーションを抑える in-place API を用意する設計とする。単位行列、逆行列、非可逆条件、正規化、ゼロ長ベクトル、Quaternion の回転を単体試験する。

### 6.1 Entity / Component

- Entity は世代付き ID（設計案）で参照し、削除済み ID の再使用を検出する。
- Component は型ごとのストアに保持。Transform、SpriteRenderer、MeshRenderer、Camera、Light、Collider、Script を標準候補とする。
- OOP の Sprite/Model 等は内部 Entity/Component のファサードとする。別々のゲーム状態を二重保持しない。
- System はコンポーネント集合に対して動作する。初期は Ruby の Hash/Array 等で実装し、密なストレージや C による最適化は実測後に決める。
- 作成/削除/親子変更は安全な更新点で反映し、イテレーション中の構造変更で例外や欠落が生じないようキュー化する。
- Transform の親子関係は循環を禁止し、ローカル→ワールド変換をキャッシュする。

### 6.2 Scene

Scene はエンティティ集合と所有リソースを管理する。`enter`, `update`, `fixed_update`, `draw`, `pause`, `resume`, `exit` をフックとし、未実装フックは no-op とする設計。`push`, `pop`, `replace` はフレーム境界に適用する。一時停止中の下位シーンは更新しないことを既定とし、描画可否は設定する。共有リソースはシーンの終了だけで強制解放しない。

コード主体のゲームでは SceneManager を使用せず、`Window.loop` の中で状態を管理できること。

## 7. リソース管理とアセット

### 7.1 ロード・参照・解放

```text
Request → Cache lookup → Decode (worker or sync)
       → GPU upload / audio creation (owner thread)
       → Ready → Shared handle(s)
       → Last reference released / cache eviction
       → GPU completion wait (when applicable) → Destroy
```

ResourceManager は canonical path、形式、読み込みオプションをキーとする（仮想ファイルシステムのキーに拡張可能）。同一キーのロードを集約する。状態は `loading / ready / failed / release_pending / destroyed` を基本とする設計。

- リソース本体と Ruby の Handle を区別する。共有参照カウントは所有ハンドル単位。`dispose` は一つの参照を手放す操作で、他の利用者の画像やメッシュを破壊しない。
- Ruby の GC/finalizer から直接 Vulkan/SDL を呼ばない。最終化は必要時に解放要求を積むだけとし、明示解放・シーン終了を優先する。
- GPU リソースは最終使用 timeline 値以降に破棄。CPU リソースも使用者が存在する間は破棄しない。
- RAM/VRAM 予算、キャッシュの LRU 等を実装。予算超過時は未参照キャッシュを先に解放し、必要ならロードを失敗として返す。参照中リソースの無断破壊は禁止。
- 非同期ロードはポーリングまたは完了イベントによって結果を返す設計。ゲームロジックをワーカーから直接呼ばない。

### 7.2 ローダー拡張境界

```ruby
# 概念インターフェース
class AssetLoader
  def supports?(source, media_type); end
  def decode(source, options); end      # CPU 側の中間データ
  def realize(decoded, context); end    # 必要なネイティブ資源を確保
end
```

MVP は生アセットを直接ロードする。将来の Asset Compiler は共通中間表現・ローダー登録に接続する。コンパイラやエンジン専用のアセットコンテナを MVP の必須依存にしない。

| 分類 | MVP 初期候補（最終表は TBD） | 注意 |
|---|---|---|
| 画像 | PNG、JPEG | 互換レイヤーが要求する追加形式を精査 |
| 3D | glTF 2.0 / GLB | mesh、node、geometry、texture、基本 material を対象。アニメーション等は明示的に非対応 |
| 音声 | WAV、OGG Vorbis | コーデック選定・ライセンス確認が必要 |
| フォント | TTF、OTF | グリフキャッシュ、UTF-8、日本語文字表示 |
| シェーダー | SPIR-V | GLSL ソースは開発ビルド側で変換 |
| シーン・設定 | UTF-8 JSON | schema_version 必須 |

利用するデコーダ、フォントラスタライザ等の外部依存は固定版・ライセンス・配布可否とともに決定する。SDL3 core のみで全形式の decode を実装できると仮定しない。巨大・不正なアセットのサイズとパスを検証する。

## 8. 衝突判定・音声・ネットワーク

Collision と Network は MVP 必須。ただし基本衝突判定・基本通信に限定し、剛体シミュレーションと高度なネットコードは後期実装とする。外部物理バックエンドの拡張境界のみ MVP に置く。Audio の既定方針は変更しない。

### 8.1 Collision

MVP では独自 Ruby ライブラリを置く。Circle/AABB2、Sphere/AABB3、点との交差、Raycast、Trigger の基本機能を提供する。最低限の形状組み合わせ（AABB 同士、球/円同士、球/円対 AABB、各形状に対するレイ）を試験する。境界接触を衝突に含めることを既定案とし、DXRuby 互換時は対象版の挙動に合わせる。回転形状・連続衝突・剛体・摩擦・反発・ジョイントは将来。ただし DXRuby 対象版が要求する衝突形状や挙動は完全互換の実現に必要な範囲で実装する。簡易重力・移動処理は任意。

広域判定と狭域判定のインターフェースを分離する。MVP の広域判定は小規模向けに単純方式から開始し、実測に応じ空間ハッシュ等に差し替える。トリガーは enter/stay/exit イベントを固定更新単位で発行する構成とする。

将来の `PhysicsBackend` の骨格のみ定義する：`create_body`, `destroy_body`, `step(dt)`, `set_transform`, `get_transform`, `query`, `contacts`。MVP は外部物理エンジンを読み込まない。Jolt/Box2D 等の接続は将来の候補であり採用済みではない。

### 8.2 Audio

SDL3 audio device/stream を使用し、標準 API から load/play/pause/resume/stop/volume/loop を操作する。BGM と SE のバス、同時再生数上限を設ける設計。長い BGM はストリーミング再生を検討し、短い SE はデコード済み共有バッファを用いる。リアルタイムコールバック内で Ruby の重い処理、GC 誘発やファイル I/O を行わない。必要なミキシングは外部ライブラリ又は安全なバッファ投入方式で行う。音声不要時はデバイスを初期化しない。

### 8.3 Network

Ruby Socket を基盤とする TCP/UDP 通信 API。MVP はクライアント・サーバー、接続・受け付け・切断・非同期 send/receive・イベント通知を提供する。LAN 内サーバーの自動探索、ゲーム状態複製、ラグ補償、ロールバック、マッチメイキングは後期実装とする。既知の IP アドレス・ポートを指定した LAN 接続は MVP 内で利用できる。

初期仕様案：TCP は byte stream のため 32 bit network byte order の payload length + payload で境界を表現する。UDP は datagram の境界を保ち、配送・順序・重複排除を標準で保証しない。TCP の最大メッセージサイズや送受信待ち行列の上限を設定する。後期の LAN 自動探索は設定可能な UDP ポートと識別子を使う案とする。既定 bind は loopback とし、LAN/public への公開は明示設定とする。

受信データを Ruby のコードとして評価しない。任意データのデシリアライズに `Marshal.load` を使用しない。タイムアウト、不正長、切断、送信キュー過負荷を安全に処理する。ゲーム向け認証・暗号化の完成形は MVP の範囲外であり、インターネット公開用途ではアプリ側の対策が必要であることを文書化する。

## 9. DXRuby 完全互換レイヤー（MVP 必須）

DXRuby ライクな独自 API に加え、独立した完全互換レイヤーを MVP に必須とする。互換対象を DXRuby 1.4.6（2019-02-11 公開）とし、全公開 API と観測可能な挙動を実装・検証する。

### 9.1 互換性の定義

DXRuby 1.4.6 の公開 API と観測可能な挙動を契約とする。公式 1.4.6 リファレンスマニュアルを仕様の一次資料とし、Windows の 1.4.6 参照実装で挙動を照合する。1.4.6 は後継の 1.4.7 による 64-bit 対応前の版である。互換対象は Ruby ソースとその挙動であり、旧 32-bit ネイティブ DLL のバイナリ ABI ではない。本エンジンの実行対象は引き続き Linux/Windows x86-64 とする。1.4.7 固有の追加仕様や既知の不具合の再現は要求しない。既存スクリプトから `require "dxruby"` して、原則としてコード変更なしに動作することをリリース条件とする。互換レイヤーはコアの別レンダラーを作らず、内部の Renderer / Input / Audio / Collision / Math / Resource に変換する。

完全互換とは対象版の**全公開 API**（メソッド、クラス、定数、引数、既定値、戻り値、例外、更新順序・入力・描画・衝突・音声の挙動）をカバーする目標である。一部を未実装のまま完全互換とは表記しない。対象版の非公開内部 API、外部の OS 専用ライブラリに依存する任意コード、実装が規定しない動作は互換性範囲を別途精査する。DXRuby 互換が必要とする画像・文字・描画モード等については、通常 API の暫定形式一覧より優先して MVP の不足を解消する。

### 9.2 実装方法

1. 対象版の公式リファレンス、配布物、ライセンスを確定する。
2. クラス・メソッド・定数・引数を列挙し、互換マトリクスを作成。各 API に `unimplemented / implemented / tested / verified` を付与する。
3. 仕様に基づくアダプターを作り、座標、色、入力定数、時間、画像操作等の違いを吸収する。
4. 実行順序、入力エッジ、描画順、透過ブレンド、ピクセル操作、クリッピング、衝突境界、サウンド、フォントなど、差異が出やすい項目を単独試験する。
5. 元の DXRuby が動作する環境で期待出力を記録し、新エンジンの結果と比較する。画像は差分許容値を明示し、ロジックは可能な限り厳密比較する。
6. 既存の利用許諾を得たゲーム、または独自に作成した試験スクリプトで統合検証する。既存ゲームの素材をエンジンの独自資産として再配布しない。

Windows 上の参照実装との比較、Linux 上の同等スクリプト実行の双方を試験する。実装と試験が終わらない限り「完全互換達成」としない。互換レイヤーのパッケージ名・既存 Gem との衝突回避策は TBD。

## 10. インプロセス GUI エディタ（Dear ImGui / cimgui）

### 10.1 要件・責務

GUI エディタは同一エンジンプロセスに組み込まれる Ruby モジュールとし、Dear ImGui の C API ラッパーである cimgui を利用する。Rust、egui、別プロセスのエディタ、制御用 IPC、プレビュー転送用 CPU 共有メモリは採用しない。Linux/Windows を MVP 動作対象とする。エディタは任意の開発機能であり、ゲーム開発者に GUI を強制しない。

Dear ImGui 本体および適切なプラットフォーム/レンダーバックエンドは外部ライブラリ（C++ 実装を含む）として利用する。cimgui の C ABI から Ruby で操作する。Ruby-FFI を基本に、必要なら薄い共通 C ABI の接続層を用いる（§4.4）。cimgui だけでバックエンド API のすべてが公開されるとは仮定せず、固定版の C ABI ラッパーを必要最小限だけ整備する。GUI の状態管理、編集規則、シーン操作は Ruby に置き、独自のエンジンロジックを C++ 側へ移さない。

```text
Editor-enabled engine process (CRuby)
  SDL3 window + input events
        |
  Ruby Editor UI (cimgui / Dear ImGui)
        |       |
        |       +-- EditorSession / EditCommand / Undo stack
        |                       |
        +--------------- Scene / Entity / Resource
                                |
             Existing Renderer2D / Renderer3D
                                |
             Offscreen color texture (GPU resident)
                                |
             ImGui Image samples the same GPU texture
                                |
             ImGui draw data → final window pass → Present
```

既存のエディタ機能要件を維持する。

| UI | MVP 機能 |
|---|---|
| Hierarchy | Entity の作成/削除/選択、親子関係、順序 |
| Inspector | Transform、基本コンポーネント、値検証 |
| Viewport | 実エンジンによる 2D/3D プレビュー、カメラ操作、選択/座標操作 |
| Assets | ファイル一覧、対応形式の識別、アセット割当 |
| Scene | 新規、開く、保存、切替 |
| Run control | 実行・一時停止・再開・停止、回復可能な実行エラーの表示 |
| Console | ログ、例外、スタックトレース、検索/フィルタ |
| Profiler | FPS、フレーム時間、RAM、GPU 割当量、描画コマンド数 |

### 10.2 ビルド時プロファイルと配布

エディタの有無を**ビルド時フラグ**で切り替え、配布用アーティファクトを分離する。単に非表示にするランタイムスイッチではない。

| 項目 | Editor build | Game / Release build |
|---|---|---|
| ビルドフラグ（仮称） | `ENGINE_WITH_EDITOR=1` | `ENGINE_WITH_EDITOR=0` |
| Ruby editor モジュール | 含む | 除外 |
| cimgui / Dear ImGui / GUI バックエンド | 含む | 除外 |
| ゲーム用 Renderer / Scene / Entity | 共通 | 共通 |
| GUI 向けプレビューターゲット・デバッグ UI | 利用可能 | 自動初期化しない |
| 用途 | ゲーム制作・検証 | 完成ゲームの実行・配布 |

ビルドスクリプトは editor 専用 Ruby ファイル、ネイティブ拡張・DLL/SO、依存パッケージを構成に応じて選別する。Ruby 側もビルド構成を参照し、release で editor ライブラリを `require` / 動的ロードしない。CI で双方の成果物を作り、release に cimgui/ImGui の依存・エディタファイルが含まれないことをパッケージ一覧および依存確認で検証する。フラグ名とパッケージ実装は設計案。

### 10.3 UI、編集セッション、ゲーム状態管理

- SDL3 のイベント取得と ImGui の frame lifecycle、シーン変更、GPU 命令記録をメインスレッドで行う。エディタ用別メインループを作らず `Engine` のゲームループに統合する。固定/可変更新は編集モードの状態に応じて有効化する。
- SDL3 イベントは ImGui のプラットフォームバックエンドにも渡す。UI の入力捕捉フラグ、ビューポートの hover/focus、編集中/実行中の状態を組み合わせてゲーム/カメラへの入力を振り分ける。GUI の文字入力・クリックを誤ってゲームロジックに注入しない。マウス座標をビューポートのローカル座標・描画解像度へ変換する。
- 編集データの正本は Scene JSON と、それを保持する `EditorSession` の編集用状態。`EditCommand`（設計案）を通じてコンポーネント操作を検証し、安全点で反映する。操作履歴で undo/redo、未保存フラグ、原子的な保存を実現する。別プロセス間の revision/patch 同期は不要。
- `Edit` / `Play` / `Pause` の状態遷移を設ける。Play 開始時には編集用状態のスナップショットからゲーム世界を生成する。Stop 時にはプレイ用エンティティ・リソース所有参照を破棄し編集時の状態に復帰する。実行中のゲーム状態を既定で保存シーンに反映しない。
- Ruby スクリプトの実行・停止は協調的なゲームループで制御する。任意のスクリプトを別プロセスで強制停止する仕組みは持たない。GUI による任意コードの双方向編集は対象外。
- Edit 中のプレビューだけではゲームスクリプトを自動実行しない設計とする。Ruby 例外は可能な範囲でエンジン境界で捕捉し、Console に表示して編集状態に戻る。

### 10.4 オフスクリーン描画とゼロコピー表示（必須）

同一 GPU デバイスに配置したゲーム用オフスクリーンテクスチャを、ImGui の画像ウィジェットが直接サンプリングする。ここでのゼロコピーは**ゲームの完成画像を CPU に読み戻し・転送・再アップロードせず、同じ GPU リソースを表示に利用すること**を指す。GPU が画面にサンプリング・描画する処理や、MSAA を使った場合の resolve は必要になり得る。

処理順（設計案）：

1. ウィンドウイベント処理、ImGui NewFrame、Editor のパネル構築と入力制御。
2. ビューポートのサイズを決める。ゼロサイズ・非表示時はシーン描画を抑制する。編集中/プレイ中の状態に従ってゲーム世界を更新する。
3. 既存の Forward Renderer で 2D/3D シーンをオフスクリーン color target に描画する。必要時は深度ターゲットを併設する。color target は描画と shader sampling の両用途を満たす形式・usage を持つ。
4. シーンパス終了後、色の書込みから ImGui の fragment shader による読み取りを正しく同期する。ImGui の texture identifier は Graphics backend が提供する参照を使う。GUI パスをエディタ用の swapchain image に記録する。
5. Present し、完了を確認して古い texture/descriptor/一時 GPU リソースを遅延解放する。

**Vulkan 直接制御の詳細案**：同一 VkDevice を共有し、scene color image を `COLOR_ATTACHMENT_BIT | SAMPLED_BIT` 使用可能にする。RenderPass 終了と適切なメモリ依存（color attachment write → shader sampled read）・image layout 遷移を保証してから、固定版の ImGui Vulkan backend の texture 登録 API（例：`ImGui_ImplVulkan_AddTexture`）で ImageView 等を登録し、返された texture ID を GUI に渡す。シーンパスと GUI パスを同一 graphics queue のコマンドバッファ等に順序付ける。ネイティブ API の正確な引数・descriptor type は採用版に合わせる。別プロセスの External Memory/External Semaphore は不要。

Frames in flight に対応させ、スロット別 color target（または GPU 完了に基づく直列化）で前フレームの GUI がサンプリング中の画像への上書きを防止する。サイズ変更時は新ターゲットと新規 descriptor/texture ID を作成し、旧リソースは最後に利用した GPU コマンドの完了後に解放する。毎フレームの descriptor 登録や全 GPU 待機は避ける。ビューポートの sRGB/linear 色処理、画面原点、UV、HiDPI とレンダー解像度の整合を試験する。

### 10.5 エラー回復・制約

インプロセス方式のため、以前の別プロセス方式とは異なり、ゲームスクリプトの致命的クラッシュ、ネイティブコードのメモリ不正、無限ループ、GPU device lost の際にエディタが継続可能とは保証しない。保存済み編集データを破損させない原子的保存、必要に応じた編集スナップショット等によって影響を減らす。未知の Ruby スクリプトの実行は任意コード実行を伴う。OS サンドボックスやプロセス分離は MVP で提供しない。

### 10.6 受け入れ条件

- Linux/Windows で editor build が起動し、同じゲーム Renderer で 2D/3D シーンが表示される。
- 編集・保存・読み込み・Play/Pause/Stop 復帰が動作する。
- ビューポートがゲーム用テクスチャを直接参照することを描画トレース等で確認する。標準プレビュー経路に GPU→CPU 読出し、CPU 画像コピー、再アップロードを設けない。
- リサイズや連続編集・実行時に描画同期エラーとリソースリークがない。
- Game/Release build にエディタ関連ファイル/ネイティブ依存が含まれず、GUI なしで同じゲームを実行できる。
- 回復可能な Ruby 例外の表示を検証する。致命的クラッシュ後も編集プロセスが存続することは合否条件にしない。

## 11. プロジェクト・シーン形式

コードベースとデータベースの二経路を用意する。いずれも同じ Scene/Entity API を利用する。コード単独ではプロジェクトメタデータ不要、エディタ利用時には `project.json` を要求する設計案。

```text
my-game/
├── project.json
├── main.rb
├── scripts/
├── scenes/
├── assets/{textures,models,fonts,sounds}/
└── shaders/
```

`project.json` 例：

```json
{
  "schema_version": 1,
  "name": "Example Game",
  "entrypoint": "main.rb",
  "startup_scene": "scenes/title.json",
  "window": {"width": 1280, "height": 720, "title": "Example Game"},
  "runtime": {"tick_rate": 60, "fps_limit": 60, "worker_threads": 2},
  "graphics": {"preset": "low", "render_scale": 1.0, "frames_in_flight": 2}
}
```

Scene JSON 例：

```json
{
  "schema_version": 1,
  "name": "Stage01",
  "entities": [
    {
      "id": "player",
      "name": "Player",
      "parent": null,
      "components": {
        "transform": {"position": [0, 1, 0], "rotation": [0, 0, 0, 1], "scale": [1, 1, 1]},
        "mesh_renderer": {"source": "assets/models/player.glb"},
        "script": {"path": "scripts/player.rb"}
      }
    }
  ]
}
```

回転値は quaternion `(x,y,z,w)` の例。永続 ID はシーン内で一意とし、実行時世代付き ID と区別する。親参照の存在・循環、型、数値の有限性、アセットパスの正当性を検証する。パスはプロジェクト相対を基本とし、不要な外部参照を禁止する。形式の schema_version を持ち、未知の新版は警告・拒否する。マイグレーション機構を追加できる設計とする。

## 12. CLI、Ruby ランタイム、配布

CRuby を標準とする。対応 Ruby の最低版と検証版は FFI 等の依存を確認して固定する（TBD）。YJIT は対応ビルドで任意利用とし、起動時間およびメモリ消費を実測して既定値を決める。mruby は将来の別プロファイル。既存 CRuby Gem/FFI/stdlib または DXRuby 互換性がそのまま利用可能とは仮定しない。将来向けに runtime/platform 境界を維持するが、MVP で mruby 組込みを実装しない。

CLI の仮コマンド：

| コマンド | 実装契約 |
|---|---|
| `engine new PATH` | テンプレートを生成。既存ファイルは確認なしに上書きしない |
| `engine run [PATH]` | Ruby/シーンプロジェクトを起動、終了コードを返す |
| `engine editor [PATH]` | editor-enabled エンジンを GUI モードで起動（同一プロセス内でゲーム実行） |
| `engine check` | project/schema/アセット参照および依存環境を検査 |
| `engine build --target linux-x86_64` | CRuby、必要 Gem、SDL 等、ゲーム資産、起動スクリプトを配布用にまとめる |
| `engine build --target windows-x86_64` | 同上 Windows 版 |

対象 OS のネイティブ依存物を固定して同梱し、Vulkan 対応 OS/ドライバは環境要件として明記する。クロスビルドは保証せず、対象 OS の CI/ビルド機上で生成してもよい。ゲーム配布は `ENGINE_WITH_EDITOR=0` 相当の release build とし、エディタ・cimgui・Dear ImGui の関連ファイル及び依存を同梱しない。Ruby が未導入のクリーン環境で実行可能かを試験する。ビルド情報、依存ライセンス、バージョンを配布物に含める。

## 13. 非機能要件・性能検証

### 13.1 性能目標（暫定、未計測）

ユーザーは軽量性を優先する方針を決定したが、以下の定量値と測定プラットフォームは最終合意前の目標である。実測で再評価する。最低環境案は CPU 2 コア、RAM 2 GB、Vulkan 1.2 対応内蔵 GPU、720p/30 FPS。推奨環境案は CPU 4 コア、RAM 4 GB 以上、FHD/60 FPS。OS が使用するメモリは別途考慮する。

| 指標 | 初期目標値 | 測定条件（案） |
|---|---|---|
| 空シーン RSS | 100 MiB 以下 | エンジンのみ、GUI 無、初期化完了後 |
| 起動時間 | 3 秒以内 | プロセス開始〜最初の描画完了、配布ビルド |
| 2D 負荷試験 | 1,000 sprite、60 FPS | 720p、同一テクスチャ、バッチ有効 |
| 3D 負荷試験 | 100,000 triangles、60 FPS | 720p、基本照明、影/MSAA 無、draw call 数も記録 |
| 低負荷動作 | 30 FPS | 描画解像度・FPS を低設定に変更した検証ゲーム |
| メモリ増大 | 継続的なリークなし | シーン反復、ロード/アンロード、GPU 完了後の基準比較 |
| プレビュー | 30 FPS 目標 | 640×360〜1280×720、editor-enabled の全プロセス RSS・GPU 割当量・フレーム時間と、ゲーム単体 release の値を比較して追加負荷を計測 |

候補基準機：Core i5-6500 / RAM 8 GB の OptiPlex（GPU と Vulkan 1.2 対応状況は未確認）。最低環境の確定機ではない。CPU/GPU/ドライバ/OS/Ruby/YJIT/解像度/プリセットを固定して記録する。平均 FPS だけでなく frame time の中央値・p95・p99、GC pause、CPU/GPU 時間、ドロップフレーム、描画回数、メモリ値を測る。

ベンチマークは 2D/3D それぞれでバッチやインスタンスが効く条件だけでなく複数テクスチャ・別メッシュなどの条件も記録する。シェーダー初期化のウォームアップ、測定時間、繰り返し回数を統一（初期案：ウォームアップ後 60 秒 × 3 回）。テスト用素材は自作又は明確な利用許諾があるものを使用する。

### 13.2 最適化・品質管理

- まず Ruby 実装の正しさを確立 → profiler でボトルネック特定 → 最適化 → 前後比較 → 回帰試験。C はその後の選択肢。
- 空シーンでは不要なネットワーク、音声、物理ワーカー、エディタ用サブシステムを開始しない。
- 解像度、ワーカー数、同時音声数、メモリ予算、Frames in flight 等を設定可能にする。低品質プリセットの設定値は固定化して比較する。
- 開発時 Vulkan validation layer を有効化できる。製品ビルドでは無効を既定とする。
- 例外時は識別子・スタックトレース・エラー理由をログに残し、所有済み資源を逆順に破棄する。機密トークンはログに出さない。

## 14. 試験・MVP 受け入れ条件

### 14.1 自動試験

| レベル | 検証 |
|---|---|
| Unit | Math、collision、設定、scene JSON、resource lifecycle、TCP/UDP framing |
| Native ABI | 構造体 sizeof/offset、enum、ポインタ、Windows/Linux 関数呼出しとハンドルサイズ照合（採用境界に応じ試験） |
| Integration | ウィンドウ生成、入力、画像・音声・glTF、pipeline、scene 遷移、resource の同期解放 |
| Vulkan | validation エラーなし、resize/minimize、swapchain 再作成、GPU 完了前解放の防止 |
| Compatibility | DXRuby API カバレッジの照合、期待挙動との比較、既存コード動作 |
| Editor | cimgui 起動、直接テクスチャプレビュー、シーン編集、保存/再読込、Play/Pause/Stop、回復可能な Ruby 例外、リサイズ時同期、release への混入なし |
| Network | loopback/LAN、TCP 分割・結合、UDP 欠落時、切断、不正メッセージ、上限超過 |
| Distribution | Ruby 未導入の Linux/Windows 検証環境でゲームが起動する |
| Performance | 13章の負荷試験、メモリ・フレーム時間を記録 |

CI は Linux/Windows の行列。CPU 向け試験、Ruby Gem の editor/release 両プロファイルのビルド、コード品質、各種スキーマを必須とする。Vulkan の描画試験は software ICD 等を CI 補助に利用できるが、実機 GPU 試験・性能評価の代替ではない。macOS の CI は作成しない。

### 14.2 検証ゲーム

1. オリジナルの 2D ブロック崩し：スプライト、文字、衝突、音声、入力、固定更新を検証。
2. オリジナルの 3D デモ：glTF、カメラ、ライト、深度、テクスチャ、描画負荷を確認。
3. 2D HUD 付き 3D サンプル：2D/3D 混合、Entity、Scene、GUI エディタから編集・実行。
4. TCP/UDP 通信サンプル：2 プロセス/2 端末で接続・メッセージ交換。
5. DXRuby 互換試験群：対象版の全公開 API を覆うテストとコード無変更の実行例。

正式 MVP の受け入れ条件：F01〜F15 の確定した対象範囲を実装、確定した最低動作環境で検証、Linux/Windows のゲーム配布試験成功、Editor の編集・保存・再実行成功と §10.6 の要件達成、既知の致命的なメモリ/同期バグがないこと。DXRuby 互換マトリクスに未実装・未検証の必須 API が残らないこと。性能目標は測定条件の確定後に合否基準を更新する。

## 15. 実装フェーズ（順序・依存関係）

工数・締切は未指定のため、日程を断定せず依存順に分ける。並行開発可能な機能はコアのインターフェースが安定してから進める。

| Phase | 実装 | 完了条件 |
|---|---|---|
| P0 | DXRuby 1.4.6 の参照実行環境・API マトリクス、ライセンス、技術 PoC、ABI/ドライバ確認、repo/CI | Linux/Windows で SDL3/Vulkan 最小初期化、互換 API 一覧作成 |
| P1 | Ruby-FFI、SDL3、Vulkan device/swapchain、同期、Core loop | 三角形描画、resize、終了、検証上の問題なし |
| P2 | Math、GPU buffer/texture、resource、2D/3D Renderer | Sprite、3D mesh、カメラ/照明、混合描画 |
| P3 | Entity、Scene、Audio、素材ロード、独自基本 Collision | 2D・3D サンプル動作、場面遷移と資源解放 |
| P4 | Network 基本機能、完全 DXRuby adapter | 通信サンプル・対象公開 API と挙動の互換試験 |
| P5 | Ruby/cimgui Editor、offscreen texture、Scene JSON、ビルド分離 | 直接サンプリングプレビュー、編集・保存/再読込・実行/停止、release に混入なし |
| P6 | CLI、配布、全試験、性能最適化、ドキュメント | MVP 受け入れ条件をすべて達成 |

P4 の互換マトリクス設計を P0 から進め、必要な機能を P2/P3 の実装に反映する。P5 の offscreen texture 抽象・シーン構造・エディタビルド分離は P0/P2/P3 から設計する。P6 未到達の版は PoC/alpha 等と明記する。

## 16. ライセンス・貢献・保守

エンジン本体・GUI エディタ・自身が作成する配布サンプルは MIT を基本とする。利用者のゲームのソース公開やロイヤリティは要求しない。外部ライブラリ・フォント・アセット・生成バインディング等は個別ライセンスに従う。著作権表記、ライセンス本文、必要な notices を配布に含める。

公開 API は Semantic Versioning を方針とする。シーン schema、ゲームランタイムの対応版、固定版の cimgui/ImGui の ABI を区別して管理する。公開 API の破壊的変更には移行ガイドを用意する。生成バインディングは生成元のハッシュと手順を記録し、手修正を避ける。

## 17. 未決事項・リスク登録

| ID | 内容 | 決定/対策 |
|---|---|---|
| TBD-01 | DXRuby 1.4.6 の参照実行環境・依存形式・API 一覧 | 互換対象版と完全互換は決定済み。P0 で実行環境を固定し互換マトリクス作成 |
| TBD-02 | エンジン名、Gem 名、互換 require 名 | 既存配布物との衝突を確認 |
| TBD-03 | 最低 GPU/CPU、GPU ドライバ、対応 Linux/Windows/Ruby 版 | 実機検証により確定。macOS は決定済みの対象外 |
| TBD-04 | 数値性能閾値・計測条件 | 13章の初期目標を実測して確定 |
| TBD-05 | decoder/font/audio ライブラリと各バージョン・アセット形式 | 互換 API の要求、性能、ライセンスの比較 |
| TBD-06 | cimgui/ImGui 固定版、Vulkan backend、C ABI/ビルドフラグ、texture lifetime | P0/P5 の PoC で確定。インプロセス・Dear ImGui/cimgui・直接テクスチャ表示・ビルド分離は決定済み |
| TBD-07 | CLI 引数、公開 API 名、構成ファイルの細部 | API 仕様版決定とテストを同時に実施 |
| TBD-08 | Android/ARM64/mruby 対応期間 | MVP 後にプロファイルを定義して評価 |
| TBD-09 | 開発スケジュール、実装人数 | 明示の合意なし。期間を推測しない |

主要リスク：Ruby/GVL/GC とネイティブ呼出しによるフレーム変動、描画 ABI と同期の不具合、完全互換の実装量、エディタとゲームの同一プロセス化によるクラッシュ・停止の影響、サンプリング中の画像・descriptor の寿命、配布物のネイティブ依存、GPU ドライバ差。P0/P1 の実機 PoC、専用試験、計測、モジュール境界で管理する。合意済み要件に変更が必要な場合はレビューと決定記録を行う。

### 17.1 設計決定記録（v0.3）

| ID | 論点 | 決定 | 非採用・後期実装 |
|---|---|---|---|
| R1 | Graphics API | Vulkan 直接制御。従来の最低 Vulkan 1.2 を維持。Forward Rendering | SDL3 GPU API は不採用。Vulkan 1.3 は必須にしない |
| R2 | Native 連携 | Ruby-FFI 主体、性能上必要な共通 C ABI ライブラリを最小限実装。将来 mruby 用アダプター | 全 Vulkan API の C ラッパー再実装や CRuby 固有の C 拡張への全面依存は避ける |
| R3 | DXRuby 互換 | DXRuby 1.4.6 の独立した完全互換レイヤーを MVP の必須仕様として維持 | DXRuby ライク API のみに限定しない。1.4.7 固有仕様は対象外 |
| R4 | MVP スコープ | TCP/UDP クライアント・サーバー、非同期送受信。独自 2D/3D 衝突判定、レイキャスト、トリガー、物理バックエンドの骨格 | LAN 自動検出、ゲーム状態自動同期、ラグ補償、マッチメイキング、剛体、摩擦・反発などは後期。簡易重力・移動は任意（互換要件を除く） |

エディタのインプロセス/cimgui/ビルド分離/直接プレビューと macOS 非対応は変更しない。R1 の Vulkan 1.2 は会話時点の既定下限を維持する判断で、1.3 を最低要件に引き上げる場合は別途変更記録を残す。個別 ABI、DXRuby 1.4.6 の参照実行環境、性能閾値、依存ライブラリの固定版等は他の TBD として残す。

## 18. 参考仕様

以下は設計時の技術的根拠。各ライブラリの実際の固定版は TBD とし、バインディング生成時に対応するリファレンスも固定する。参照は 2026-12-31。

- [Khronos — Vulkan Versions & Porting Guide](https://docs.vulkan.org/guide/latest/versions.html)
- [Khronos — Vulkan Feature Requirements](https://docs.vulkan.org/spec/latest/chapters/features.html)
- [Khronos — Swapchain Semaphore Reuse](https://docs.vulkan.org/guide/latest/swapchain_semaphore_reuse.html)
- [Khronos — VkSemaphore](https://docs.vulkan.org/refpages/latest/refpages/source/VkSemaphore.html)
- [SDL3 — Vulkan support](https://wiki.libsdl.org/SDL3/CategoryVulkan)
- [SDL3 — SDL_Vulkan_CreateSurface](https://wiki.libsdl.org/SDL3/SDL_Vulkan_CreateSurface)
- [DXRuby 1.4.6 公式リファレンスマニュアル](https://mirichi.github.io/dxruby-doc/index.html)
- [DXRuby 1.4.6 更新履歴](https://mirichi.github.io/dxruby-doc/CHANGELOG.html)
- [RubyGems — dxruby 1.4.6](https://rubygems.org/gems/dxruby/versions/1.4.6)
- [DXRuby upstream issue #4 — 1.4.7 の 64-bit 音声エラー報告](https://github.com/mirichi/dxruby/issues/4)
- [cimgui — Dear ImGui C API wrapper](https://github.com/cimgui/cimgui)
- [Dear ImGui — SDL3 + Vulkan example](https://github.com/ocornut/imgui/tree/master/examples/example_sdl3_vulkan)
- [Dear ImGui — Image Loading and Displaying Examples](https://github.com/ocornut/imgui/wiki/Image-Loading-and-Displaying-Examples)

---

**本書の決定状態**：インプロセス Dear ImGui/cimgui エディタおよび R1〜R4 の決定内容を反映済み。主要技術・MVP 範囲は合意済み。未確定の API 詳細、性能数値、依存ライブラリの固定版等は設計案または TBD として明示した。実装・実測・動作保証は本書作成時点では行っていない。
