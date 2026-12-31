# frozen_string_literal: true

require "dxruby"

Window.caption = "Hayabusa DXRuby"
image = Image.new(64, 64, C_BLUE)
image.box_fill(8, 8, 55, 55, C_WHITE)
frame = 0
Window.loop do
  frame += 1
  image[frame % 64, 32] = C_RED
  Window.draw(frame, 64, image)
  Window.draw_rot(240, 64, image, frame, nil, nil, 1)
  if frame == 120
    image.delayed_dispose
    Window.close
  end
end
raise "Incomplete demo" unless frame == 120 && image.disposed? && Window.closed? && !Window.created?
puts "Frames: #{frame}, Disposed: #{image.disposed?}"
