# frozen_string_literal: true

require "json"
require_relative "../entity"

module Hayabusa
  module Scene
    class SceneFormatError < StandardError; end

    # Owns an Entity::World and references to scene-scoped Resource::Handle instances.
    # Lifecycle hooks default to no-ops so subclasses only override what they need.
    class Base
      attr_reader :name, :world
      attr_accessor :draw_below

      def initialize(name: nil, world: nil, draw_below: false)
        @name = name
        @world = world || Entity::World.new
        @draw_below = !!draw_below
        @tracked_resources = []
      end

      def enter(_manager); end
      def fixed_update(_dt); end
      def update(_dt); end
      def draw(_render_queue); end
      def pause; end
      def resume; end
      def exit; end

      # Registers a Resource::Handle owned by this scene.
      # Returns the handle for convenient assignment.
      def track_resource(handle)
        return nil if handle.nil?
        raise ArgumentError, "tracked resource must respond to #dispose" unless handle.respond_to?(:dispose)

        @tracked_resources << handle
        handle
      end

      # Releases only this scene's handle references; shared resource entries stay alive
      # while other handles still reference them.
      def release_tracked_resources!
        handles = @tracked_resources
        @tracked_resources = []
        first_error = nil
        handles.each do |handle|
          begin
            handle.dispose
          rescue StandardError => error
            first_error ||= error
          end
        end
        raise first_error if first_error

        nil
      end

      def tracked_resource_count
        @tracked_resources.length
      end
    end

    # Validates and converts Scene JSON (schema_version: 1) <-> Hayabusa::Scene::Base.
    module Serializer
      SCHEMA_VERSION = 1

      module_function

      def load_json(json_string)
        data = JSON.parse(json_string)
        load_hash(data)
      rescue JSON::ParserError => e
        raise SceneFormatError, "invalid scene JSON: #{e.message}"
      end

      def dump_json(scene, pretty: false)
        data = dump_hash(scene)
        pretty ? JSON.pretty_generate(data) : JSON.generate(data)
      end

      def load_hash(hash)
        raise SceneFormatError, "scene root must be a Hash" unless hash.is_a?(Hash)

        version = hash["schema_version"]
        unless version.is_a?(Integer) && version == SCHEMA_VERSION
          raise SceneFormatError, "unsupported schema_version: #{version.inspect} (expected #{SCHEMA_VERSION})"
        end

        entities_data = hash["entities"]
        raise SceneFormatError, "entities must be an Array" unless entities_data.is_a?(Array)

        seen_ids = {}
        parent_map = {}

        entities_data.each_with_index do |entry, idx|
          raise SceneFormatError, "entity at index #{idx} must be a Hash" unless entry.is_a?(Hash)

          pid = entry["id"]
          if !pid.is_a?(String) || pid.empty?
            raise SceneFormatError, "entity at index #{idx} must have a non-empty String id"
          end
          if seen_ids.key?(pid)
            raise SceneFormatError, "duplicate entity id: #{pid}"
          end

          seen_ids[pid] = entry
          parent_id = entry["parent"]
          if !parent_id.nil? && (!parent_id.is_a?(String) || parent_id.empty?)
            raise SceneFormatError, "entity #{pid} parent must be a non-empty String or nil"
          end
          parent_map[pid] = parent_id
        end

        validate_parent_references_and_cycles!(parent_map)

        scene = Base.new(name: hash["name"])
        world = scene.world
        id_map = {}

        entities_data.each do |entry|
          pid = entry["id"]
          entity_id = world.create_entity(name: entry["name"], persistent_id: pid)
          id_map[pid] = entity_id

          components = entry["components"]
          components = {} if components.nil?
          raise SceneFormatError, "entity #{pid} components must be a Hash" unless components.is_a?(Hash)

          load_components(world, entity_id, pid, components)
        end

        parent_map.each do |pid, parent_pid|
          next unless parent_pid

          world.set_parent(id_map[pid], id_map[parent_pid])
        end

        scene
      end

      def dump_hash(scene)
        world = scene.world
        ids = world.entity_ids

        # Build persistent ID map first so parent references are always consistent.
        pid_map = {}
        used_pids = {}
        ids.each do |id|
          pid = world.persistent_id(id)
          if pid
            pid_map[id] = pid
            used_pids[pid] = true
          end
        end

        next_auto = 0
        ids.each do |id|
          next if pid_map.key?(id)

          candidate = "entity_#{next_auto}"
          while used_pids.key?(candidate)
            next_auto += 1
            candidate = "entity_#{next_auto}"
          end
          next_auto += 1
          pid_map[id] = candidate
          used_pids[candidate] = true
        end

        serialized_entities = ids.map do |id|
          parent_id = world.parent_of(id)
          {
            "id" => pid_map[id],
            "name" => world.entity_name(id),
            "parent" => parent_id ? pid_map[parent_id] : nil,
            "components" => dump_components(world, id)
          }
        end

        {
          "schema_version" => SCHEMA_VERSION,
          "name" => scene.name,
          "entities" => serialized_entities
        }
      end

      def validate_parent_references_and_cycles!(parent_map)
        parent_map.each do |pid, parent_pid|
          next unless parent_pid

          unless parent_map.key?(parent_pid)
            raise SceneFormatError, "entity #{pid} references unknown parent: #{parent_pid}"
          end
        end

        parent_map.each_key do |pid|
          visited = {}
          cursor = pid
          while cursor
            if visited.key?(cursor)
              raise SceneFormatError, "parent cycle detected involving entity: #{cursor}"
            end
            visited[cursor] = true
            cursor = parent_map[cursor]
          end
        end
      end

      def load_components(world, entity_id, pid, components)
        components.each do |type_name, data|
          raise SceneFormatError, "entity #{pid} component #{type_name} must be a Hash" unless data.is_a?(Hash)

          case type_name
          when "transform"
            pos = parse_vec3!(data["position"], "transform.position", pid)
            rot = parse_quat!(data["rotation"], "transform.rotation", pid)
            scl = parse_vec3!(data["scale"], "transform.scale", pid, default: [1.0, 1.0, 1.0])
            world.add_component(
              entity_id,
              Entity::Components::TransformComponent.new(position: pos, rotation: rot, scale: scl)
            )
          when "mesh_renderer"
            source = data["source"]
            validate_relative_path!(source, "mesh_renderer.source", pid) unless source.nil?
            world.add_component(
              entity_id,
              Entity::Components::MeshRendererComponent.new(source: source)
            )
          when "sprite_renderer"
            texture = data.key?("texture") && !data["texture"].nil? ? data["texture"] : data["source"]
            validate_relative_path!(texture, "sprite_renderer.texture", pid) unless texture.nil?
            visible = data.key?("visible") ? !!data["visible"] : true
            z_index = data.fetch("z_index", 0)
            world.add_component(
              entity_id,
              Entity::Components::SpriteRendererComponent.new(
                texture: texture,
                visible: visible,
                z_index: z_index
              )
            )
          when "script"
            path = data["path"]
            validate_relative_path!(path, "script.path", pid) unless path.nil?
            world.add_component(
              entity_id,
              Entity::Components::ScriptComponent.new(path: path)
            )
          when "collider"
            world.add_component(
              entity_id,
              Entity::Components::ColliderComponent.new(
                shape: data["shape"],
                trigger: !!data["trigger"],
                enabled: data.key?("enabled") ? !!data["enabled"] : true,
                layer: data.fetch("layer", 0)
              )
            )
          when "camera"
            world.add_component(entity_id, Entity::Components::CameraComponent.new(camera: data["camera"]))
          when "light"
            world.add_component(entity_id, Entity::Components::LightComponent.new(light: data["light"]))
          else
            raise SceneFormatError, "entity #{pid} has unknown component type: #{type_name}"
          end
        end
      end

      def dump_components(world, entity_id)
        out = {}
        world.components_of(entity_id).each do |type, comp|
          case type.name
          when Entity::Components::TransformComponent.name
            pos = comp.position.to_a
            rot = comp.rotation.to_a
            scl = comp.scale.to_a
            validate_finite_array!(pos, 3, "transform.position", entity_id)
            validate_finite_array!(rot, 4, "transform.rotation", entity_id)
            validate_finite_array!(scl, 3, "transform.scale", entity_id)
            out["transform"] = { "position" => pos, "rotation" => rot, "scale" => scl }
          when Entity::Components::MeshRendererComponent.name
            entry = {}
            unless comp.source.nil?
              validate_relative_path!(comp.source, "mesh_renderer.source", entity_id)
              entry["source"] = comp.source
            end
            out["mesh_renderer"] = entry
          when Entity::Components::SpriteRendererComponent.name
            entry = { "visible" => !!comp.visible, "z_index" => comp.z_index }
            unless comp.texture.nil?
              validate_relative_path!(comp.texture, "sprite_renderer.texture", entity_id)
              entry["texture"] = comp.texture
            end
            out["sprite_renderer"] = entry
          when Entity::Components::ScriptComponent.name
            entry = {}
            unless comp.path.nil?
              validate_relative_path!(comp.path, "script.path", entity_id)
              entry["path"] = comp.path
            end
            out["script"] = entry
          when Entity::Components::ColliderComponent.name
            out["collider"] = {
              "shape" => comp.shape,
              "trigger" => !!comp.trigger,
              "enabled" => !!comp.enabled,
              "layer" => comp.layer
            }
          when Entity::Components::CameraComponent.name
            out["camera"] = { "camera" => comp.camera }
          when Entity::Components::LightComponent.name
            out["light"] = { "light" => comp.light }
          end
        end
        out
      end

      def parse_vec3!(value, field, pid, default: [0.0, 0.0, 0.0])
        arr = value.nil? ? default : value
        validate_finite_array!(arr, 3, field, pid)
        Math::Vector3.new(arr[0], arr[1], arr[2])
      end

      def parse_quat!(value, field, pid)
        arr = value.nil? ? [0.0, 0.0, 0.0, 1.0] : value
        validate_finite_array!(arr, 4, field, pid)
        Math::Quaternion.new(arr[0], arr[1], arr[2], arr[3])
      end

      def validate_finite_array!(value, expected_len, field, pid)
        unless value.is_a?(Array) && value.length == expected_len
          raise SceneFormatError, "entity #{pid} #{field} must be an Array of #{expected_len} numbers"
        end

        value.each do |num|
          unless (num.is_a?(Integer) || num.is_a?(Float)) && num.to_f.finite?
            raise SceneFormatError, "entity #{pid} #{field} contains non-finite value: #{num.inspect}"
          end
        end
      end

      def validate_relative_path!(path, field, pid)
        if !path.is_a?(String) || path.empty?
          raise SceneFormatError, "entity #{pid} #{field} must be a non-empty String"
        end
        if path.include?("\0")
          raise SceneFormatError, "entity #{pid} #{field} must not contain null bytes"
        end
        if path.start_with?("/", "\\") || path.match?(/\A[A-Za-z][A-Za-z0-9+.\-]*:/)
          raise SceneFormatError, "entity #{pid} #{field} must be a project-relative path: #{path}"
        end

        segments = path.split(%r{[/\\]})
        if segments.include?("..")
          raise SceneFormatError, "entity #{pid} #{field} must not escape project root: #{path}"
        end
      end

      private_class_method :validate_parent_references_and_cycles!,
                           :load_components,
                           :dump_components,
                           :parse_vec3!,
                           :parse_quat!,
                           :validate_finite_array!,
                           :validate_relative_path!
    end
  end
end
