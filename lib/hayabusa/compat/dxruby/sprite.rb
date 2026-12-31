# frozen_string_literal: true

require_relative "sprite_collision"

class Sprite
  include Hayabusa::Compat::SpriteCollision

  # DXRuby reserves ordinary instance variables for user-defined Sprite subclasses.
  State = Struct.new(:x, :y, :z, :angle, :scale_x, :scale_y, :center_x, :center_y,
                     :alpha, :blend, :shader, :target, :visible, :offset_sync,
                     :collision, :collision_enable, :collision_sync, :image, :vanished)
  private_constant :State

  State.members.each do |name|
    next if name == :vanished

    define_method(name) { @dxruby_state[name] }
    define_method("#{name}=") { |value| @dxruby_state[name] = value } unless name == :image
  end

  def initialize(x = 0, y = 0, image = nil)
    @dxruby_state = State.new
    @dxruby_state.x, @dxruby_state.y, @dxruby_state.z = x, y, 0
    @dxruby_state.visible = true
    @dxruby_state.offset_sync = @dxruby_state.vanished = false
    @dxruby_state.collision_enable = @dxruby_state.collision_sync = true
    self.image = image
  end

  def initialize_copy(other)
    super
    @dxruby_state = @dxruby_state.dup
  end

  def image=(image)
    @dxruby_state.center_x = image ? image.width / 2 : nil
    @dxruby_state.center_y = image ? image.height / 2 : nil
    @dxruby_state.image = image
    image
  end

  def self.update(items)
    items.each do |item|
      if item.is_a?(Array)
        update(item)
      elsif item.respond_to?(:update) && !(item.respond_to?(:vanished?) && item.vanished?)
        item.update
      end
    end
  end

  def self.draw(items)
    items.each do |item|
      if item.is_a?(Array)
        draw(item)
      elsif item.respond_to?(:draw) && !(item.respond_to?(:vanished?) && item.vanished?)
        item.draw
      end
    end
  end

  def self.clean(items)
    items.each { |item| clean(item) if item.is_a?(Array) }
    items.delete_if { |item| item.nil? || (item.respond_to?(:vanished?) && item.vanished?) }
  end

  def self.check(first, second, shot = :shot, hit = :hit)
    same = first.equal?(second)
    left = Array(first).flatten.select { |item| item.is_a?(Sprite) }
    right = same ? left : Array(second).flatten.select { |item| item.is_a?(Sprite) }
    discarded = {}
    collided = false
    left.each_with_index do |a, i|
      right.each_with_index do |b, j|
        next if same && j <= i
        next if discarded[a.object_id] || discarded[b.object_id]
        next unless a.__send__(:collides_with?, b)

        collided = true
        first_callback = same ? hit : shot
        discarded[a.object_id] = true if first_callback && a.public_send(first_callback, b) == :discard
        discarded[b.object_id] = true if hit && b.public_send(hit, a) == :discard
      end
    end
    collided
  end

  def check(others)
    Array(others).flatten.select { |other| other.is_a?(Sprite) && collides_with?(other) }
  end

  def ===(others)
    Array(others).flatten.any? { |other| other.is_a?(Sprite) && collides_with?(other) }
  end

  def draw
    return if vanished? || !visible
    raise ArgumentError, "sprite has no image" unless image
    raise NotImplementedError, "shader drawing is not yet supported" if shader
    raise NotImplementedError, "render targets are not yet supported" if target && target != Window

    Window.draw_ex(origin_x, origin_y, image, param_hash)
  end

  def param_hash
    { z: z, angle: angle, scale_x: scale_x, scale_y: scale_y, center_x: center_x,
      center_y: center_y, alpha: alpha, blend: blend }.compact
  end

  def vanish
    @dxruby_state.vanished = true
    nil
  end

  def vanished?
    @dxruby_state.vanished
  end

  private

  def origin_x
    offset_sync ? x - (center_x || 0) : x
  end

  def origin_y
    offset_sync ? y - (center_y || 0) : y
  end
end
