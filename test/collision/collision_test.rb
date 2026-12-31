# frozen_string_literal: true

require "minitest/autorun"
require_relative "../../lib/hayabusa/collision"
require_relative "../../lib/hayabusa/entity/entity_id"

class CollisionTest < Minitest::Test
  V2 = Hayabusa::Math::Vector2
  V3 = Hayabusa::Math::Vector3
  AABB2 = Hayabusa::Math::AABB2
  AABB3 = Hayabusa::Math::AABB3
  Ray3D = Hayabusa::Math::Ray
  C = Hayabusa::Collision
  NP = Hayabusa::Collision::NarrowPhase

  Entry = Struct.new(:id, :shape)

  def test_shape_validation_and_bounds
    assert_raises(ArgumentError) { C::Circle.new(0, 0, 0) }
    assert_raises(ArgumentError) { C::Circle.new(0, 0, -1) }
    assert_raises(ArgumentError) { C::Circle.new(0, 0, Float::NAN) }
    assert_raises(ArgumentError) { C::Circle.new(0, 0, Float::INFINITY) }

    assert_raises(ArgumentError) { C::Sphere.new(V3.zero, 0) }
    assert_raises(ArgumentError) { C::Sphere.new(V3.zero, -2) }
    assert_raises(ArgumentError) { C::Sphere.new(V3.zero, Float::INFINITY) }

    assert_raises(ArgumentError) { C::Ray2D.new(V2.new(0, 0), V2.new(0, 0)) }

    circle = C::Circle.new(3, 4, 2)
    assert_equal V2.new(3, 4), circle.center
    bounds2 = circle.aabb
    assert_kind_of AABB2, bounds2
    assert_equal [1.0, 2.0, 5.0, 6.0], [bounds2.min_x, bounds2.min_y, bounds2.max_x, bounds2.max_y]

    sphere = C::Sphere.new(V3.new(1, 2, 3), 2)
    bounds3 = sphere.aabb
    assert_kind_of AABB3, bounds3
    assert_equal V3.new(-1, 0, 1), bounds3.min
    assert_equal V3.new(3, 4, 5), bounds3.max

    ray = C::Ray2D.new(V2.new(1, 2), V2.new(3, 4))
    assert ray.direction.approx_equal?(V2.new(0.6, 0.8))
    assert ray.point_at(5.0).approx_equal?(V2.new(4, 6))
  end

  def test_point_intersection_and_boundary
    aabb2 = AABB2.new(0, 0, 10, 10)
    assert NP.point_in_aabb2?(V2.new(5, 5), aabb2)
    assert NP.point_in_aabb2?(V2.new(0, 5), aabb2)
    refute NP.point_in_aabb2?(V2.new(0, 5), aabb2, include_boundary: false)
    refute NP.point_in_aabb2?(V2.new(11, 5), aabb2)

    circle = C::Circle.new(0, 0, 5)
    assert NP.point_in_circle?(V2.new(3, 4), circle)
    refute NP.point_in_circle?(V2.new(3, 4), circle, include_boundary: false)
    refute NP.point_in_circle?(V2.new(5, 1), circle)

    aabb3 = AABB3.new(V3.new(0, 0, 0), V3.new(4, 4, 4))
    assert NP.point_in_aabb3?(V3.new(2, 2, 2), aabb3)
    assert NP.point_in_aabb3?(V3.new(4, 2, 2), aabb3)
    refute NP.point_in_aabb3?(V3.new(4, 2, 2), aabb3, include_boundary: false)
    refute NP.point_in_aabb3?(V3.new(5, 2, 2), aabb3)

    sphere = C::Sphere.new(V3.zero, 5)
    assert NP.point_in_sphere?(V3.new(0, 3, 4), sphere)
    refute NP.point_in_sphere?(V3.new(0, 3, 4), sphere, include_boundary: false)
    refute NP.point_in_sphere?(V3.new(0, 3, 5), sphere)
  end

  def test_2d_shape_intersections_and_dispatch
    a = AABB2.new(0, 0, 4, 4)
    b_overlap = AABB2.new(2, 2, 6, 6)
    b_touch = AABB2.new(4, 0, 8, 4)
    b_miss = AABB2.new(5, 0, 9, 4)

    assert NP.intersects_aabb2_aabb2?(a, b_overlap)
    assert NP.intersects_aabb2_aabb2?(a, b_touch)
    refute NP.intersects_aabb2_aabb2?(a, b_touch, include_boundary: false)
    refute NP.intersects_aabb2_aabb2?(a, b_miss)

    c1 = C::Circle.new(0, 0, 2)
    c2_overlap = C::Circle.new(3, 0, 2)
    c2_touch = C::Circle.new(4, 0, 2)
    c2_miss = C::Circle.new(5, 0, 2)

    assert NP.intersects_circle_circle?(c1, c2_overlap)
    assert NP.intersects_circle_circle?(c1, c2_touch)
    refute NP.intersects_circle_circle?(c1, c2_touch, include_boundary: false)
    refute NP.intersects_circle_circle?(c1, c2_miss)

    c_touch_box = C::Circle.new(6, 2, 2)
    c_overlap_box = C::Circle.new(5, 2, 2)
    c_miss_box = C::Circle.new(7, 2, 2)

    assert NP.intersects_circle_aabb2?(c_overlap_box, a)
    assert NP.intersects_circle_aabb2?(c_touch_box, a)
    refute NP.intersects_circle_aabb2?(c_touch_box, a, include_boundary: false)
    refute NP.intersects_circle_aabb2?(c_miss_box, a)

    # Order-independent generic dispatch
    assert NP.intersects?(c_overlap_box, a)
    assert NP.intersects?(a, c_overlap_box)
    assert_raises(ArgumentError) { NP.intersects?(a, AABB3.new(V3.zero, V3.one)) }
  end

  def test_3d_shape_intersections_and_dispatch
    a = AABB3.new(V3.new(0, 0, 0), V3.new(4, 4, 4))
    b_overlap = AABB3.new(V3.new(2, 2, 2), V3.new(6, 6, 6))
    b_touch = AABB3.new(V3.new(4, 0, 0), V3.new(8, 4, 4))
    b_miss = AABB3.new(V3.new(5, 0, 0), V3.new(9, 4, 4))

    assert NP.intersects_aabb3_aabb3?(a, b_overlap)
    assert NP.intersects_aabb3_aabb3?(a, b_touch)
    refute NP.intersects_aabb3_aabb3?(a, b_touch, include_boundary: false)
    refute NP.intersects_aabb3_aabb3?(a, b_miss)

    s1 = C::Sphere.new(V3.zero, 2)
    s2_overlap = C::Sphere.new(V3.new(3, 0, 0), 2)
    s2_touch = C::Sphere.new(V3.new(4, 0, 0), 2)
    s2_miss = C::Sphere.new(V3.new(5, 0, 0), 2)

    assert NP.intersects_sphere_sphere?(s1, s2_overlap)
    assert NP.intersects_sphere_sphere?(s1, s2_touch)
    refute NP.intersects_sphere_sphere?(s1, s2_touch, include_boundary: false)
    refute NP.intersects_sphere_sphere?(s1, s2_miss)

    s_touch_box = C::Sphere.new(V3.new(6, 2, 2), 2)
    s_overlap_box = C::Sphere.new(V3.new(5, 2, 2), 2)
    s_miss_box = C::Sphere.new(V3.new(7, 2, 2), 2)

    assert NP.intersects_sphere_aabb3?(s_overlap_box, a)
    assert NP.intersects_sphere_aabb3?(s_touch_box, a)
    refute NP.intersects_sphere_aabb3?(s_touch_box, a, include_boundary: false)
    refute NP.intersects_sphere_aabb3?(s_miss_box, a)

    # Order-independent generic dispatch
    assert NP.intersects?(s_overlap_box, a)
    assert NP.intersects?(a, s_overlap_box)
    assert_raises(ArgumentError) { NP.intersects?(s1, C::Circle.new(0, 0, 1)) }
  end

  def test_raycast_2d
    box = AABB2.new(2, -1, 4, 1)
    ray = C::Ray2D.new(V2.new(0, 0), V2.new(1, 0)) # y direction is 0.0

    hit = NP.raycast(ray, box)
    assert_kind_of C::Hit2D, hit
    assert_in_delta 2.0, hit.distance, 1e-6
    assert hit.point.approx_equal?(V2.new(2, 0))
    assert hit.normal.approx_equal?(V2.new(-1, 0))

    assert_nil NP.raycast_aabb2(ray, box, max_distance: 1.5)
    assert_nil NP.raycast_aabb2(C::Ray2D.new(V2.new(0, 5), V2.new(1, 0)), box)
    assert_nil NP.raycast_aabb2(C::Ray2D.new(V2.new(0, 0), V2.new(-1, 0)), box)

    inside_hit = NP.raycast_aabb2(C::Ray2D.new(V2.new(3, 0), V2.new(1, 0)), box)
    assert_in_delta 0.0, inside_hit.distance, 1e-6
    assert inside_hit.point.approx_equal?(V2.new(3, 0))

    circle = C::Circle.new(5, 0, 2)
    c_hit = NP.raycast(ray, circle)
    assert_in_delta 3.0, c_hit.distance, 1e-6
    assert c_hit.point.approx_equal?(V2.new(3, 0))
    assert c_hit.normal.approx_equal?(V2.new(-1, 0))

    assert_nil NP.raycast_circle(ray, circle, max_distance: 2.5)
    assert_nil NP.raycast_circle(C::Ray2D.new(V2.new(0, 3), V2.new(1, 0)), circle)

    c_inside = NP.raycast_circle(C::Ray2D.new(V2.new(5, 0), V2.new(1, 0)), circle)
    assert_in_delta 0.0, c_inside.distance, 1e-6
    assert c_inside.point.approx_equal?(V2.new(5, 0))
  end

  def test_raycast_3d
    box = AABB3.new(V3.new(-1, -1, -5), V3.new(1, 1, -3))
    ray = Ray3D.new(V3.new(0, 0, 0), V3.new(0, 0, -1)) # x and y directions are 0.0

    hit = NP.raycast(ray, box)
    assert_kind_of C::Hit3D, hit
    assert_in_delta 3.0, hit.distance, 1e-6
    assert hit.point.approx_equal?(V3.new(0, 0, -3))
    assert hit.normal.approx_equal?(V3.new(0, 0, 1))

    assert_nil NP.raycast_aabb3(ray, box, max_distance: 2.0)
    assert_nil NP.raycast_aabb3(Ray3D.new(V3.new(5, 0, 0), V3.new(0, 0, -1)), box)
    assert_nil NP.raycast_aabb3(Ray3D.new(V3.new(0, 0, 0), V3.new(0, 0, 1)), box)

    inside_hit = NP.raycast_aabb3(Ray3D.new(V3.new(0, 0, -4), V3.new(0, 0, -1)), box)
    assert_in_delta 0.0, inside_hit.distance, 1e-6
    assert inside_hit.point.approx_equal?(V3.new(0, 0, -4))

    sphere = C::Sphere.new(V3.new(0, 0, -6), 2)
    s_hit = NP.raycast(ray, sphere)
    assert_in_delta 4.0, s_hit.distance, 1e-6
    assert s_hit.point.approx_equal?(V3.new(0, 0, -4))
    assert s_hit.normal.approx_equal?(V3.new(0, 0, 1))

    assert_nil NP.raycast_sphere(ray, sphere, max_distance: 3.5)
    assert_nil NP.raycast_sphere(Ray3D.new(V3.new(0, 4, 0), V3.new(0, 0, -1)), sphere)

    s_inside = NP.raycast_sphere(Ray3D.new(V3.new(0, 0, -6), V3.new(0, 0, -1)), sphere)
    assert_in_delta 0.0, s_inside.distance, 1e-6
    assert s_inside.point.approx_equal?(V3.new(0, 0, -6))

    assert_raises(ArgumentError) { NP.raycast(ray, C::Circle.new(0, 0, 1)) }
  end

  def test_naive_broad_phase_pairs_and_queries
    e1 = Entry.new("b", C::Circle.new(0, 0, 2))
    e2 = Entry.new("a", AABB2.new(1, -1, 4, 1))
    e3 = Entry.new("c", AABB2.new(10, 10, 12, 12))

    bp = C::NaiveBroadPhase.new
    bp.update([e1, e2, e3])

    pairs = bp.candidate_pairs
    assert_equal 1, pairs.length
    assert_equal %w[a b], pairs.first.map(&:id)

    aabb_hits = bp.query_aabb(AABB2.new(0, 0, 1.5, 1.5))
    assert_equal %w[a b], aabb_hits.map(&:id).sort

    ray_hits = bp.query_ray(C::Ray2D.new(V2.new(-5, 0), V2.new(1, 0)))
    assert_equal %w[a b], ray_hits.map(&:id).sort
  end

  def test_trigger_tracker_transitions_and_removal
    tracker = C::TriggerTracker.new
    a = Entry.new("a", C::Circle.new(0, 0, 2))
    b = Entry.new("b", C::Circle.new(3, 0, 2))

    events = tracker.step([a, b])
    assert_equal [[:enter, "a", "b"]], events.map { |e| [e.type, e.a.id, e.b.id] }
    assert_equal [%w[a b]], tracker.active_pairs

    events = tracker.step([a, b])
    assert_equal [[:stay, "a", "b"]], events.map { |e| [e.type, e.a.id, e.b.id] }

    # Separate entities
    b_far = Entry.new("b", C::Circle.new(10, 0, 2))
    events = tracker.step([a, b_far])
    assert_equal [[:exit, "a", "b"]], events.map { |e| [e.type, e.a.id, e.b.id] }
    assert_empty tracker.active_pairs

    # Re-enter then delete entity b: must emit :exit with no orphan pairs left
    tracker.step([a, b])
    assert_equal [%w[a b]], tracker.active_pairs

    events = tracker.step([a])
    assert_equal [[:exit, "a", "b"]], events.map { |e| [e.type, e.a.id, e.b.id] }
    assert_empty tracker.active_pairs

    tracker.step([a, b])
    tracker.clear
    assert_empty tracker.active_pairs
  end

  def test_physics_backend_skeleton_contract
    backend = C::PhysicsBackend.new

    assert_raises(NotImplementedError) { backend.create_body({}) }
    assert_raises(NotImplementedError) { backend.destroy_body(1) }
    assert_raises(NotImplementedError) { backend.step(1.0 / 60.0) }
    assert_raises(NotImplementedError) { backend.set_transform(1, nil) }
    assert_raises(NotImplementedError) { backend.get_transform(1) }
    assert_raises(NotImplementedError) { backend.query(nil) }
    assert_raises(NotImplementedError) { backend.contacts }
  end

  def test_entity_id_direct_use_in_broad_phase_and_trigger_tracker
    id_a = Hayabusa::Entity::EntityId.new(0, 1)
    id_b = Hayabusa::Entity::EntityId.new(1, 0)
    entry_a = Entry.new(id_a, C::Circle.new(0, 0, 2))
    entry_b = Entry.new(id_b, C::Circle.new(1, 0, 2))

    bp = C::NaiveBroadPhase.new
    bp.update([entry_b, entry_a])
    assert_equal [[id_a, id_b]], bp.candidate_pairs.map { |pair| pair.map(&:id) }

    tracker = C::TriggerTracker.new
    events = tracker.step([entry_b, entry_a])
    assert_equal [[:enter, id_a, id_b]], events.map { |e| [e.type, e.a.id, e.b.id] }
    assert_equal [[id_a, id_b]], tracker.active_pairs

    incomparable = Entry.new("str_id", C::Circle.new(0, 0, 2))
    assert_raises(ArgumentError) { tracker.step([entry_a, incomparable]) }
  end

  def test_raycast_negative_max_distance_returns_nil
    ray2 = C::Ray2D.new(V2.new(0, 0), V2.new(1, 0))
    ray3 = Ray3D.new(V3.new(0, 0, 0), V3.new(0, 0, -1))

    assert_nil NP.raycast_aabb2(ray2, AABB2.new(-1, -1, 1, 1), max_distance: -0.1)
    assert_nil NP.raycast_circle(ray2, C::Circle.new(0, 0, 2), max_distance: -0.1)
    assert_nil NP.raycast_aabb3(ray3, AABB3.new(V3.new(-1, -1, -1), V3.new(1, 1, 1)), max_distance: -0.1)
    assert_nil NP.raycast_sphere(ray3, C::Sphere.new(V3.zero, 2), max_distance: -0.1)
  end
end
