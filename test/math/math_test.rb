# frozen_string_literal: true

require "minitest/autorun"
require_relative "../../lib/hayabusa/math"

class HayabusaMathTest < Minitest::Test
  M = Hayabusa::Math
  V2 = M::Vector2
  V3 = M::Vector3
  V4 = M::Vector4
  Q = M::Quaternion
  M4 = M::Matrix4

  def test_utilities
    assert_in_delta ::Math::PI / 2.0, M.deg_to_rad(90.0), M::EPSILON
    assert_in_delta 180.0, M.rad_to_deg(::Math::PI), M::EPSILON
    assert_equal 0.0, M.clamp(-2.0, 0.0, 1.0)
    assert_equal 1.0, M.clamp(5.0, 0.0, 1.0)
    assert_equal 0.5, M.clamp(0.5, 0.0, 1.0)
    assert_in_delta 2.5, M.lerp(1.0, 4.0, 0.5), M::EPSILON
  end

  def test_vector2_operations_and_zero_normalize
    a = V2.new(3.0, 4.0)
    b = V2.new(1.0, 2.0)

    assert a.approx_equal?(V2.new(3.0, 4.0))
    assert (a + b).approx_equal?(V2.new(4.0, 6.0))
    assert (a - b).approx_equal?(V2.new(2.0, 2.0))
    assert (-b).approx_equal?(V2.new(-1.0, -2.0))
    assert (b * 3.0).approx_equal?(V2.new(3.0, 6.0))
    assert (b / 2.0).approx_equal?(V2.new(0.5, 1.0))
    assert_in_delta 11.0, a.dot(b), M::EPSILON
    assert_in_delta 2.0, a.cross(b), M::EPSILON
    assert_in_delta 25.0, a.length_sq, M::EPSILON
    assert_in_delta 5.0, a.length, M::EPSILON
    assert a.normalize.approx_equal?(V2.new(0.6, 0.8))
    assert a.lerp(b, 0.5).approx_equal?(V2.new(2.0, 3.0))

    assert V2.new(0.0, 0.0).normalize.approx_equal?(V2.new(0.0, 0.0))

    v = V2.new(1.0, 2.0)
    assert_same v, v.set!(3.0, 4.0)
    assert_same v, v.add!(V2.new(1.0, -1.0))
    assert_same v, v.sub!(V2.new(1.0, 1.0))
    assert_same v, v.scale!(2.0)
    assert v.approx_equal?(V2.new(6.0, 4.0))
    assert_same v, v.normalize!
    assert_in_delta 1.0, v.length, M::EPSILON
    assert_same v, v.set!(0.0, 0.0).normalize!
    assert_equal [0.0, 0.0], v.to_a
  end

  def test_vector3_operations_constants_and_zero_normalize
    assert V3.zero.approx_equal?(V3.new(0.0, 0.0, 0.0))
    assert V3.one.approx_equal?(V3.new(1.0, 1.0, 1.0))
    assert V3.unit_x.approx_equal?(V3.new(1.0, 0.0, 0.0))
    assert V3.unit_y.approx_equal?(V3.new(0.0, 1.0, 0.0))
    assert V3.unit_z.approx_equal?(V3.new(0.0, 0.0, 1.0))
    assert V3.up.approx_equal?(V3.new(0.0, 1.0, 0.0))
    assert V3.forward.approx_equal?(V3.new(0.0, 0.0, -1.0))

    assert V3.unit_x.cross(V3.unit_y).approx_equal?(V3.unit_z)
    assert_in_delta 5.0, V3.new(0.0, 0.0, 0.0).distance(V3.new(0.0, 3.0, 4.0)), M::EPSILON
    assert V3.zero.normalize.approx_equal?(V3.zero)

    v = V3.new(0.0, 3.0, 4.0)
    assert_same v, v.normalize!
    assert v.approx_equal?(V3.new(0.0, 0.6, 0.8))
    assert_same v, v.set!(1.0, 2.0, 3.0).add!(V3.one).sub!(V3.unit_x).scale!(2.0)
    assert v.approx_equal?(V3.new(2.0, 6.0, 8.0))
    assert_equal [2.0, 6.0, 8.0], v.to_a
  end

  def test_vector4_operations_and_pack_f32
    a = V4.new(1.0, 2.0, 3.0, 4.0)
    b = V4.new(2.0, -1.0, 0.5, 1.0)

    assert (a + b).approx_equal?(V4.new(3.0, 1.0, 3.5, 5.0))
    assert (a - b).approx_equal?(V4.new(-1.0, 3.0, 2.5, 3.0))
    assert (a * 0.5).approx_equal?(V4.new(0.5, 1.0, 1.5, 2.0))
    assert_in_delta 5.5, a.dot(b), M::EPSILON
    assert_in_delta 30.0, a.length_sq, M::EPSILON
    assert_in_delta 1.0, a.normalize.length, M::EPSILON
    assert V4.new(0.0, 0.0, 0.0, 0.0).normalize.approx_equal?(V4.new(0.0, 0.0, 0.0, 0.0))

    packed = a.pack_f32
    assert_equal 16, packed.bytesize
    assert_equal [1.0, 2.0, 3.0, 4.0], packed.unpack("e4")

    assert_same a, a.set!(5.0, 6.0, 7.0, 8.0)
    assert_equal [5.0, 6.0, 7.0, 8.0], a.to_a
  end

  def test_quaternion_rotation_product_inverse_and_mat4_match
    id = Q.identity
    assert id.approx_equal?(Q.new(0.0, 0.0, 0.0, 1.0))
    assert Q.new(0.0, 0.0, 0.0, 0.0).normalize.approx_equal?(id)
    assert_raises(ArgumentError) { Q.from_axis_angle(V3.zero, 1.0) }

    # 90 degrees around +Y rotates +X to -Z in a right-handed frame.
    rot_y_90 = Q.from_axis_angle(V3.up, M.deg_to_rad(90.0))
    assert rot_y_90.rotate_vec3(V3.unit_x).approx_equal?(V3.new(0.0, 0.0, -1.0))

    # Matches Matrix4 conversion for arbitrary euler angles (YXZ order).
    q = Q.from_euler(M.deg_to_rad(25.0), M.deg_to_rad(-40.0), M.deg_to_rad(15.0))
    sample = V3.new(1.5, -2.0, 3.25)
    assert q.rotate_vec3(sample).approx_equal?(q.to_mat4.transform_direction(sample))

    # q * q.inverse == identity.
    assert (q * q.inverse).approx_equal?(id)

    # Slerp midpoint and shortest-path sign flip (-q represents the same rotation as q).
    half = id.slerp(rot_y_90, 0.5)
    expected_half = Q.from_axis_angle(V3.up, M.deg_to_rad(45.0))
    assert half.approx_equal?(expected_half)

    neg_target = Q.new(-rot_y_90.x, -rot_y_90.y, -rot_y_90.z, -rot_y_90.w)
    shortest_mid = id.slerp(neg_target, 0.5)
    assert shortest_mid.rotate_vec3(V3.unit_x).approx_equal?(expected_half.rotate_vec3(V3.unit_x))

    # Near-parallel slerp uses nlerp fallback without NaN.
    near_q = Q.from_axis_angle(V3.up, 1e-5)
    near_mid = id.slerp(near_q, 0.5)
    assert_in_delta 1.0, near_mid.length, M::EPSILON
    assert near_mid.rotate_vec3(V3.unit_x).approx_equal?(V3.unit_x, 1e-4)
  end

  def test_matrix4_identity_trs_transpose_inverse_and_singular
    id = M4.identity
    assert id.approx_equal?(id.transpose)
    assert id.approx_equal?(id.inverse)

    pos = V3.new(10.0, -3.0, 5.0)
    rot = Q.from_axis_angle(V3.up, M.deg_to_rad(90.0))
    scale = V3.new(2.0, 3.0, 4.0)
    trs = M4.from_trs(pos, rot, scale)

    assert trs.transform_point(V3.zero).approx_equal?(pos)
    assert trs.transform_point(V3.unit_x).approx_equal?(V3.new(10.0, -3.0, 3.0))
    assert trs.transform_direction(V3.unit_x).approx_equal?(V3.new(0.0, 0.0, -2.0))

    assert (trs * trs.inverse).approx_equal?(id, 1e-5)
    assert (trs.inverse * trs).approx_equal?(id, 1e-5)

    packed = trs.pack_f32
    assert_equal 64, packed.bytesize
    unpacked = packed.unpack("e16")
    16.times { |i| assert_in_delta trs.m[i], unpacked[i], 1e-5 }

    singular = M4.new([
      1.0, 0.0, 0.0, 0.0,
      0.0, 0.0, 0.0, 0.0,
      0.0, 0.0, 1.0, 0.0,
      0.0, 0.0, 0.0, 1.0
    ])
    assert_in_delta 0.0, singular.determinant, M::EPSILON
    assert_raises(ZeroDivisionError) { singular.inverse }
  end

  def test_matrix4_look_at_and_degenerate_rejection
    view = M4.look_at(V3.new(0.0, 0.0, 5.0), V3.zero, V3.up)
    assert view.transform_point(V3.zero).approx_equal?(V3.new(0.0, 0.0, -5.0))
    assert view.transform_point(V3.new(0.0, 0.0, 5.0)).approx_equal?(V3.zero)
    assert view.transform_direction(V3.up).approx_equal?(V3.up)

    assert_raises(ArgumentError) { M4.look_at(V3.zero, V3.zero) }
    assert_raises(ArgumentError) { M4.look_at(V3.zero, V3.up, V3.up) }
  end

  def test_perspective_vulkan_clip_space
    near = 0.1
    far = 100.0
    proj = M4.perspective_vulkan(M.deg_to_rad(60.0), 16.0 / 9.0, near, far)

    assert_operator proj[5], :<, 0.0

    ndc_near = proj.transform_point(V3.new(0.0, 0.0, -near))
    ndc_far = proj.transform_point(V3.new(0.0, 0.0, -far))
    assert_in_delta 0.0, ndc_near.z, M::EPSILON
    assert_in_delta 1.0, ndc_far.z, M::EPSILON

    # Positive +Y in view space maps to negative NDC Y (top edge in Vulkan).
    ndc_top = proj.transform_point(V3.new(0.0, 1.0, -2.0))
    assert_operator ndc_top.y, :<, 0.0

    assert_raises(ArgumentError) { M4.perspective_vulkan(0.0, 1.0, 0.1, 10.0) }
    assert_raises(ArgumentError) { M4.perspective_vulkan(1.0, 0.0, 0.1, 10.0) }
    assert_raises(ArgumentError) { M4.perspective_vulkan(1.0, 1.0, 0.0, 10.0) }
    assert_raises(ArgumentError) { M4.perspective_vulkan(1.0, 1.0, 10.0, 10.0) }
  end

  def test_orthographic_vulkan_2d_clip_space
    ortho = M4.orthographic_vulkan(0.0, 800.0, 0.0, 600.0)

    top_left = ortho.transform_point(V3.new(0.0, 0.0, 0.0))
    bottom_right = ortho.transform_point(V3.new(800.0, 600.0, 0.0))
    center = ortho.transform_point(V3.new(400.0, 300.0, 0.0))

    assert_in_delta(-1.0, top_left.x, M::EPSILON)
    assert_in_delta(-1.0, top_left.y, M::EPSILON)
    assert_in_delta 1.0, bottom_right.x, M::EPSILON
    assert_in_delta 1.0, bottom_right.y, M::EPSILON
    assert_in_delta 0.0, center.x, M::EPSILON
    assert_in_delta 0.0, center.y, M::EPSILON
    assert_in_delta 0.0, ortho.transform_point(V3.new(0.0, 0.0, 1.0)).z, M::EPSILON
    assert_in_delta 1.0, ortho.transform_point(V3.new(0.0, 0.0, -1.0)).z, M::EPSILON

    assert_raises(ArgumentError) { M4.orthographic_vulkan(10.0, 10.0, 0.0, 10.0) }
    assert_raises(ArgumentError) { M4.orthographic_vulkan(0.0, 10.0, 5.0, 5.0) }
    assert_raises(ArgumentError) { M4.orthographic_vulkan(0.0, 10.0, 0.0, 10.0, 1.0, 1.0) }
  end

  def test_transform_aabb_and_ray
    transform = M::Transform.new(
      position: V3.new(1.0, 2.0, 3.0),
      rotation: Q.identity,
      scale: V3.new(2.0, 2.0, 2.0)
    )
    assert transform.to_mat4.transform_point(V3.unit_x).approx_equal?(V3.new(3.0, 2.0, 3.0))

    box2 = M::AABB2.new(10.0, 20.0, 50.0, 80.0)
    assert_in_delta 40.0, box2.width, M::EPSILON
    assert_in_delta 60.0, box2.height, M::EPSILON
    assert box2.center.approx_equal?(V2.new(30.0, 50.0))
    assert box2.contains_point?(30.0, 50.0)
    assert box2.contains_point?(V2.new(10.0, 20.0))
    refute box2.contains_point?(5.0, 50.0)

    box3 = M::AABB3.new(V3.new(-1.0, -2.0, -3.0), V3.new(1.0, 2.0, 3.0))
    assert box3.size.approx_equal?(V3.new(2.0, 4.0, 6.0))
    assert box3.center.approx_equal?(V3.zero)
    assert box3.contains_point?(V3.zero)
    refute box3.contains_point?(V3.new(2.0, 0.0, 0.0))

    ray = M::Ray.new(V3.new(0.0, 1.0, 0.0), V3.new(0.0, 0.0, -5.0))
    assert ray.direction.approx_equal?(V3.forward)
    assert ray.point_at(3.0).approx_equal?(V3.new(0.0, 1.0, -3.0))
    assert_raises(ArgumentError) { M::Ray.new(V3.zero, V3.zero) }
  end
end
