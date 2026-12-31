# frozen_string_literal: true

require "minitest/autorun"
require_relative "../../lib/hayabusa/renderer/camera3d"
require_relative "../../lib/hayabusa/renderer/light"
require_relative "../../lib/hayabusa/renderer/material"
require_relative "../../lib/hayabusa/renderer/mesh_data"
require_relative "../../lib/hayabusa/renderer/sprite"
require_relative "../../lib/hayabusa/renderer/render_queue"

class RendererRenderQueueTest < Minitest::Test
  FakeTexture = Struct.new(:width, :height)

  def test_circle_outline_has_an_open_center_and_closes_the_last_segment
    queue = Hayabusa::Renderer::RenderQueue.new
    queue.submit_circle(0, 0, 4, color: [1, 1, 1, 1], segments: 8, stroke_width: 1)
    batches = queue.build_2d_batches
    vertices = batches[:vertices_bytes].unpack("e*").each_slice(8).to_a
    assert_equal [4, 0], vertices[0].take(2)
    assert_equal [3, 0], vertices[1].take(2)
    assert_equal [14, 0, 1, 14, 1, 15], batches[:indices_bytes].unpack("V*").last(6)
  end

  def test_camera3d_perspective_and_orthographic_vulkan_ndc
    cam = Hayabusa::Renderer::Camera3D.new(
      position: Hayabusa::Math::Vector3.new(0.0, 0.0, 5.0),
      target: Hayabusa::Math::Vector3.zero,
      projection: :perspective
    )
    vp = cam.view_projection
    assert_kind_of Hayabusa::Math::Matrix4, vp
    assert_operator cam.projection_matrix[5], :<, 0.0

    # Orthographic: world +Y must map to Vulkan NDC -1.
    ortho = Hayabusa::Renderer::Camera3D.new(
      position: Hayabusa::Math::Vector3.new(0.0, 0.0, 5.0),
      target: Hayabusa::Math::Vector3.zero,
      projection: :orthographic,
      ortho_size: 4.0,
      aspect: 2.0,
      near: 0.1,
      far: 20.0
    )
    top_ndc = ortho.view_projection.transform_point(Hayabusa::Math::Vector3.new(0.0, 2.0, 0.0))
    bottom_ndc = ortho.view_projection.transform_point(Hayabusa::Math::Vector3.new(0.0, -2.0, 0.0))
    assert_in_delta(-1.0, top_ndc.y, 1e-6)
    assert_in_delta(1.0, bottom_ndc.y, 1e-6)
  end

  def test_lighting_and_scene_ubo_layout
    ambient = Hayabusa::Renderer::AmbientLight.new(color: [0.2, 0.3, 0.4], intensity: 0.5)
    assert_equal [0.1, 0.15, 0.2], ambient.effective_color

    assert_raises(ArgumentError) do
      Hayabusa::Renderer::DirectionalLight.new(direction: Hayabusa::Math::Vector3.zero)
    end

    dir = Hayabusa::Renderer::DirectionalLight.new(
      direction: Hayabusa::Math::Vector3.new(0.0, 3.0, 4.0),
      color: [1.0, 0.8, 0.6],
      intensity: 1.5
    )
    assert_in_delta 1.0, dir.direction.length, 1e-6
    assert_in_delta 0.6, dir.direction.y, 1e-6
    assert_in_delta 0.8, dir.direction.z, 1e-6

    vp = Hayabusa::Math::Matrix4.identity
    ubo = Hayabusa::Renderer::SceneLighting.pack_ubo(vp, directional_light: dir, ambient_light: ambient, lit: true)
    assert_equal 112, ubo.bytesize

    floats = ubo.unpack("e*")
    assert_equal 28, floats.length
    assert_in_delta 1.5, floats[19], 1e-5 # lightDir.w = intensity
    assert_in_delta 1.0, floats[23], 1e-5 # lightColor.a = lit flag
    assert_in_delta 0.1, floats[24], 1e-5 # ambient.r
    assert_in_delta 0.0, floats[27], 1e-5 # ambient.a unused

    unlit_ubo = Hayabusa::Renderer::SceneLighting.pack_ubo(vp, directional_light: dir, ambient_light: ambient, lit: false)
    assert_in_delta 0.0, unlit_ubo.unpack("e*")[23], 1e-5
  end

  def test_material_flags_and_push_constants_layout
    opaque = Hayabusa::Renderer::Material.new(shading: :diffuse, color: [0.5, 0.6, 0.7, 1.0], blend_mode: :opaque)
    refute opaque.transparent?
    assert_equal :opaque, opaque.effective_blend_mode
    assert_equal 1.0, opaque.lit_factor

    semi = Hayabusa::Renderer::Material.new(shading: :unlit, color: [1.0, 1.0, 1.0, 0.5], blend_mode: :opaque)
    assert semi.transparent?
    assert_equal :alpha, semi.effective_blend_mode
    assert_equal 0.0, semi.lit_factor

    additive = Hayabusa::Renderer::Material.new(shading: :unlit, blend_mode: :add)
    assert additive.transparent?
    assert_equal :add, additive.effective_blend_mode

    assert_raises(ArgumentError) do
      Hayabusa::Renderer::Material.new(color: [1.0, 1.0, 1.0])
    end

    bytes = opaque.pack_push_constants(Hayabusa::Math::Matrix4.identity)
    assert_equal 96, bytes.bytesize
    floats = bytes.unpack("e*")
    assert_in_delta 0.5, floats[16], 1e-5
    assert_in_delta 1.0, floats[19], 1e-5
    assert_in_delta 1.0, floats[20], 1e-5 # lit_factor
  end

  def test_mesh_data_cube_and_plane
    cube = Hayabusa::Renderer::MeshData.cube(size: 2.0)
    assert_equal 24, cube.vertex_count
    assert_equal 36, cube.index_count
    assert_equal 12, cube.triangle_count
    assert_equal 24 * 32, cube.pack_vertices.bytesize
    assert_equal 36 * 4, cube.pack_indices.bytesize

    # Check unit normals and CCW outward winding for every face.
    6.times do |face|
      base = face * 4 * 8
      v = cube.vertices
      p0 = Hayabusa::Math::Vector3.new(v[base], v[base + 1], v[base + 2])
      n = Hayabusa::Math::Vector3.new(v[base + 3], v[base + 4], v[base + 5])
      p1 = Hayabusa::Math::Vector3.new(v[base + 8], v[base + 9], v[base + 10])
      p2 = Hayabusa::Math::Vector3.new(v[base + 16], v[base + 17], v[base + 18])

      assert_in_delta 1.0, n.length, 1e-6
      face_normal = (p1 - p0).cross(p2 - p0).normalize
      assert_in_delta 1.0, face_normal.dot(n), 1e-6
    end

    plane = Hayabusa::Renderer::MeshData.plane(width: 4.0, depth: 2.0)
    assert_equal 4, plane.vertex_count
    assert_equal 6, plane.index_count
    assert_equal [0.0, 1.0, 0.0], plane.vertices[3, 3]

    assert_raises(ArgumentError) { Hayabusa::Renderer::MeshData.new(vertices: [0.0, 1.0], indices: []) }
    assert_raises(ArgumentError) { Hayabusa::Renderer::MeshData.new(vertices: Array.new(8, 0.0), indices: [1]) }
  end

  def test_sprite_pivot_rotation_scale_and_offset
    tex = FakeTexture.new(20, 10)
    sprite = Hayabusa::Renderer::Sprite.new(
      texture: tex,
      x: 100.0,
      y: 50.0,
      scale_x: 2.0,
      scale_y: 1.0,
      rotation: Math::PI * 0.5
    )
    assert_equal 20.0, sprite.width
    assert_equal 10.0, sprite.height
    assert_equal 10.0, sprite.center_x
    assert_equal 5.0, sprite.center_y

    # Local TL before rotation: (-20, -5). After +90deg: (+5, -20). With offset (10, 5): (95, 25).
    q = sprite.quad_positions(ox: 10.0, oy: 5.0)
    assert_equal 8, q.length
    assert_in_delta 95.0, q[0], 1e-6
    assert_in_delta 25.0, q[1], 1e-6
    # Local BR before rotation: (+20, +5). After +90deg: (-5, +20). With offset (10, 5): (85, 65).
    assert_in_delta 85.0, q[4], 1e-6
    assert_in_delta 65.0, q[5], 1e-6

    assert_raises(ArgumentError) do
      Hayabusa::Renderer::Sprite.new(blend_mode: :invalid)
    end
  end

  def test_render_queue_3d_separation_and_back_to_front_sort
    queue = Hayabusa::Renderer::RenderQueue.new
    assert queue.empty?

    mesh = Hayabusa::Renderer::MeshData.plane
    opaque_mat = Hayabusa::Renderer::Material.new(shading: :diffuse, blend_mode: :opaque)
    alpha_mat = Hayabusa::Renderer::Material.new(shading: :diffuse, blend_mode: :alpha)

    near_t = Hayabusa::Math::Transform.new(position: Hayabusa::Math::Vector3.new(0, 0, 2))
    mid_t = Hayabusa::Math::Matrix4.translation(0, 0, 0)
    far_t = Hayabusa::Math::Matrix4.translation(0, 0, -5)

    queue.submit_mesh(mesh: mesh, transform: mid_t, material: opaque_mat)
    queue.submit_mesh(mesh: mesh, transform: near_t, material: alpha_mat)
    queue.submit_mesh(mesh: mesh, transform: far_t, material: alpha_mat)
    queue.submit_mesh(mesh: mesh, transform: mid_t, material: alpha_mat)

    assert queue.has_3d?
    refute queue.has_2d?

    assert_equal 1, queue.opaque_3d_commands.length

    camera_pos = Hayabusa::Math::Vector3.new(0, 0, 5)
    transparent = queue.transparent_3d_commands(camera_pos)
    assert_equal 3, transparent.length
    assert_in_delta(-5.0, transparent[0].transform[14], 1e-6)
    assert_in_delta(0.0, transparent[1].transform[14], 1e-6)
    assert_in_delta(2.0, transparent[2].transform[14], 1e-6)

    queue.clear
    assert queue.empty?
  end

  def test_render_queue_2d_stable_sort_and_adjacent_batching
    tex_a = FakeTexture.new(8, 8)
    tex_b = FakeTexture.new(8, 8)

    # A, B, A at same z -> 3 batches to preserve draw order.
    q1 = Hayabusa::Renderer::RenderQueue.new
    q1.submit_sprite(Hayabusa::Renderer::Sprite.new(texture: tex_a, z: 0))
    q1.submit_sprite(Hayabusa::Renderer::Sprite.new(texture: tex_b, z: 0))
    q1.submit_sprite(Hayabusa::Renderer::Sprite.new(texture: tex_a, z: 0))
    res1 = q1.build_2d_batches
    assert_equal 3, res1[:batches].length
    assert_equal [tex_a, tex_b, tex_a], res1[:batches].map { |b| b[:texture] }

    # A, A, B -> 2 batches.
    q2 = Hayabusa::Renderer::RenderQueue.new
    q2.submit_sprite(Hayabusa::Renderer::Sprite.new(texture: tex_a, z: 0))
    q2.submit_sprite(Hayabusa::Renderer::Sprite.new(texture: tex_a, z: 0))
    q2.submit_sprite(Hayabusa::Renderer::Sprite.new(texture: tex_b, z: 0))
    res2 = q2.build_2d_batches
    assert_equal 2, res2[:batches].length
    assert_equal 12, res2[:batches][0][:index_count]
    assert_equal 0, res2[:batches][0][:index_offset]
    assert_equal 6, res2[:batches][1][:index_count]
    assert_equal 12, res2[:batches][1][:index_offset]

    # Different blend mode splits batch even with same texture.
    q3 = Hayabusa::Renderer::RenderQueue.new
    q3.submit_sprite(Hayabusa::Renderer::Sprite.new(texture: tex_a, z: 2, blend_mode: :alpha))
    q3.submit_sprite(Hayabusa::Renderer::Sprite.new(texture: tex_a, z: 1, blend_mode: :alpha))
    q3.submit_sprite(Hayabusa::Renderer::Sprite.new(texture: tex_a, z: 2, blend_mode: :add))
    res3 = q3.build_2d_batches
    assert_equal 2, res3[:batches].length
    assert_equal :alpha, res3[:batches][0][:blend_mode]
    assert_equal 12, res3[:batches][0][:index_count]
    assert_equal :add, res3[:batches][1][:blend_mode]
    assert_equal 6, res3[:batches][1][:index_count]
  end

  def test_render_queue_2d_primitives_mixed_z_and_byte_sizes
    queue = Hayabusa::Renderer::RenderQueue.new
    red = [1.0, 0.0, 0.0, 1.0]
    green = [0.0, 1.0, 0.0, 1.0]
    blue = [0.0, 0.0, 1.0, 1.0]

    queue.submit_rect(10, 20, 30, 40, color: red, z: 2.0)
    queue.submit_line(0, 0, 10, 0, color: green, thickness: 2.0, z: 1.0)
    queue.submit_circle(5, 5, 3, color: blue, segments: 12, z: 0.0)
    queue.submit_quad(0, 0, 4, 0, 5, 5, 0, 4, color: red, z: 3.0)

    res = queue.build_2d_batches(ox: 2.0, oy: 3.0)
    assert_equal 1, res[:batches].length

    # circle: 13 verts / 36 indices; line: 4 / 6; rect: 4 / 6; quad: 4 / 6
    expected_verts = 13 + 4 + 4 + 4
    expected_indices = 36 + 6 + 6 + 6
    assert_equal expected_verts * 32, res[:vertices_bytes].bytesize
    assert_equal expected_indices * 4, res[:indices_bytes].bytesize
    assert_equal expected_indices / 3, res[:triangle_count]

    # First vertex is the circle center (5, 5) minus offset (2, 3) => (3, 2).
    first_verts = res[:vertices_bytes].unpack("e2")
    assert_in_delta 3.0, first_verts[0], 1e-5
    assert_in_delta 2.0, first_verts[1], 1e-5
  end

  def test_render_queue_2d_primitive_validation
    queue = Hayabusa::Renderer::RenderQueue.new
    valid_color = [1.0, 1.0, 1.0, 1.0]

    assert_raises(ArgumentError) do
      queue.submit_quad(0, 0, 1, 0, 1, 1, 0, 1, color: valid_color, blend_mode: :invalid)
    end
    assert_raises(ArgumentError) do
      queue.submit_rect(0, 0, 1, 1, color: [1.0, 0.0, 0.0])
    end
    assert_raises(ArgumentError) do
      queue.submit_line(0, 0, 0, 0, color: valid_color, blend_mode: :invalid)
    end
    assert_raises(ArgumentError) do
      queue.submit_circle(0, 0, 0.0, color: valid_color)
    end
    assert_raises(ArgumentError) do
      queue.submit_circle(0, 0, -2.0, color: valid_color)
    end
    assert_raises(ArgumentError) do
      queue.submit_circle(0, 0, 1.0, color: [1.0, 0.0, 0.0])
    end
    assert queue.empty?
  end
end
