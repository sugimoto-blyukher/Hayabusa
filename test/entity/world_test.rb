# frozen_string_literal: true

require "minitest/autorun"
require_relative "../../lib/hayabusa/entity"

class EntityWorldTest < Minitest::Test
  World = Hayabusa::Entity::World
  EntityId = Hayabusa::Entity::EntityId
  CycleError = Hayabusa::Entity::CycleError
  C = Hayabusa::Entity::Components
  V3 = Hayabusa::Math::Vector3
  Q = Hayabusa::Math::Quaternion

  def test_generational_id_rejects_stale_reference_after_slot_reuse
    world = World.new
    first = world.create_entity(name: "first")
    assert world.alive?(first)

    assert world.destroy_entity(first)
    refute world.alive?(first)
    refute world.destroy_entity(first)
    assert_nil world.entity_name(first)

    reused = world.create_entity(name: "reused")
    assert_equal first.index, reused.index
    assert_equal first.generation + 1, reused.generation
    assert_equal reused, world.entity_ids.first
    refute_equal first, reused
    refute world.alive?(first)
    assert world.alive?(reused)
    assert_equal "reused", world.entity_name(reused)
  end

  def test_component_lifecycle_and_query
    world = World.new
    a = world.create_entity(name: "a")
    b = world.create_entity(name: "b")

    ta = world.add_component(a, C::TransformComponent.new(position: V3.new(1.0, 2.0, 3.0)))
    ma = world.add_component(a, C::MeshRendererComponent.new(source: "assets/models/a.glb"))
    world.add_component(b, C::TransformComponent.new)

    assert world.has_component?(a, C::TransformComponent)
    assert_same ta, world.get_component(a, C::TransformComponent)
    refute world.has_component?(b, C::MeshRendererComponent)

    rows = world.query(C::TransformComponent, C::MeshRendererComponent)
    assert_equal [[a, ta, ma]], rows

    world.remove_component(a, C::MeshRendererComponent)
    assert_equal [], world.query(C::TransformComponent, C::MeshRendererComponent)
  end

  def test_structural_changes_are_deferred_during_query_and_system_iteration
    world = World.new
    e1 = world.create_entity(name: "e1")
    e2 = world.create_entity(name: "e2")
    world.add_component(e1, C::TransformComponent.new)
    world.add_component(e2, C::TransformComponent.new)

    visited = []
    world.query(C::TransformComponent) do |id, _t|
      visited << id
      if id == e1
        world.destroy_entity(e2)
        world.add_component(e1, C::LightComponent.new(light: :sun))
        world.remove_component(e1, C::TransformComponent)
      end
      # Still deferred while iterating.
      assert world.alive?(e2)
      refute world.has_component?(e1, C::LightComponent)
      assert world.has_component?(e1, C::TransformComponent)
    end

    assert_equal [e1, e2], visited
    refute world.alive?(e2)
    assert world.has_component?(e1, C::LightComponent)
    refute world.has_component?(e1, C::TransformComponent)

    # Also verify run_systems flushes at the safe point after all systems complete.
    e3 = world.create_entity(name: "e3")
    world.register_system(:destroyer) { |w, _dt| w.destroy_entity(e3) }
    world.register_system(:observer) { |w, _dt| assert w.alive?(e3) }
    world.run_systems(1.0 / 60.0)
    refute world.alive?(e3)
  end

  def test_transform_hierarchy_world_matrix_cache_and_dirty_propagation
    world = World.new
    parent = world.create_entity(name: "parent")
    child = world.create_entity(name: "child", parent: parent)

    parent_t = world.add_component(parent, C::TransformComponent.new(position: V3.new(10.0, 0.0, 0.0)))
    world.add_component(child, C::TransformComponent.new(position: V3.new(0.0, 5.0, 0.0)))

    m1 = world.world_matrix(child)
    assert_in_delta 10.0, m1[12], 1e-6
    assert_in_delta 5.0, m1[13], 1e-6

    # Cached matrix is reused when nothing changed.
    m2 = world.world_matrix(child)
    assert_same m1, m2

    # Direct mutation of parent's position invalidates child's cached world matrix.
    parent_t.position.x = 20.0
    m3 = world.world_matrix(child)
    refute_same m1, m3
    assert_in_delta 20.0, m3[12], 1e-6
    assert_in_delta 5.0, m3[13], 1e-6

    # Rotation on parent transforms child offset.
    world.update_transform(parent) do |t|
      t.position = V3.zero
      t.rotation = Q.from_axis_angle(V3.unit_z, ::Math::PI / 2.0)
    end
    m4 = world.world_matrix(child)
    assert_in_delta(-5.0, m4[12], 1e-6)
    assert_in_delta 0.0, m4[13], 1e-6
  end

  def test_cyclic_parenting_is_rejected_and_destroy_cascades
    world = World.new
    a = world.create_entity(name: "a")
    b = world.create_entity(name: "b", parent: a)
    c = world.create_entity(name: "c", parent: b)

    assert_raises(CycleError) { world.set_parent(a, a) }
    assert_raises(CycleError) { world.set_parent(a, c) }

    world.destroy_entity(b)
    assert world.alive?(a)
    refute world.alive?(b)
    refute world.alive?(c)
    assert_equal [], world.children_of(a)
  end

  def test_create_entity_with_parent_is_deferred_during_iteration
    world = World.new
    parent = world.create_entity(name: "parent")
    world.add_component(parent, C::TransformComponent.new)

    created = nil
    world.query(C::TransformComponent) do |id, _t|
      created = world.create_entity(name: "child", parent: id)
      world.add_component(created, C::TransformComponent.new)
      world.flush_commands!
      # Reserved ID must not become visible until the safe-point flush.
      refute world.alive?(created)
      assert_equal [], world.children_of(parent)
      assert_equal 1, world.entity_count
    end

    assert world.alive?(created)
    assert_equal parent, world.parent_of(created)
    assert_equal [created], world.children_of(parent)
    assert world.has_component?(created, C::TransformComponent)
    assert_equal 2, world.entity_count
  end

  def test_persistent_id_is_stable_across_deferred_creation_and_destruction
    world = World.new
    key = +"player"
    id = nil
    world.register_system do |w, _dt|
      id = w.create_entity(persistent_id: key)
      key << "2"
    end
    world.run_systems(0)
    assert_equal id, world.find_by_persistent_id("player")
    assert_equal "player", world.persistent_id(id)
    world.destroy_entity(id)
    assert_nil world.find_by_persistent_id("player")
  end

  def test_destroy_before_deferred_creation_is_applied
    world = World.new
    world.register_system do |w, _dt|
      assert w.destroy_entity(w.create_entity)
    end
    world.run_systems(0)
    assert_empty world.entity_ids
  end

  def test_failed_deferred_creation_releases_the_reserved_slot
    world = World.new
    rejected = nil
    world.register_system do |w, _dt|
      w.create_entity(persistent_id: "player")
      rejected = w.create_entity(persistent_id: "player")
    end
    assert_raises(ArgumentError) { world.run_systems(0) }
    next_id = world.create_entity
    assert_equal rejected.index, next_id.index
    refute world.alive?(rejected)
  end

  def test_flush_commands_continues_after_cycle_error
    world = World.new
    a = world.create_entity(name: "a")
    b = world.create_entity(name: "b", parent: a)
    c = world.create_entity(name: "c")
    world.add_component(a, C::TransformComponent.new)

    assert_raises(CycleError) do
      world.query(C::TransformComponent) do |_id, _t|
        world.set_parent(a, b)
        world.add_component(c, C::LightComponent.new(light: :point))
      end
    end

    # Remaining command after CycleError must still have been applied.
    assert world.has_component?(c, C::LightComponent)
  end
end
