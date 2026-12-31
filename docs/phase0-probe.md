# Phase 0 の初期化プローブ

CRuby 3.3 以上（x86-64）、Ruby-FFI 1.17、SDL 3.2.10 以上、Vulkan 1.2 以上に対応する loader とドライバを用意する。Linux では X11 または Wayland のセッションで実行する。Linux 環境の依存導入には `tools/setup_linux.sh` を利用できる（既存の SDL3 / Vulkan 環境を確認し、不足分および未導入の SDL 3.2.10 を CMake で導入。`--sdl3-prefix PATH` で導入先指定、事前確認は `--dry-run`）。Windows では SDL の x64 リリースに含まれる `SDL3.dll` の絶対パスを環境変数 `HAYABUSA_SDL3_LIBRARY` に設定する。`--validation` を使う場合は `VK_LAYER_KHRONOS_validation` もインストールする。

```sh
bundle install
bundle exec ruby examples/phase0_probe.rb
bundle exec ruby examples/phase0_probe.rb --validation
```

ウィンドウを開き、Vulkan 1.2 の instance とウィンドウ用 surface を作成する。検出した物理デバイスの API バージョン、graphics / present queue family、`VK_KHR_swapchain`、Vulkan 1.2 feature bits（`timelineSemaphore` 必須、`descriptorIndexing` 任意）を確認し、最適なデバイスで最小の Logical Device 作成・キュー取得・逆順破棄を検証して結果を表示する。対応デバイスがない場合や初期化に失敗した場合、標準エラーに理由を表示して終了コード 1 を返す。Physical Device の `limits` やメモリヒープの詳細利用は Phase 2 で扱う。

CI の Linux ジョブは Xvfb と Mesa lavapipe で初期化を実行する。Windows ジョブは x64 版 Ruby-FFI で SDL3 の関数をロードする。Linux 実機 GPU での初期化は確認済み。Windows 上での instance / surface / Logical Device 初期化および Windows 実機 GPU での動作確認は未検証であり、対象機で上のコマンドを実行して確認する。

## 依存の参照先

- [SDL 3.2.10](https://github.com/libsdl-org/SDL/tree/release-3.2.10)（zlib）
- [Vulkan-Headers v1.4.309](https://github.com/KhronosGroup/Vulkan-Headers/tree/v1.4.309)（Apache-2.0 または MIT。ファイルの SPDX 表記を参照）
- [Ruby-FFI 1.17](https://github.com/ffi/ffi/tree/v1.17.0)（BSD-3-Clause）
