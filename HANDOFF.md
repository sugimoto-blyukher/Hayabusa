# 開発引き継ぎ

詳細な履歴は Git に記録する。

- 現在の Phase: P0 実装中。SDL 3.2.10 の Vulkan 用ウィンドウ、Vulkan 1.2 の instance / surface、物理デバイスと描画・表示キューの確認を実装。実行手順は [Phase 0 の初期化プローブ](docs/phase0-probe.md) を参照。
- 最終検証: Debian 13 x86-64、Ruby 3.3.13、FFI 1.17.0、Xvfb、Mesa lavapipe で、`ruby examples/phase0_probe.rb` と `--validation` が成功。Vulkan loader 1.4.309、instance 1.2.0、デバイス API 1.4.305、graphics/present queue family 0。validation 有効時のエラー出力なし。layer 不在・SDL dummy ドライバは失敗を報告して終了コード 1。Vulkan-Headers v1.4.309 との ABI 照合・生成結果の一致も確認。
- CI: Linux の ABI 照合・X11/lavapipe 初期化、Windows x64 の SDL3 FFI ロード・Ruby 側の Vulkan 構造体レイアウトが成功。 [GitHub Actions](https://github.com/sugimoto-blyukher/Hayabusa/actions/runs/52916007098)
- 作業ブランチ: `phase-0/bootstrap`。[DXRuby 1.4.6 の初期 API マトリクスと Windows 参照環境候補](docs/compatibility/dxruby-1.4.6.md) を追加。
- 次の作業: Windows 対象機と Linux / Windows の Vulkan 対応 GPU で初期化を確認する。32-bit Ruby の Windows 参照環境を固定し、DXRuby 1.4.6 の公開 API 一覧を実行時の API と照合する。 [実装仕様書 §15](docs/implementation-spec.md#15-実装フェーズ順序依存関係)
