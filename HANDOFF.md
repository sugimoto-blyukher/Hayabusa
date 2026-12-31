# 開発引き継ぎ

詳細な履歴は Git に記録する。

- 現在の Phase: P0 実装中。SDL 3.2.10 の Ruby-FFI バインディングと Vulkan 用ウィンドウを追加。
- 最終検証: Debian 13 x86-64、Ruby 3.3.13、FFI 1.17.0、SDL 3.2.10、Xvfb でウィンドウを作成し、Vulkan loader の関数ポインターと `VK_KHR_surface` / `VK_KHR_xlib_surface` を取得。Native の差分を独立レビューし、SDL video サブシステムの所有権を修正。
- 作業ブランチ: `phase-0/bootstrap`。担当 worktree の `p0/graphics`、`p0/compatibility` は統合前。
- 次の作業: Vulkan 1.2 instance / surface / デバイスのスモーク実行と CI、DXRuby 1.4.6 の参照資料と API マトリクスを統合する。Windows と実機 GPU の双方で初期化を検証する。
