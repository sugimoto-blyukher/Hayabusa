# frozen_string_literal: true

require "optparse"
require "tmpdir"
require "fileutils"

validation = false
max_frames = nil
width = 800
height = 600
transition_test = false
transition_interval = 10.0
no_audio = false

options = OptionParser.new do |parser|
  parser.banner = "Usage: ruby examples/phase3_scenes.rb [options]"
  parser.on("--validation", "Enable VK_LAYER_KHRONOS_validation") { validation = true }
  parser.on("--frames N", Integer, "Stop after N frames") { |value| max_frames = value }
  parser.on("--width W", Integer, "Initial window width (default: 800)") { |value| width = value }
  parser.on("--height H", Integer, "Initial window height (default: 600)") { |value| height = value }
  parser.on("--interval SEC", Float, "Seconds between automatic scene transitions (default: 10.0)") do |value|
    transition_interval = value
  end
  parser.on("--transition-test", "Cycle TitleScene <-> GameplayScene at fixed frames for CI verification") do
    transition_test = true
  end
  parser.on("--no-audio", "Disable SDL3 audio playback") { no_audio = true }
end

begin
  options.parse!
  raise OptionParser::InvalidArgument, ARGV.join(" ") unless ARGV.empty?
  raise OptionParser::InvalidArgument, "--frames must be >= 0" if max_frames && max_frames < 0
  raise OptionParser::InvalidArgument, "--width and --height must be > 0" if width <= 0 || height <= 0
  raise OptionParser::InvalidArgument, "--interval must be > 0" unless transition_interval.finite? && transition_interval > 0.0
rescue OptionParser::ParseError => error
  abort "#{error.message}\n#{options}"
end

begin
  require_relative "../lib/hayabusa/core/loop"
  require_relative "../lib/hayabusa/platform/sdl_vulkan_window"
  require_relative "../lib/hayabusa/graphics/vulkan_context"
  require_relative "../lib/hayabusa/renderer/forward_renderer"
  require_relative "../lib/hayabusa/renderer/sprite"
  require_relative "../lib/hayabusa/entity"
  require_relative "../lib/hayabusa/scene"
  require_relative "../lib/hayabusa/collision"
  require_relative "../lib/hayabusa/audio"
  require_relative "../lib/hayabusa/assets"
  require_relative "../lib/hayabusa/resource"

  # Adapts ForwardRenderer and AudioEngine to the minimal context interface
  # expected by PngTextureLoader, GltfMeshLoader, and WavAudioLoader.
  class ResourceContextAdapter
    def initialize(renderer:, audio_engine:)
      @renderer = renderer
      @audio_engine = audio_engine
    end

    def create_texture(width, height, pixels)
      @renderer.create_texture(width: width, height: height, pixels: pixels)
    end

    def create_mesh(mesh_data)
      @renderer.create_mesh(mesh_data)
    end

    def create_audio_buffer(decoded)
      @audio_engine.create_audio_buffer(decoded)
    end
  end

  def generate_title_png_bytes(size: 64)
    pixels = String.new(capacity: size * size * 4, encoding: Encoding::BINARY)
    denom = (size - 1).to_f
    size.times do |y|
      v = (y / denom * 255.0).round
      size.times do |x|
        u = (x / denom * 255.0).round
        border = x < 4 || y < 4 || x >= size - 4 || y >= size - 4
        pixels << (border ? [255, 220, 90, 255].pack("C4") : [u, 110, v, 240].pack("C4"))
      end
    end
    Hayabusa::Assets::PngDecoder.encode_rgba(size, size, pixels)
  end

  def generate_crate_png_bytes(size: 64, cell_size: 8)
    pixels = String.new(capacity: size * size * 4, encoding: Encoding::BINARY)
    size.times do |y|
      size.times do |x|
        even = (((x / cell_size) + (y / cell_size)) % 2).zero?
        pixels << (even ? "\xe0\x90\x38\xff" : "\x2c\x5a\x94\xff")
      end
    end
    Hayabusa::Assets::PngDecoder.encode_rgba(size, size, pixels)
  end

  def generate_chime_wav_bytes(sample_rate: 22_050, duration_sec: 0.15, freq: 440.0)
    sample_count = (sample_rate * duration_sec).round
    samples = Array.new(sample_count) do |i|
      t = i.to_f / sample_rate
      envelope = 1.0 - (i.to_f / sample_count)
      (Math.sin(2.0 * Math::PI * freq * t) * 8_000.0 * envelope).round
    end
    Hayabusa::Assets::WavDecoder.encode_pcm16(channels: 1, sample_rate: sample_rate, samples: samples)
  end

  def generate_bgm_wav_bytes(sample_rate: 22_050)
    # 4-second gentle looping arpeggio (C -> Am -> F -> G, 8 notes x 0.5s).
    note_freqs = [261.63, 329.63, 392.00, 329.63, 220.00, 261.63, 349.23, 392.00]
    note_duration = 0.5
    samples_per_note = (sample_rate * note_duration).round
    samples = Array.new(note_freqs.length * samples_per_note)
    note_freqs.each_with_index do |freq, note_index|
      base = note_index * samples_per_note
      samples_per_note.times do |i|
        progress = i.to_f / samples_per_note
        attack = progress < 0.04 ? (progress / 0.04) : 1.0
        release = progress > 0.85 ? ((1.0 - progress) / 0.15) : 1.0
        env = attack * release
        t = i.to_f / sample_rate
        wave = Math.sin(2.0 * Math::PI * freq * t) + 0.3 * Math.sin(2.0 * Math::PI * (freq * 2.0) * t)
        samples[base + i] = (wave * 4_500.0 * env).round
      end
    end
    Hayabusa::Assets::WavDecoder.encode_pcm16(channels: 1, sample_rate: sample_rate, samples: samples)
  end

  def write_procedural_assets(dir)
    title_png = File.join(dir, "title.png")
    crate_png = File.join(dir, "crate.png")
    crate_glb = File.join(dir, "crate.glb")
    chime_wav = File.join(dir, "chime.wav")
    bgm_wav = File.join(dir, "bgm.wav")

    crate_png_bytes = generate_crate_png_bytes
    File.binwrite(title_png, generate_title_png_bytes)
    File.binwrite(crate_png, crate_png_bytes)
    File.binwrite(
      crate_glb,
      Hayabusa::Assets::GltfDecoder.encode_glb(
        mesh_data: Hayabusa::Renderer::MeshData.cube(size: 1.1),
        png_bytes: crate_png_bytes
      )
    )
    File.binwrite(chime_wav, generate_chime_wav_bytes)
    File.binwrite(bgm_wav, generate_bgm_wav_bytes)

    { title_png: title_png, crate_glb: crate_glb, chime_wav: chime_wav, bgm_wav: bgm_wav }
  end

  class DemoScene < Hayabusa::Scene::Base
    def mark_used_resources(timeline_value)
      return if timeline_value.nil? || timeline_value <= 0

      @gpu_handles&.each do |handle|
        handle.mark_used(timeline_value) unless handle.disposed?
      end
    end

    def camera; nil; end
    def ambient_light; nil; end
    def directional_light; nil; end
  end

  # 2D sample scene exercising Entity::World, SpriteRendererComponent, and ResourceManager.
  class TitleScene < DemoScene
    def initialize(resource_manager:, asset_paths:, viewport:)
      super(name: "TitleScene")
      @resource_manager = resource_manager
      @asset_paths = asset_paths
      @viewport = viewport
      @elapsed = 0.0
      @gpu_handles = []
      @banner_entity = nil
      @texture_handle = nil
    end

    def enter(_manager)
      @texture_handle = track_resource(
        @resource_manager.load(@asset_paths[:title_png], media_type: :texture)
      )
      @gpu_handles = [@texture_handle]

      @banner_entity = @world.create_entity(name: "title_banner")
      @world.add_component(
        @banner_entity,
        Hayabusa::Entity::Components::TransformComponent.new(
          position: Hayabusa::Math::Vector3.new(@viewport[:width] * 0.5, @viewport[:height] * 0.45, 0.0)
        )
      )
      @world.add_component(
        @banner_entity,
        Hayabusa::Entity::Components::SpriteRendererComponent.new(
          sprite: Hayabusa::Renderer::Sprite.new(
            texture: @texture_handle.resource,
            width: 140.0,
            height: 140.0,
            blend_mode: :alpha
          ),
          texture: @asset_paths[:title_png],
          z_index: 1
        )
      )
    end

    def fixed_update(dt)
      @elapsed += dt
      return unless @banner_entity && @world.alive?(@banner_entity)

      @world.update_transform(@banner_entity) do |tr|
        cx = @viewport[:width] * 0.5 + Math.cos(@elapsed * 2.0) * 60.0
        cy = @viewport[:height] * 0.45 + Math.sin(@elapsed * 2.0) * 30.0
        tr.position = Hayabusa::Math::Vector3.new(cx, cy, 0.0)
        tr.rotation = Hayabusa::Math::Quaternion.from_axis_angle(
          Hayabusa::Math::Vector3.new(0.0, 0.0, 1.0),
          @elapsed * 1.2
        )
      end
    end

    def draw(queue)
      return unless @banner_entity && @world.alive?(@banner_entity)

      tr = @world.get_component(@banner_entity, Hayabusa::Entity::Components::TransformComponent)
      sr = @world.get_component(@banner_entity, Hayabusa::Entity::Components::SpriteRendererComponent)
      if tr && sr&.sprite && sr.visible
        sprite = sr.sprite
        sprite.x = tr.position.x
        sprite.y = tr.position.y
        sprite.rotation = @elapsed * 1.2
        queue.submit_sprite(sprite)
      end

      # Minimal 2D HUD panel and badge.
      queue.submit_rect(24.0, 24.0, 260.0, 44.0, color: [0.14, 0.24, 0.4, 0.85], z: 2.0)
      queue.submit_circle(52.0, 46.0, 12.0, color: [0.95, 0.78, 0.24, 0.95], segments: 20, z: 3.0)
    end
  end

  # 3D scene with parent/child hierarchy, Collision::TriggerTracker, Raycast, Audio SE, and 2D HUD.
  class GameplayScene < DemoScene
    ColliderEntry = Struct.new(:id, :shape, keyword_init: true)

    attr_reader :camera, :ambient_light, :directional_light

    def initialize(resource_manager:, audio_engine:, asset_paths:, viewport:, audio_enabled:, stats:)
      super(name: "GameplayScene")
      @resource_manager = resource_manager
      @audio_engine = audio_engine
      @asset_paths = asset_paths
      @viewport = viewport
      @audio_enabled = audio_enabled
      @stats = stats
      @elapsed = 0.0
      @gpu_handles = []
      @root_entity = nil
      @cube_entities = []
      @trigger_tracker = Hayabusa::Collision::TriggerTracker.new
      @last_hit = false
      @model_handle = nil
      @audio_handle = nil
      @material = nil
      @mesh = nil
      @texture = nil
    end

    def enter(_manager)
      @model_handle = track_resource(
        @resource_manager.load(@asset_paths[:crate_glb], media_type: :model)
      )
      @gpu_handles = [@model_handle]

      model_res = @model_handle.resource
      @mesh = model_res[:meshes].first
      @texture = model_res[:textures].first
      @material = Hayabusa::Renderer::Material.new(
        shading: :diffuse,
        color: [1.0, 1.0, 1.0, 1.0],
        texture: @texture,
        blend_mode: :opaque
      )

      if @audio_enabled
        @audio_handle = track_resource(
          @resource_manager.load(@asset_paths[:chime_wav], media_type: :audio)
        )
        @audio_engine.play(@audio_handle.resource, bus: :se, volume: 0.4)
      end

      @camera = Hayabusa::Renderer::Camera3D.new(
        position: Hayabusa::Math::Vector3.new(0.0, 1.5, 4.8),
        target: Hayabusa::Math::Vector3.new(0.0, 0.0, 0.0),
        aspect: @viewport[:width].to_f / @viewport[:height].to_f
      )
      @ambient_light = Hayabusa::Renderer::AmbientLight.new(color: [0.24, 0.26, 0.32], intensity: 1.0)
      @directional_light = Hayabusa::Renderer::DirectionalLight.new(
        direction: Hayabusa::Math::Vector3.new(0.6, 0.9, 0.7),
        color: [1.0, 0.96, 0.9],
        intensity: 1.15
      )

      @root_entity = @world.create_entity(name: "rig_root")
      @world.add_component(@root_entity, Hayabusa::Entity::Components::TransformComponent.new)

      child_a = create_cube_child("cube_a", Hayabusa::Math::Vector3.new(0.0, 0.0, 0.0), :sphere)
      child_b = create_cube_child("cube_b", Hayabusa::Math::Vector3.new(0.0, 0.0, 0.0), :aabb)
      @cube_entities = [child_a, child_b]

      # Evaluate initial triggers and camera raycast so fast frame-capped runs exercise them.
      evaluate_physics
    end

    def fixed_update(dt)
      @elapsed += dt
      return unless @root_entity && @world.alive?(@root_entity)

      @world.update_transform(@root_entity) do |tr|
        tr.rotation = Hayabusa::Math::Quaternion.from_axis_angle(
          Hayabusa::Math::Vector3.new(0.0, 1.0, 0.0),
          @elapsed * 0.8
        )
      end

      offset = Math.sin(@elapsed * 4.5) * 1.15
      @world.update_transform(@cube_entities[0]) do |tr|
        tr.position = Hayabusa::Math::Vector3.new(-offset, 0.0, 0.0)
      end
      @world.update_transform(@cube_entities[1]) do |tr|
        tr.position = Hayabusa::Math::Vector3.new(offset, 0.0, 0.0)
      end

      evaluate_physics
    end

    def draw(queue)
      return unless @mesh && @material

      if @camera && @viewport[:width] > 0 && @viewport[:height] > 0
        @camera.aspect = @viewport[:width].to_f / @viewport[:height].to_f
      end

      @cube_entities.each do |id|
        next unless @world.alive?(id)

        transform = @world.world_matrix(id)
        queue.submit_mesh(mesh: @mesh, transform: transform, material: @material)
      end

      # 2D HUD overlay indicating raycast hit state.
      hud_color = @last_hit ? [0.22, 0.88, 0.48, 0.9] : [0.92, 0.36, 0.28, 0.9]
      queue.submit_rect(24.0, 24.0, 220.0, 28.0, color: [0.1, 0.14, 0.22, 0.85], z: 2.0)
      queue.submit_circle(40.0, 38.0, 8.0, color: hud_color, segments: 16, z: 3.0)
    end

    private

    def evaluate_physics
      entries = @cube_entities.map do |id|
        pos = world_position(id)
        comp = @world.get_component(id, Hayabusa::Entity::Components::ColliderComponent)
        shape =
          if comp.shape == :sphere
            Hayabusa::Collision::Sphere.new(pos, 0.75)
          else
            half = Hayabusa::Math::Vector3.new(0.65, 0.65, 0.65)
            Hayabusa::Math::AABB3.new(pos - half, pos + half)
          end
        ColliderEntry.new(id: id, shape: shape)
      end

      events = @trigger_tracker.step(entries)
      @stats[:trigger_events] += events.length

      ray_dir = (@camera.target - @camera.position).normalize
      ray = Hayabusa::Math::Ray.new(@camera.position, ray_dir)
      @last_hit = entries.any? { |entry| !Hayabusa::Collision::NarrowPhase.raycast(ray, entry.shape).nil? }
      @stats[:raycast_hits] += 1 if @last_hit
    end

    def create_cube_child(name, position, shape_kind)
      id = @world.create_entity(name: name, parent: @root_entity)
      @world.add_component(id, Hayabusa::Entity::Components::TransformComponent.new(position: position))
      @world.add_component(id, Hayabusa::Entity::Components::MeshRendererComponent.new(mesh: @mesh, material: @material))
      @world.add_component(id, Hayabusa::Entity::Components::ColliderComponent.new(shape: shape_kind, trigger: true))
      id
    end

    def world_position(entity_id)
      m = @world.world_matrix(entity_id).m
      Hayabusa::Math::Vector3.new(m[12], m[13], m[14])
    end
  end

  frames_drawn = 0
  transitions = 0
  reaped_total = 0
  selected_name = nil
  runtime_stats = { trigger_events: 0, raycast_hits: 0 }
  viewport = { width: width, height: height }

  Dir.mktmpdir("hayabusa_phase3_") do |asset_dir|
    asset_paths = write_procedural_assets(asset_dir)

    Hayabusa::Platform::SDLVulkanWindow.open(
      title: "Hayabusa Phase 3 Gameplay Scenes",
      width: width,
      height: height,
      resizable: true
    ) do |window|
      Hayabusa::Graphics::VulkanContext.open(window, validation: validation) do |context|
        selected_name = context.selected_device.fetch(:name)
        renderer = nil
        audio_engine = nil
        resource_manager = nil
        scene_manager = nil
        bgm_handle = nil
        audio_enabled = !no_audio

        begin
          renderer = Hayabusa::Renderer::ForwardRenderer.new(context, window, enable_3d: true)
          audio_engine = Hayabusa::Audio::AudioEngine.new
          adapter = ResourceContextAdapter.new(renderer: renderer, audio_engine: audio_engine)
          resource_manager = Hayabusa::Resource::ResourceManager.new(context: adapter)
          resource_manager.register_loader(Hayabusa::Assets::PngTextureLoader.new)
          resource_manager.register_loader(Hayabusa::Assets::GltfMeshLoader.new)
          resource_manager.register_loader(Hayabusa::Assets::WavAudioLoader.new)

          if audio_enabled
            bgm_handle = resource_manager.load(asset_paths[:bgm_wav], media_type: :audio)
            audio_engine.play(bgm_handle.resource, bus: :bgm, volume: 0.35, loop: true)
          end

          scene_manager = Hayabusa::Scene::SceneManager.new
          queue = Hayabusa::Renderer::RenderQueue.new

          build_title = lambda do
            TitleScene.new(
              resource_manager: resource_manager,
              asset_paths: asset_paths,
              viewport: viewport
            )
          end
          build_gameplay = lambda do
            GameplayScene.new(
              resource_manager: resource_manager,
              audio_engine: audio_engine,
              asset_paths: asset_paths,
              viewport: viewport,
              audio_enabled: audio_enabled,
              stats: runtime_stats
            )
          end

          scene_manager.push(build_title.call)
          scene_manager.apply_pending!

          loop_frames = 0
          scene_elapsed = 0.0
          loop_runner = Hayabusa::Core::Loop.new
          stats = loop_runner.run(
            max_frames: max_frames,
            on_events: lambda do |runner|
              window.poll_events do |kind, d1, d2|
                case kind
                when :quit
                  runner.stop!
                when :resized
                  viewport[:width] = d1 if d1 && d1 > 0
                  viewport[:height] = d2 if d2 && d2 > 0
                  renderer.notify_resized
                when :minimized
                  renderer.notify_minimized
                when :restored
                  renderer.notify_restored
                end
              end
              had_pending = scene_manager.pending_count > 0
              scene_manager.apply_pending!
              if had_pending
                transitions += 1
                # Move handles disposed during scene exit into deferred GPU release.
                resource_manager.evict_unused
              end
            end,
            fixed_update: lambda do |dt|
              scene_manager.fixed_update(dt)
            end,
            update: lambda do |dt|
              scene_manager.update(dt)
              audio_engine.update if audio_enabled
              reaped_total += resource_manager.reap(renderer.completed_timeline_value)

              unless transition_test
                scene_elapsed += dt
                if scene_elapsed >= transition_interval
                  scene_elapsed -= transition_interval
                  next_scene = scene_manager.current.is_a?(TitleScene) ? build_gameplay.call : build_title.call
                  scene_manager.replace(next_scene)
                end
              end
            end,
            draw: lambda do |_alpha|
              queue.clear
              active_scene = scene_manager.current
              scene_manager.draw(queue)
              renderer.render_frame(
                queue,
                camera: active_scene&.camera,
                ambient_light: active_scene&.ambient_light,
                directional_light: active_scene&.directional_light
              )
              active_scene&.mark_used_resources(renderer.timeline_value)

              loop_frames += 1
              if transition_test
                case loop_frames
                when 5
                  scene_manager.replace(build_gameplay.call)
                when 10
                  scene_manager.replace(build_title.call)
                end
              end
            end
          )
          frames_drawn = stats.fetch(:frames)
        ensure
          begin
            bgm_handle&.dispose
          rescue StandardError => error
            warn "Hayabusa Phase 3: bgm_handle.dispose during cleanup failed: #{error.message}"
          end
          begin
            scene_manager&.shutdown
          rescue StandardError => error
            warn "Hayabusa Phase 3: scene_manager.shutdown during cleanup failed: #{error.message}"
          end
          begin
            context.device_wait_idle unless context.closed?
          rescue StandardError => error
            warn "Hayabusa Phase 3: device_wait_idle during cleanup failed: #{error.message}"
          end
          begin
            reaped_total += resource_manager.shutdown(completed_timeline_value: Float::INFINITY) if resource_manager
          rescue StandardError => error
            warn "Hayabusa Phase 3: resource_manager.shutdown during cleanup failed: #{error.message}"
          end
          begin
            audio_engine&.close
          rescue StandardError => error
            warn "Hayabusa Phase 3: audio_engine.close during cleanup failed: #{error.message}"
          end
          begin
            renderer&.close
          rescue StandardError => error
            warn "Hayabusa Phase 3: renderer.close during cleanup failed: #{error.message}"
          end
        end
      end
    end
  end

  puts "Frames: #{frames_drawn}, Transitions: #{transitions}, " \
       "TriggerEvents: #{runtime_stats[:trigger_events]}, RaycastHits: #{runtime_stats[:raycast_hits]}, " \
       "GpuReaped: #{reaped_total}, Device: #{selected_name}"
rescue LoadError, StandardError => error
  abort "Hayabusa Phase 3: #{error.message}"
end
