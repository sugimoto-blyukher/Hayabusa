# Phase 2: Forward Renderer（2D/3D 混在・オフスクリーン）

Vulkan 1.2 直接制御による Forward Rendering 基盤。GPU メモリサブアロケータ、バッファ/テクスチャ管理、オフスクリーン RenderTarget、パイプラインキャッシュ、2D バッチ描画、および 2D 専用モード（深度/3D 非初期化）を含む。

## 構成ファイル

- 共通基盤・データモデル:
  - `lib/hayabusa/math.rb`（`Vector3`, `Matrix4`, `Transform` 等）
  - `lib/hayabusa/resource.rb` / `lib/hayabusa/resource/`（`Handle`, `ResourceManager`, 参照カウント・LRU・遅延解放・非同期デコード）
- Graphics 層:
  - `lib/hayabusa/graphics/gpu_allocator.rb` — memory type 別ブロックからのサブアロケーション、`nonCoherentAtomSize` 丸め、コアレッシング
  - `lib/hayabusa/graphics/gpu_buffer.rb` — host-visible 直接書き込み / device-local staging 転送（`GpuBuffer.submit_one_time`）
  - `lib/hayabusa/graphics/gpu_texture.rb` — optimal tiling 2D テクスチャ、`solid_white`、`update_pixels`、`SamplerCache`
  - `lib/hayabusa/graphics/render_target.rb` — `OffscreenRenderTarget`（`finalLayout = SHADER_READ_ONLY_OPTIMAL`）、深度フォーマット選択 `choose_depth_format`
- Renderer 層:
  - `lib/hayabusa/renderer/camera3d.rb`, `light.rb`, `material.rb`, `mesh_data.rb`, `sprite.rb`, `render_queue.rb` — 3D/2D 描画データモデル・キュー・バッチ構築
  - `lib/hayabusa/renderer/gpu_mesh.rb` — `MeshData` から device-local 頂点・インデックスバッファへ転送
  - `lib/hayabusa/renderer/forward_renderer.rb` — 3D（不透明 → 透過後方ソート）+ 2D（Z 安定ソート・隣接バッチ）描画、パイプラインキャッシュ、Timeline Semaphore ベースの遅延解放キュー、ゼロコピー `render_to_target`
- サンプル:
  - `examples/phase2_mixed.rb`

## 設計要点

- **2D 専用モード（`enable_3d: false`）**: 深度画像、深度フォーマット検索、3D 用 DescriptorSetLayout / PipelineLayout / UBO / シェーダーを一切初期化しない。
- **3D 表面カリング**: `Matrix4.perspective_vulkan` が `m[5] < 0` でクリップ Y を反転し Vulkan の正の高さ viewport と組み合わさるため、右手系 CCW メッシュ（`MeshData.cube` / `MeshData.plane`）は framebuffer 座標でも `VK_FRONT_FACE_COUNTER_CLOCKWISE` となる。
- **ゼロコピーオフスクリーン表示**: `render_to_target(offscreen_target, ...)` は同一 graphics queue で `SHADER_READ_ONLY_OPTIMAL` へ遷移して終了する。`OffscreenRenderTarget` は `#width`, `#height`, `#color_image_view` を公開するため、CPU 読戻しなしでそのまま `Sprite.new(texture: offscreen_target, ...)` として 2D パスで直接サンプリングできる。
- **同期**: 毎フレームの `vkDeviceWaitIdle` は使用しない（Swapchain 再構築と `close` のみ）。各送信スロットは Timeline Semaphore で完了を待ち、待機後に `vkResetDescriptorPool` と遅延解放キューの `reap` を行う。
- **破棄順序**: 呼び出し側が生成した `OffscreenRenderTarget` / `GpuMesh` / `GpuTexture` は GPU 完了待機（例: `context.device_wait_idle` または Timeline 待機）後、`renderer.close` より先に `close` すること。

## 実行方法

```bash
# 基本実行（3D キューブ + 半透明プレート + 2D スプライト/図形）
bundle exec ruby examples/phase2_mixed.rb

# Vulkan Validation Layer + リサイズ + オフスクリーンゼロコピープレビュー検証
bundle exec ruby examples/phase2_mixed.rb --validation --frames 15 --resize-test --offscreen-test

# 2D 専用モード（深度/3D リソース非初期化）
bundle exec ruby examples/phase2_mixed.rb --validation --2d-only --frames 5

# Xvfb + lavapipe（ヘッドレス Linux）
SDL_VIDEODRIVER=x11 VK_DRIVER_FILES=/usr/share/vulkan/icd.d/lvp_icd.json \
  xvfb-run -a bundle exec ruby examples/phase2_mixed.rb --validation --frames 5 --resize-test --offscreen-test
```

### 主なオプション

| オプション | 既定値 | 内容 |
|---|---|---|
| `--validation` | off | `VK_LAYER_KHRONOS_validation` を有効化 |
| `--frames N` | 無制限 | 指定フレーム数で終了 |
| `--width W` / `--height H` | `800` / `600` | 初期ウィンドウサイズ |
| `--resize-test` | off | 2 フレーム目後にウィンドウサイズを変更し再構築を確認 |
| `--offscreen-test` | off | 256x256 `OffscreenRenderTarget` へ 3D を描画し、右上にゼロコピー表示 |
| `--2d-only` | off | 深度・3D リソースを初期化せずに 2D シーンのみ描画 |

## 単体テスト

```bash
VULKAN_HEADERS=/usr bundle exec ruby tools/run_tests.rb
```
