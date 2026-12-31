# Phase 1 の三角形描画プローブ

Phase 1 では Ruby-FFI、SDL3、Vulkan 1.2（device / swapchain / RenderPass / Graphics Pipeline / Timeline Semaphore + Binary Semaphore 同期）、および `Hayabusa::Core::Loop` を統合し、リサイズ可能なウィンドウ上で三角形を描画・終了まで検証する。

## 実行方法

Phase 0 と同じく CRuby 3.3 以上（x86-64）、Ruby-FFI 1.17、SDL 3.2.10 以上、Vulkan 1.2 対応ローダー・ドライバが必要。`--validation` を使う場合は `VK_LAYER_KHRONOS_validation` も導入する。配布済み SPIR-V（`shaders/triangle.vert.spv` / `shaders/triangle.frag.spv`）を利用するため、実行時にシェーダーコンパイラは不要。

```sh
bundle exec ruby examples/phase1_triangle.rb
bundle exec ruby examples/phase1_triangle.rb --validation
bundle exec ruby examples/phase1_triangle.rb --validation --frames 10 --resize-test
```

主なオプション:

- `--validation`: `VK_LAYER_KHRONOS_validation` を有効化
- `--frames N`: `N` フレーム描画後に安全終了（省略時はウィンドウを閉じるまで継続）
- `--width W` / `--height H`: 初期ウィンドウサイズ（既定 `640x480`）
- `--resize-test`: 実行中にウィンドウリサイズを発行して swapchain 再作成を自動検証

## シェーダー再生成と検証

GLSL ソース（`shaders/triangle.vert`, `shaders/triangle.frag`）を変更した場合は、`glslangValidator` / `glslang` / `glslc` を用いて Vulkan 1.2 ターゲットの SPIR-V を再生成する。

```sh
bundle exec ruby tools/compile_shaders.rb
bundle exec ruby tools/compile_shaders.rb --check
```

`--check` はコンパイラ未導入環境でも `.spv` の存在・20 バイト以上かつ 4 バイト倍数・SPIR-V マジック（`0x07230203`）を検証できる。
