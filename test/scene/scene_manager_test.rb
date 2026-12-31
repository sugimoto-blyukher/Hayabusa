# frozen_string_literal: true

require "minitest/autorun"
require_relative "../../lib/hayabusa/scene"
require_relative "../../lib/hayabusa/resource/handle"

class SceneManagerTest < Minitest::Test
  SceneBase = Hayabusa::Scene::Base
  SceneManager = Hayabusa::Scene::SceneManager
  Serializer = Hayabusa::Scene::Serializer
  SceneFormatError = Hayabusa::Scene::SceneFormatError
  C = Hayabusa::Entity::Components

  class RecordingScene < SceneBase
    attr_reader :events

    def initialize(name:, events:, draw_below: false)
      super(name: name, draw_below: draw_below)
      @events = events
    end

    def enter(_manager)
      @events << "#{name}:enter"
    end

    def fixed_update(dt)
      @events << "#{name}:fixed_update:#{dt}"
    end

    def update(dt)
      @events << "#{name}:update:#{dt}"
    end

    def draw(queue)
      queue << name
    end

    def pause
      @events << "#{name}:pause"
    end

    def resume
      @events << "#{name}:resume"
    end

    def exit
      @events << "#{name}:exit"
    end
  end

  class FakeResourceManager
    attr_reader :releases

    def initialize(refcounts)
      @refcounts = refcounts
      @releases = 0
    end

    def release_handle_entry(entry)
      @releases += 1
      @refcounts[entry.key] -= 1
    end
  end

  Entry = Struct.new(:key, :state, :resource, :error)

  def test_push_pop_replace_apply_at_safe_point_in_lifecycle_order
    events = []
    manager = SceneManager.new
    title = RecordingScene.new(name: "title", events: events)
    play = RecordingScene.new(name: "play", events: events)
    pause = RecordingScene.new(name: "pause", events: events)

    manager.push(title)
    assert manager.empty?
    assert_equal 1, manager.pending_count

    manager.apply_pending!
    assert_same title, manager.current
    assert_equal ["title:enter"], events

    manager.replace(play)
    assert_same title, manager.current

    manager.apply_pending!
    assert_same play, manager.current
    assert_equal ["title:enter", "title:exit", "play:enter"], events

    manager.push(pause)
    manager.apply_pending!
    assert_same pause, manager.current
    assert_equal ["title:enter", "title:exit", "play:enter", "play:pause", "pause:enter"], events

    manager.pop
    manager.apply_pending!
    assert_same play, manager.current
    assert_equal(
      ["title:enter", "title:exit", "play:enter", "play:pause", "pause:enter", "pause:exit", "play:resume"],
      events
    )
  end

  def test_paused_lower_scene_skips_update_and_respects_draw_below
    events = []
    manager = SceneManager.new
    world = RecordingScene.new(name: "world", events: events, draw_below: false)
    hud_overlay = RecordingScene.new(name: "hud", events: events, draw_below: true)
    opaque_menu = RecordingScene.new(name: "menu", events: events, draw_below: false)

    manager.push(world)
    manager.push(hud_overlay)
    manager.apply_pending!
    events.clear

    manager.fixed_update(0.016)
    manager.update(0.016)
    assert_equal ["hud:fixed_update:0.016", "hud:update:0.016"], events

    queue = []
    manager.draw(queue)
    assert_equal ["world", "hud"], queue

    manager.push(opaque_menu)
    manager.apply_pending!
    queue.clear
    manager.draw(queue)
    assert_equal ["menu"], queue
  end

  def test_exit_disposes_tracked_handles_without_destroying_shared_resource
    refcounts = { "tex/shared.png" => 2 }
    fake_manager = FakeResourceManager.new(refcounts)
    entry = Entry.new("tex/shared.png", :ready, Object.new, nil)
    scene_handle = Hayabusa::Resource::Handle.new(fake_manager, entry)
    other_handle = Hayabusa::Resource::Handle.new(fake_manager, entry)

    scene = SceneBase.new(name: "stage")
    scene.track_resource(scene_handle)

    manager = SceneManager.new
    manager.push(scene)
    manager.apply_pending!
    manager.shutdown

    assert scene_handle.disposed?
    refute other_handle.disposed?
    assert_equal 1, refcounts["tex/shared.png"]
    assert_equal 1, fake_manager.releases
    assert_equal 0, scene.tracked_resource_count
    assert manager.empty?
  end

  def test_serializer_round_trip_schema_v1
    json = <<~JSON
      {
        "schema_version": 1,
        "name": "Stage01",
        "entities": [
          {
            "id": "root",
            "name": "Root",
            "parent": null,
            "components": {
              "transform": {"position": [1, 2, 3], "rotation": [0, 0, 0, 1], "scale": [2, 2, 2]}
            }
          },
          {
            "id": "player",
            "name": "Player",
            "parent": "root",
            "components": {
              "transform": {"position": [0, 1, 0], "rotation": [0, 0, 0, 1], "scale": [1, 1, 1]},
              "mesh_renderer": {"source": "assets/models/player.glb"},
              "script": {"path": "scripts/player.rb"}
            }
          }
        ]
      }
    JSON

    scene = Serializer.load_json(json)
    assert_equal "Stage01", scene.name
    root = scene.world.find_by_persistent_id("root")
    player = scene.world.find_by_persistent_id("player")
    assert_equal root, scene.world.parent_of(player)

    world_mat = scene.world.world_matrix(player)
    assert_in_delta 1.0, world_mat[12], 1e-6
    assert_in_delta 4.0, world_mat[13], 1e-6
    assert_in_delta 3.0, world_mat[14], 1e-6

    dumped = Serializer.dump_json(scene)
    reloaded = Serializer.load_json(dumped)
    assert_equal 2, reloaded.world.entity_count
    reloaded_player = reloaded.world.find_by_persistent_id("player")
    assert_equal "assets/models/player.glb",
                 reloaded.world.get_component(reloaded_player, C::MeshRendererComponent).source
  end

  def test_serializer_rejects_invalid_schema_cycles_non_finite_and_path_traversal
    # Unknown schema_version
    assert_raises(SceneFormatError) do
      Serializer.load_hash("schema_version" => 2, "entities" => [])
    end

    # Parent cycle
    assert_raises(SceneFormatError) do
      Serializer.load_hash(
        "schema_version" => 1,
        "entities" => [
          { "id" => "a", "parent" => "b", "components" => {} },
          { "id" => "b", "parent" => "a", "components" => {} }
        ]
      )
    end

    # Non-finite transform value
    assert_raises(SceneFormatError) do
      Serializer.load_hash(
        "schema_version" => 1,
        "entities" => [
          {
            "id" => "bad",
            "parent" => nil,
            "components" => {
              "transform" => { "position" => [Float::NAN, 0, 0], "rotation" => [0, 0, 0, 1], "scale" => [1, 1, 1] }
            }
          }
        ]
      )
    end

    # Path traversal, absolute paths, URI schemes, and non-string values
    ["../secret.glb", "assets/../../etc/passwd", "/abs/model.glb", "file:///etc/passwd", false].each do |bad_path|
      assert_raises(SceneFormatError) do
        Serializer.load_hash(
          "schema_version" => 1,
          "entities" => [
            {
              "id" => "e",
              "parent" => nil,
              "components" => { "mesh_renderer" => { "source" => bad_path } }
            }
          ]
        )
      end
    end

    # components: false must be rejected rather than treated as {}
    assert_raises(SceneFormatError) do
      Serializer.load_hash(
        "schema_version" => 1,
        "entities" => [
          { "id" => "e", "parent" => nil, "components" => false }
        ]
      )
    end

    # Complex transform values must raise SceneFormatError (not RangeError)
    assert_raises(SceneFormatError) do
      Serializer.load_hash(
        "schema_version" => 1,
        "entities" => [
          {
            "id" => "bad_complex",
            "parent" => nil,
            "components" => {
              "transform" => { "position" => [Complex(1, 2), 0, 0], "rotation" => [0, 0, 0, 1], "scale" => [1, 1, 1] }
            }
          }
        ]
      )
    end
  end

  def test_shutdown_releases_lower_scenes_even_when_exit_raises
    refcounts = { "tex/a.png" => 1, "tex/b.png" => 1 }
    fake_manager = FakeResourceManager.new(refcounts)
    lower_handle = Hayabusa::Resource::Handle.new(fake_manager, Entry.new("tex/a.png", :ready, Object.new, nil))
    upper_handle = Hayabusa::Resource::Handle.new(fake_manager, Entry.new("tex/b.png", :ready, Object.new, nil))

    events = []
    lower = RecordingScene.new(name: "lower", events: events)
    lower.track_resource(lower_handle)

    upper = Class.new(RecordingScene) do
      def exit
        super
        raise RuntimeError, "upper exit failed"
      end
    end.new(name: "upper", events: events)
    upper.track_resource(upper_handle)

    manager = SceneManager.new
    manager.push(lower)
    manager.push(upper)
    manager.apply_pending!
    events.clear

    error = assert_raises(RuntimeError) { manager.shutdown }
    assert_equal "upper exit failed", error.message
    assert_equal ["upper:exit", "lower:exit"], events
    assert upper_handle.disposed?
    assert lower_handle.disposed?
    assert manager.empty?
  end
end
