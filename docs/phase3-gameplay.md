# Phase 3 ゲームプレイ基盤（Entity / Scene / Collision / Audio / Assets）

Phase 3 では、Phase 2 の `ForwardRenderer` と `ResourceManager` の上に、ゲーム構築に必要な最小基盤を追加している。

## モジュール構成

- `lib/hayabusa/entity/` — 世代付き `EntityId`、非巡回親子階層と遅延計算ワールド行列を持つ `Entity::World`、標準コンポーネント群（`TransformComponent` / `SpriteRendererComponent` / `MeshRendererComponent` / `ColliderComponent` / `CameraComponent` / `LightComponent` / `ScriptComponent`）
- `lib/hayabusa/scene/` — `Scene::Base`（シーン所有リソースの `track_resource` / `release_tracked_resources!`）、スタック型 `Scene::SceneManager`、`Scene::Serializer`（`schema_version: 1` JSON 入出力）
- `lib/hayabusa/collision/` — 2D/3D プリミティブ（`Circle` / `Sphere` / `Ray2D`）、`NarrowPhase` 交差・レイキャスト、`NaiveBroadPhase`、`TriggerTracker`（`:enter` / `:stay` / `:exit`）
- `lib/hayabusa/audio/` — SDL3 AudioStream ベースの `AudioEngine`（BGM/SE バス、音量・ループ・周波数比、メインスレッド制約）
- `lib/hayabusa/assets/` — 純 Ruby の `PngDecoder` / `WavDecoder` / `GltfDecoder` および `ResourceManager` 向け `PngTextureLoader` / `GltfMeshLoader` / `WavAudioLoader`

## 統合デモの実行手順

`examples/phase3_scenes.rb` は、一時ディレクトリへ手続き生成アセット（`title.png` / `crate.png` / `crate.glb` / `chime.wav` / `bgm.wav`）を書き出し、`ResourceManager` 経由でロードして 2D の `TitleScene` と 3D + 2D HUD の `GameplayScene` を切り替える統合デモ。通常実行ではループ BGM を常時再生しつつ 10 秒ごとにシーンを交互遷移する。

```sh
# ウィンドウを閉じるまで実行（ループ BGM 再生＋10 秒ごとにシーン自動遷移）
bundle exec ruby examples/phase3_scenes.rb --validation

# 15 フレームで Title -> Gameplay -> Title の遷移と GPU 遅延解放を検証（ヘッドレス音声）
SDL_AUDIODRIVER=dummy bundle exec ruby examples/phase3_scenes.rb --validation --frames 15 --transition-test
```

### 主なオプション

- `--validation` : `VK_LAYER_KHRONOS_validation` を有効化
- `--frames N` : `N` フレーム描画後に終了（省略時はウィンドウ終了まで継続）
- `--width W` / `--height H` : 初期ウィンドウサイズ（既定: `800x600`）
- `--interval SEC` : 通常実行時の自動シーン遷移間隔（秒、既定: `10.0`）
- `--transition-test` : CI 検証用に規定フレーム（5/10 フレーム）で `TitleScene` ↔ `GameplayScene` を遷移し、シーン退出時の `Handle#dispose` → `ResourceManager#evict_unused` → `ResourceManager#reap` による遅延解放を検証
- `--no-audio` : SDL3 オーディオ再生を無効化

### Xvfb + lavapipe での実行（Linux ヘッドレス環境）

```sh
SDL_VIDEODRIVER=x11 SDL_AUDIODRIVER=dummy xvfb-run -a \
  bundle exec ruby examples/phase3_scenes.rb --validation --frames 15 --transition-test
```

## 終了時の破棄順序

Validation Layer での解放エラーを防ぐため、以下の順序で破棄する。

1. `scene_manager.shutdown`（全シーンの `exit` と `release_tracked_resources!`）
2. `context.device_wait_idle`
3. `resource_manager.shutdown(completed_timeline_value: Float::INFINITY)`
4. `audio_engine.close`
5. `renderer.close`
