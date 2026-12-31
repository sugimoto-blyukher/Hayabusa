# Hayabusa

Ruby を中心とした軽量な 2D・3D ゲーム開発基盤。Vulkan 1.2 の直接制御、SDL3、DXRuby 1.4.6 の独立した完全互換レイヤーを目指す。

**現在の状態:** Phase 4（TCP / UDP 通信と DXRuby 1.4.6 互換層）を実装中。

## 設計と開発

- [実装仕様書](docs/implementation-spec.md) — v0.4
- [実装ガードレール](AGENTS.md) — Codex と Google Antigravity 共通

標準ランタイムは CRuby。ネイティブ連携は Ruby-FFI を基本とし、必要に応じて最小限の共通 C ABI ライブラリを追加する。MVP は Linux / Windows x86-64 を対象とし、インプロセス Dear ImGui (cimgui) エディタを搭載する。エディタはゲーム配布用ビルドから除外する。

## 最初の目標

P0/P1: Ruby-FFI を利用した SDL3 ウィンドウ、Vulkan 1.2 の初期化と三角形描画。Vulkan validation を利用して同期・終了・ウィンドウのリサイズを確認する。DXRuby 1.4.6 の参照環境と API 一覧も P0 で整理する。

- [Phase 0 初期化プローブの実行手順](docs/phase0-probe.md)
- [Phase 1 三角形描画の実行手順](docs/phase1-triangle.md)
- [Phase 2 Forward Renderer（2D/3D 混在・オフスクリーン）の実行手順](docs/phase2-renderer.md)
- [Phase 3 ゲームプレイ基盤（Entity / Scene / Collision / Audio / Assets）の実行手順](docs/phase3-gameplay.md)
- [Phase 4 TCP / UDP 通信サンプル](docs/phase4-network.md)
- [DXRuby 1.4.6 の API マトリクスと参照環境](docs/compatibility/dxruby-1.4.6.md)

## License

MIT. 外部ライブラリ等にはそれぞれのライセンスが適用される。
