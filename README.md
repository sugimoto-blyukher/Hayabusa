# Hayabusa

Ruby を中心とした軽量な 2D・3D ゲーム開発基盤。Vulkan 1.2 の直接制御、SDL3、DXRuby 1.4.6 の独立した完全互換レイヤーを目指す。

**現在の状態:** 設計済み・実装前。まだゲームの実行、DXRuby 互換、3D 描画などを提供していない。

## 設計と開発

- [実装仕様書](docs/implementation-spec.md) — v0.4
- [実装ガードレール](AGENTS.md) — Codex と Google Antigravity 共通

標準ランタイムは CRuby。ネイティブ連携は Ruby-FFI を基本とし、必要に応じて最小限の共通 C ABI ライブラリを追加する。MVP は Linux / Windows x86-64 を対象とし、インプロセス Dear ImGui (cimgui) エディタを搭載する。エディタはゲーム配布用ビルドから除外する。

## 最初の目標

P0/P1: Ruby-FFI を利用した SDL3 ウィンドウ、Vulkan 1.2 の初期化と三角形描画。Vulkan validation を利用して同期・終了・ウィンドウのリサイズを確認する。DXRuby 1.4.6 の参照環境と API 一覧も P0 で整理する。

詳細な機能構成、受け入れ条件、MVP の境界は実装仕様書に従う。

## License

MIT. 外部ライブラリ等にはそれぞれのライセンスが適用される。
