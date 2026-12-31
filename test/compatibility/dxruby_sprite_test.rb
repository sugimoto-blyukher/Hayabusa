# frozen_string_literal: true

require "minitest/autorun"
require_relative "../../lib/dxruby"

class DXRubySpriteTest < Minitest::Test
  def test_nested_update_draw_and_clean_ignore_vanished_objects
    sprite_class = Class.new(Sprite) do
      attr_reader :updates, :draws

      def initialize
        super
        @updates = 0
        @draws = 0
      end

      def update
        @updates += 1
      end

      def draw
        @draws += 1
      end
    end
    active = sprite_class.new
    gone = sprite_class.new
    gone.vanish
    items = [active, [gone, nil]]
    Sprite.update(items)
    Sprite.draw(items)
    Sprite.clean(items)
    assert_equal [1, 1], [active.updates, active.draws]
    assert_equal [0, 0], [gone.updates, gone.draws]
    assert_equal [active, []], items
  end

  def test_collision_shapes_and_callbacks
    sprite_class = Class.new(Sprite) do
      attr_reader :hits
      def initialize(*args)
        super
        @hits = []
      end
      def hit(other)
        @hits << other
      end
      def shot(other)
        @hits << other
        :discard
      end
    end
    a = sprite_class.new(0, 0)
    b = sprite_class.new(1, 1)
    c = sprite_class.new(1, 1)
    a.collision = [[0, 0, 2, 2], [10, 10]]
    b.collision = [0, 0, 1]
    c.collision = [0, 0]
    assert a === [b, c]
    assert_equal [b, c], a.check([b, c])
    assert Sprite.check([a], [b, c])
    assert_equal [b], a.hits
    assert_equal [a], b.hits
    assert_empty c.hits
    b.collision_enable = false
    assert_equal [c], a.check([b, c])
    a.angle = 45
    assert a === c
    a.collision_sync = false
    assert a === c
  end

  def test_rotated_rectangle_and_offset_sync_share_the_drawing_origin
    sprite = Sprite.new(10, 20, Image.new(9, 3))
    sprite.offset_sync = true
    sprite.angle = 90
    point = Sprite.new(10, 24)
    point.collision = [0, 0]
    assert sprite === point
    sprite.collision_sync = false
    refute sprite === point
    sprite.collision_sync = true
    sprite.scale_x = 0.5
    refute sprite === point
  end

  def test_triangle_boundaries_and_circle_contact
    triangle = Sprite.new
    triangle.collision = [0, 0, 10, 0, 0, 10]
    circle = Sprite.new(8, 8)
    circle.collision = [0, 0, 1]
    refute triangle === circle
    circle.x = 5
    circle.y = 5
    assert circle === triangle
    circle.x = 11
    circle.y = 0
    assert triangle === circle
    circle.x = 12
    refute triangle === circle
  end

  def test_collapsed_rotated_shapes_do_not_hit_distant_sprites
    point = Sprite.new(10, 10, Image.new(1, 1))
    point.angle = 45
    distant = Sprite.new(200, 200, Image.new(1, 1))
    refute point === distant
    point.collision = [0, 0, 0, 4]
    distant.x = -90
    distant.y = 110
    refute point === distant
    point.collision = [0, 0, 0, 0, 0, 0]
    refute point === distant
  end

  def test_subclass_instance_variables_and_copies_are_independent
    player = Class.new(Sprite) do
      def initialize
        super(15, 25)
        @x = @visible = @vanished = :custom
      end
    end.new
    assert_equal 15, player.x
    assert player.visible
    refute player.vanished?
    copy = player.dup
    copy.x = 8
    copy.vanish
    assert_equal 15, player.x
    refute player.vanished?
  end

  def test_same_group_calls_hit_in_both_directions_once
    a, b = [Sprite.new, Sprite.new]
    calls = []
    [a, b].each do |sprite|
      sprite.collision = [0, 0]
      sprite.define_singleton_method(:hit) { |other| calls << [self, other] }
    end
    group = [a, b]
    assert Sprite.check(group, group)
    assert_equal [[a, b], [b, a]], calls
    b.vanish
    refute Sprite.check(group, group)
  end

  def test_draw_passes_position_and_parameters_to_window
    image = Image.new(4, 6)
    sprite = Sprite.new(10, 20, image)
    sprite.angle = 90
    sprite.offset_sync = true
    calls = []
    original = Window.method(:draw_ex)
    Window.define_singleton_method(:draw_ex) { |*args| calls << args }
    sprite.draw
    assert_equal [8, 17, image], calls.first.take(3)
    assert_equal 90, calls.first.last[:angle]
    sprite.visible = false
    sprite.draw
    assert_equal 1, calls.size
  ensure
    Window.define_singleton_method(:draw_ex, original) if original
  end
end
