# frozen_string_literal: true

require_relative "../math"
require_relative "entity_id"

module Hayabusa
  module Entity
    class CycleError < ArgumentError; end

    module Components
      class TransformComponent
        attr_accessor :position, :rotation, :scale

        def initialize(
          position: Math::Vector3.zero,
          rotation: Math::Quaternion.identity,
          scale: Math::Vector3.one
        )
          @position = position
          @rotation = rotation
          @scale = scale
          @dirty = true
        end

        def mark_dirty!
          @dirty = true
          self
        end

        def clear_dirty!
          @dirty = false
          self
        end

        def dirty?
          @dirty
        end

        def to_mat4
          Math::Matrix4.from_trs(@position, @rotation, @scale)
        end
      end

      SpriteRendererComponent = Struct.new(:sprite, :texture, :color, :visible, :z_index, keyword_init: true) do
        def initialize(sprite: nil, texture: nil, color: nil, visible: true, z_index: 0)
          super
        end
      end

      MeshRendererComponent = Struct.new(:mesh, :material, :source, keyword_init: true)
      CameraComponent = Struct.new(:camera, keyword_init: true)
      LightComponent = Struct.new(:light, keyword_init: true)

      ColliderComponent = Struct.new(:shape, :trigger, :enabled, :layer, keyword_init: true) do
        def initialize(shape: nil, trigger: false, enabled: true, layer: 0)
          super
        end
      end

      ScriptComponent = Struct.new(:path, :instance, keyword_init: true)
    end

    # Entity-Component store with generational IDs, safe-point command queueing,
    # acyclic Transform hierarchy, and lazily cached world matrices.
    class World
      attr_reader :entity_count

      def initialize
        @generations = []
        @alive = []
        @free_indices = []
        @names = {}
        @persistent_ids = {}
        @persistent_index = {}
        @parents = {}
        @children = {}
        @components = {}
        @world_matrices = {}
        @local_snapshots = {}
        @dirty_transforms = {}
        @systems = []
        @iterating = 0
        @command_queue = []
        @entity_count = 0
      end

      def create_entity(name: nil, persistent_id: nil, parent: nil)
        if persistent_id
          raise ArgumentError, "persistent_id must be a non-empty String" if !persistent_id.is_a?(String) || persistent_id.empty?
          raise ArgumentError, "duplicate persistent_id: #{persistent_id}" if @persistent_index.key?(persistent_id)
          persistent_id = persistent_id.dup.freeze unless persistent_id.frozen?
        end
        if parent && !alive?(parent)
          raise ArgumentError, "parent entity is not alive: #{parent}"
        end

        id = allocate_entity_id
        if @iterating > 0
          @command_queue << [:create_entity, id, name, persistent_id, parent]
          return id
        end

        activate_entity(id, name: name, persistent_id: persistent_id, parent: parent)
        id
      end

      def destroy_entity(id)
        if @iterating > 0
          return false unless alive?(id) || @command_queue.any? { |cmd| cmd[0] == :create_entity && cmd[1] == id }

          @command_queue << [:destroy_entity, id]
          return true
        end

        return false unless alive?(id)

        destroy_entity_immediate(id)
        true
      end

      def alive?(id)
        return false unless id.is_a?(EntityId)

        idx = id.index
        idx < @generations.length && @alive[idx] && @generations[idx] == id.generation
      end

      def entity_name(id)
        return nil unless alive?(id)

        @names[id.index]
      end

      def persistent_id(id)
        return nil unless alive?(id)

        @persistent_ids[id.index]
      end

      def find_by_persistent_id(pid)
        @persistent_index[pid]
      end

      def entity_ids
        ids = []
        @alive.each_with_index do |is_alive, idx|
          ids << EntityId.new(idx, @generations[idx]) if is_alive
        end
        ids
      end

      def add_component(id, component)
        if @iterating > 0
          @command_queue << [:add_component, id, component]
          return component
        end

        ensure_alive!(id)
        add_component_immediate(id, component)
      end

      def remove_component(id, type)
        if @iterating > 0
          @command_queue << [:remove_component, id, type]
          return nil
        end

        return nil unless alive?(id)

        remove_component_immediate(id, type)
      end

      def get_component(id, type)
        return nil unless alive?(id)

        store = @components[type]
        store ? store[id.index] : nil
      end

      def has_component?(id, type)
        return false unless alive?(id)

        store = @components[type]
        store ? store.key?(id.index) : false
      end

      def components_of(id)
        return {} unless alive?(id)

        idx = id.index
        result = {}
        @components.each do |type, store|
          result[type] = store[idx] if store.key?(idx)
        end
        result
      end

      def query(*types)
        if types.empty?
          return block_given? ? nil : []
        end

        stores = types.map { |t| @components[t] }
        if stores.any?(&:nil?)
          return block_given? ? nil : []
        end

        driver = stores.min_by(&:size)
        return block_given? ? nil : [] if driver.empty?

        if block_given?
          @iterating += 1
          begin
            driver.each_key do |idx|
              next unless @alive[idx]
              next unless stores.all? { |s| s.key?(idx) }

              row = [EntityId.new(idx, @generations[idx])]
              stores.each { |s| row << s[idx] }
              yield row
            end
          ensure
            @iterating -= 1
            flush_commands! if @iterating == 0
          end
          nil
        else
          results = []
          driver.each_key do |idx|
            next unless @alive[idx]
            next unless stores.all? { |s| s.key?(idx) }

            row = [EntityId.new(idx, @generations[idx])]
            stores.each { |s| row << s[idx] }
            results << row
          end
          results
        end
      end

      def set_parent(child_id, parent_id)
        if @iterating > 0
          @command_queue << [:set_parent, child_id, parent_id]
          return nil
        end

        set_parent_immediate(child_id, parent_id)
      end

      def parent_of(id)
        return nil unless alive?(id)

        parent_idx = @parents[id.index]
        return nil unless parent_idx

        EntityId.new(parent_idx, @generations[parent_idx])
      end

      def children_of(id)
        return [] unless alive?(id)

        child_indices = @children[id.index]
        return [] unless child_indices

        child_indices.map { |idx| EntityId.new(idx, @generations[idx]) }
      end

      def mark_transform_dirty(id)
        return unless alive?(id)

        stack = [id.index]
        until stack.empty?
          idx = stack.pop
          next unless @alive[idx]

          @dirty_transforms[idx] = true
          @world_matrices.delete(idx)

          children = @children[idx]
          stack.concat(children) if children && !children.empty?
        end
      end

      def update_transform(id)
        ensure_alive!(id)
        transform = get_component(id, Components::TransformComponent)
        raise ArgumentError, "entity #{id} has no TransformComponent" unless transform

        yield transform
        transform.mark_dirty!
        mark_transform_dirty(id)
        transform
      end

      def world_matrix(id)
        ensure_alive!(id)
        compute_world_matrix(id.index)
      end

      def register_system(name = nil, system = nil, &block)
        callable = block || system
        raise ArgumentError, "system callable or block is required" unless callable.respond_to?(:call)

        @systems << [name, callable]
        self
      end

      def run_systems(dt)
        @iterating += 1
        begin
          @systems.each { |_name, system| system.call(self, dt) }
        ensure
          @iterating -= 1
          flush_commands! if @iterating == 0
        end
        nil
      end

      def pending_commands?
        !@command_queue.empty?
      end

      def flush_commands!
        return if @iterating.positive? || @command_queue.empty?

        # Swap queue so commands remain ordered and re-entrant flushes stay clean.
        commands = @command_queue
        @command_queue = []
        first_error = nil

        commands.each do |cmd|
          begin
            case cmd[0]
            when :create_entity
              activate_entity(cmd[1], name: cmd[2], persistent_id: cmd[3], parent: cmd[4])
            when :destroy_entity
              destroy_entity_immediate(cmd[1]) if alive?(cmd[1])
            when :add_component
              add_component_immediate(cmd[1], cmd[2]) if alive?(cmd[1])
            when :remove_component
              remove_component_immediate(cmd[1], cmd[2]) if alive?(cmd[1])
            when :set_parent
              child_id = cmd[1]
              parent_id = cmd[2]
              next unless alive?(child_id)
              next if parent_id && !alive?(parent_id)

              set_parent_immediate(child_id, parent_id)
            end
          rescue StandardError => error
            first_error ||= error
          end
        end

        # When called from an ensure block during unwinding, preserve the original exception.
        raise first_error if first_error && $!.nil?

        nil
      end

      private

      def allocate_entity_id
        if @free_indices.empty?
          index = @generations.length
          @generations << 0
          @alive << false
        else
          index = @free_indices.pop
          @alive[index] = false
        end

        EntityId.new(index, @generations[index])
      end

      def activate_entity(id, name: nil, persistent_id: nil, parent: nil)
        index = id.index
        if persistent_id && @persistent_index.key?(persistent_id)
          # A queued creation may conflict with an earlier creation in the same batch.
          @generations[index] += 1
          @free_indices << index
          raise ArgumentError, "duplicate persistent_id: #{persistent_id}"
        end

        @alive[index] = true
        @names[index] = name
        if persistent_id
          @persistent_ids[index] = persistent_id
          @persistent_index[persistent_id] = id
        end
        @children[index] = []
        @dirty_transforms[index] = true
        @entity_count += 1

        set_parent_immediate(id, parent) if parent && alive?(parent)
      end

      def ensure_alive!(id)
        raise ArgumentError, "entity is not alive: #{id}" unless alive?(id)
      end

      def add_component_immediate(id, component)
        type = component.class
        store = (@components[type] ||= {})
        store[id.index] = component

        if component.is_a?(Components::TransformComponent)
          mark_transform_dirty(id)
        end

        component
      end

      def remove_component_immediate(id, type)
        store = @components[type]
        return nil unless store

        removed = store.delete(id.index)
        if removed && type == Components::TransformComponent
          @local_snapshots.delete(id.index)
          mark_transform_dirty(id)
        end
        removed
      end

      def destroy_entity_immediate(id)
        idx = id.index
        parent_idx = @parents.delete(idx)
        @children[parent_idx]&.delete(idx) if parent_idx

        # Collect subtree iteratively so deep hierarchies cannot overflow the Ruby stack.
        to_destroy = []
        stack = [idx]
        until stack.empty?
          current = stack.pop
          next unless @alive[current]

          to_destroy << current
          kids = @children[current]
          stack.concat(kids) if kids && !kids.empty?
        end

        to_destroy.each do |dead_idx|
          @alive[dead_idx] = false
          @generations[dead_idx] += 1
          @free_indices << dead_idx

          pid = @persistent_ids.delete(dead_idx)
          @persistent_index.delete(pid) if pid
          @names.delete(dead_idx)
          @parents.delete(dead_idx)
          @children.delete(dead_idx)
          @world_matrices.delete(dead_idx)
          @local_snapshots.delete(dead_idx)
          @dirty_transforms.delete(dead_idx)
          @components.each_value { |store| store.delete(dead_idx) }
          @entity_count -= 1
        end
      end

      def set_parent_immediate(child_id, parent_id)
        ensure_alive!(child_id)
        ensure_alive!(parent_id) if parent_id

        child_idx = child_id.index
        new_parent_idx = parent_id&.index

        if new_parent_idx
          cursor = new_parent_idx
          while cursor
            if cursor == child_idx
              raise CycleError, "setting parent #{parent_id} on #{child_id} would create a cycle"
            end
            cursor = @parents[cursor]
          end
        end

        old_parent_idx = @parents[child_idx]
        return if old_parent_idx == new_parent_idx

        @children[old_parent_idx]&.delete(child_idx) if old_parent_idx

        if new_parent_idx
          @parents[child_idx] = new_parent_idx
          (@children[new_parent_idx] ||= []) << child_idx
        else
          @parents.delete(child_idx)
        end

        mark_transform_dirty(child_id)
      end

      def compute_world_matrix(idx)
        transform = @components[Components::TransformComponent]&.fetch(idx, nil)
        snapshot = snapshot_transform(transform)
        local_changed = transform&.dirty? || @local_snapshots[idx] != snapshot

        if local_changed
          invalidate_subtree(idx)
        end

        parent_idx = @parents[idx]
        parent_world = parent_idx ? compute_world_matrix(parent_idx) : nil

        cached = @world_matrices[idx]
        if cached && !@dirty_transforms[idx]
          return cached
        end

        local_matrix = transform ? transform.to_mat4 : Math::Matrix4.identity
        world = parent_world ? parent_world * local_matrix : local_matrix

        @world_matrices[idx] = world
        @local_snapshots[idx] = snapshot
        @dirty_transforms.delete(idx)
        transform&.clear_dirty!
        world
      end

      def invalidate_subtree(root_idx)
        stack = [root_idx]
        until stack.empty?
          idx = stack.pop
          next unless @alive[idx]

          @dirty_transforms[idx] = true
          @world_matrices.delete(idx)

          children = @children[idx]
          stack.concat(children) if children && !children.empty?
        end
      end

      def snapshot_transform(transform)
        return nil unless transform

        p = transform.position
        r = transform.rotation
        s = transform.scale
        [p.x, p.y, p.z, r.x, r.y, r.z, r.w, s.x, s.y, s.z]
      end
    end
  end
end
