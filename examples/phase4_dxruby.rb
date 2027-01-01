# frozen_string_literal: true

require "dxruby"

Window.caption = "Hayabusa DXRuby"
frame_limit = Integer(ARGV.fetch(0, "1200"))
raise ArgumentError, "frame count must be positive" unless frame_limit.positive?
image = Image.new(64, 64, C_BLUE)
image.box_fill(8, 8, 55, 55, C_WHITE)
player = Sprite.new(0, 64, image)
target = Sprite.new(125, 64, image)
target.z = 1
frame = 0
Window.loop do
  frame += 1
  image[frame % 64, 32] = C_RED
  player.x += 1 + Input.x * 3
  player.y += Input.y * 3
  target.angle = frame
  target.alpha = player === target ? 128 : 255
  Window.draw_box_fill(0, 0, Window.width - 1, Window.height - 1, [18, 25, 40], -1)
  Sprite.draw([player, target])
  Window.draw_box(0, 0, Window.width - 1, Window.height - 1, C_WHITE)
  Window.draw_line(0, 160, Window.width - 1, 160, C_CYAN)
  Window.draw_circle(Input.mouse_x, Input.mouse_y, 12, C_WHITE, 2)
  Window.draw_circle_fill(Input.mouse_x, Input.mouse_y, 6, C_RED, 2) if Input.mouse_down?(M_LBUTTON)
  Window.draw_pixel(Input.mouse_x, Input.mouse_y, C_YELLOW, 2)
  if frame == frame_limit
    image.delayed_dispose
    Window.close
  end
end
raise "Incomplete demo" unless frame == frame_limit && image.disposed? && Window.closed? && !Window.created?
puts "Frames: #{frame}, Disposed: #{image.disposed?}"
