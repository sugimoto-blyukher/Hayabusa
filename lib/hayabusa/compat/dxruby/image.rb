# frozen_string_literal: true

require_relative "../../assets"

C_BLACK = [255, 0, 0, 0].freeze
C_RED = [255, 255, 0, 0].freeze
C_GREEN = [255, 0, 255, 0].freeze
C_BLUE = [255, 0, 0, 255].freeze
C_YELLOW = [255, 255, 255, 0].freeze
C_CYAN = [255, 0, 255, 255].freeze
C_MAGENTA = [255, 255, 0, 255].freeze
C_WHITE = [255, 255, 255, 255].freeze
C_DEFAULT = [0, 0, 0, 0].freeze

class Image
  def initialize(width, height, color = C_DEFAULT)
    unless width.is_a?(Integer) && height.is_a?(Integer) && width.positive? && height.positive?
      raise ArgumentError, "invalid image dimensions"
    end

    initialize_rgba(width, height, color_bytes(color) * (width * height))
  end

  def self.load(path, x = nil, y = nil, width = nil, height = nil)
    decoded = Hayabusa::Assets::PngDecoder.decode(path)
    image = from_rgba(decoded)
    return image if [x, y, width, height].all?(&:nil?)

    x ||= 0
    y ||= 0
    image.slice(x, y, width || image.width - x, height || image.height - y)
  end

  def self.load_from_file_in_memory(data)
    from_rgba(Hayabusa::Assets::PngDecoder.decode_bytes(data))
  end

  def self.create_from_array(width, height, colors)
    raise ArgumentError, "incorrect color array length" unless colors.length == width * height * 4

    image = new(width, height)
    colors.each_slice(4).with_index do |color, index|
      image[index % width, index / width] = color
    end
    image
  end

  def self.from_rgba(decoded)
    allocate.tap { |image| image.send(:initialize_rgba, decoded.width, decoded.height, decoded.pixels.dup) }
  end
  private_class_method :from_rgba

  def width
    ensure_alive!
    @width
  end

  def height
    ensure_alive!
    @height
  end

  def [](x, y)
    offset = pixel_offset(x, y)
    rgba = @pixels.byteslice(offset, 4).bytes
    [rgba[3], rgba[0], rgba[1], rgba[2]]
  end

  def []=(x, y, color)
    @pixels[pixel_offset(x, y), 4] = color_bytes(color)
    @revision += 1
  end

  def compare(x, y, color)
    pixel = self[x, y]
    color.length == 3 ? pixel.drop(1) == color : pixel == color
  end

  def fill(color)
    ensure_alive!
    @pixels = color_bytes(color) * (@width * @height)
    @revision += 1
    self
  end

  def clear
    fill(C_DEFAULT)
  end

  def change_hls(hue, luminance, saturation)
    ensure_alive!
    unless [hue, luminance, saturation].all?(Integer)
      raise ArgumentError, "HLS adjustments must be integers"
    end

    result = dup
    pixels = result.pixel_data
    0.step(pixels.bytesize - 4, 4) do |offset|
      rgb = pixels.byteslice(offset, 3).bytes
      pixels[offset, 3] = adjusted_rgb(rgb, hue, luminance, saturation)
    end
    result
  end

  def flush(color)
    ensure_alive!
    rgba = color_bytes(color)
    result = dup
    result_pixels = result.pixel_data
    0.step(@pixels.bytesize - 4, 4) do |offset|
      alpha = @pixels.getbyte(offset + 3)
      next if alpha.zero?

      result_pixels[offset, 4] = rgba
      result_pixels.setbyte(offset + 3, alpha) if color.length == 3
    end
    result
  end

  def copy_rect(x, y, image, x1 = 0, y1 = 0, width = image.width, height = image.height)
    transfer_rect(x, y, image, x1, y1, width, height) do |source, src, dst, count|
      @pixels[dst, count] = source.byteslice(src, count)
    end
  end

  def draw(x, y, image, x1 = 0, y1 = 0, width = image.width, height = image.height)
    transfer_rect(x, y, image, x1, y1, width, height) do |source, src, dst, count|
      (count / 4).times do
        blend_pixel(source, src, dst)
        src += 4
        dst += 4
      end
    end
  end

  def save(path, format = nil)
    ensure_alive!
    unless format.nil?
      raise ArgumentError, "unsupported image format"
    end
    unless File.extname(path).empty? || File.extname(path).casecmp?(".png")
      raise ArgumentError, "unsupported image format"
    end

    File.binwrite(path, Hayabusa::Assets::PngDecoder.encode_rgba(@width, @height, @pixels))
    nil
  end

  def self.load_tiles(path, xcount, ycount, share_switch = true)
    sheet = load(path)
    tiles = sheet.slice_tiles(xcount, ycount)
    return tiles unless share_switch

    tiles.each_with_index do |tile, index|
      x = index % xcount * tile.width
      y = index / xcount * tile.height
      tile.__send__(:share_texture, sheet, x, y)
    end
    tiles
  end

  def slice(x, y, width, height)
    ensure_alive!
    unless [x, y, width, height].all?(Integer) && x >= 0 && y >= 0 && width.positive? && height.positive? &&
           x + width <= @width && y + height <= @height
      raise ArgumentError, "slice outside image"
    end

    pixels = String.new(capacity: width * height * 4, encoding: Encoding::BINARY)
    height.times do |row|
      pixels << @pixels.byteslice(pixel_offset(x, y + row), width * 4)
    end
    Image.allocate.tap { |image| image.send(:initialize_rgba, width, height, pixels) }
  end

  def slice_tiles(xcount, ycount)
    unless [xcount, ycount].all?(Integer) && xcount.positive? && ycount.positive?
      raise ArgumentError, "invalid tile counts"
    end

    tile_width = width / xcount
    tile_height = height / ycount
    raise ArgumentError, "too many tiles" if tile_width.zero? || tile_height.zero?

    Array.new(xcount * ycount) do |index|
      slice(index % xcount * tile_width, index / xcount * tile_height, tile_width, tile_height)
    end
  end

  def set_color_key(color)
    ensure_alive!
    rgb = color_bytes(color).byteslice(0, 3)
    0.step(@pixels.bytesize - 4, 4) do |offset|
      @pixels.setbyte(offset + 3, 0) if @pixels.byteslice(offset, 3) == rgb
    end
    @revision += 1
    self
  end

  def box_fill(x1, y1, x2, y2, color)
    ensure_alive!
    left, right = [x1, x2].minmax
    top, bottom = [y1, y2].minmax
    left = [left, 0].max
    right = [right, @width - 1].min
    return self if left > right

    row = color_bytes(color) * (right - left + 1)
    [top, 0].max.upto([bottom, @height - 1].min) do |y|
      @pixels[pixel_offset(left, y), row.bytesize] = row
    end
    @revision += 1
    self
  end

  def line(x1, y1, x2, y2, color)
    ensure_alive!
    raise ArgumentError, "expected integer coordinates" unless [x1, y1, x2, y2].all?(Integer)
    bytes = color_bytes(color)
    raise FrozenError, "can't modify frozen Image" if frozen?

    dx = (x2 - x1).abs
    dy = (y2 - y1).abs
    if dx >= dy
      raster_line(x1, y1, x2, y2, @width) do |x, y|
        @pixels[(y * @width + x) * 4, 4] = bytes if y.between?(0, @height - 1)
      end
    else
      raster_line(y1, x1, y2, x2, @height) do |y, x|
        @pixels[(y * @width + x) * 4, 4] = bytes if x.between?(0, @width - 1)
      end
    end
    @revision += 1
    self
  end

  def box(x1, y1, x2, y2, color)
    line(x1, y1, x2, y1, color)
    line(x2, y1, x2, y2, color)
    line(x2, y2, x1, y2, color)
    line(x1, y2, x1, y1, color)
    self
  end

  def circle(x, y, radius, color)
    raster_circle(x, y, radius, color, false)
  end

  def circle_fill(x, y, radius, color)
    raster_circle(x, y, radius, color, true)
  end

  def triangle(x1, y1, x2, y2, x3, y3, color)
    line(x1, y1, x2, y2, color)
    line(x2, y2, x3, y3, color)
    line(x3, y3, x1, y1, color)
    self
  end

  def triangle_fill(x1, y1, x2, y2, x3, y3, color)
    ensure_alive!
    raise ArgumentError, "expected integer coordinates" unless [x1, y1, x2, y2, x3, y3].all?(Integer)
    bytes = color_bytes(color)
    raise FrozenError, "can't modify frozen Image" if frozen?

    area = (x2 - x1) * (y3 - y1) - (y2 - y1) * (x3 - x1)
    return triangle(x1, y1, x2, y2, x3, y3, color) if area.zero?

    sides = [[x1, y1, x2, y2], [x2, y2, x3, y3], [x3, y3, x1, y1]]
    [[y1, y2, y3].min, 0].max.upto([[y1, y2, y3].max, @height - 1].min) do |y|
      [[x1, x2, x3].min, 0].max.upto([[x1, x2, x3].max, @width - 1].min) do |x|
        inside = sides.all? do |ax, ay, bx, by|
          edge = (bx - ax) * (y - ay) - (by - ay) * (x - ax)
          area.positive? ? edge >= 0 : edge <= 0
        end

        @pixels[(y * @width + x) * 4, 4] = bytes if inside
      end
    end
    @revision += 1
    self
  end

  def delayed_dispose
    ensure_alive!
    Window.__send__(:schedule_disposal, self)
  end

  def initialize_copy(other)
    super
    other.width
    @pixels = @pixels.dup
    @sheet = @tile_uv = nil
  end

  def freeze
    @pixels.freeze
    super
  end

  def dispose
    @pixels = nil
    @sheet = @tile_uv = nil
    nil
  end

  def disposed?
    @pixels.nil?
  end

  protected

  def pixel_data
    ensure_alive!
    @pixels
  end

  private

  def adjusted_rgb(rgb, hue, luminance, saturation)
    red, green, blue = rgb.map { |value| value / 255.0 }
    low, high = [red, green, blue].minmax
    chroma = high - low
    light = (high + low) / 2
    if chroma.zero?
      sector = sat = 0.0
    else
      sat = chroma / (1 - (2 * light - 1).abs)
      sector = case high
               when red then (green - blue) / chroma
               when green then 2 + (blue - red) / chroma
               else 4 + (red - green) / chroma
               end
    end
    sector = (sector + (hue % 360) / 60.0) % 6
    light = (light + luminance / 100.0).clamp(0.0, 1.0)
    sat = (sat + saturation / 100.0).clamp(0.0, 1.0)
    chroma = (1 - (2 * light - 1).abs) * sat
    middle = chroma * (1 - (sector % 2 - 1).abs)
    channels = case sector.floor
               when 0 then [chroma, middle, 0]
               when 1 then [middle, chroma, 0]
               when 2 then [0, chroma, middle]
               when 3 then [0, middle, chroma]
               when 4 then [middle, 0, chroma]
               else [chroma, 0, middle]
               end
    base = light - chroma / 2
    channels.map { |value| ((value + base) * 255).round }.pack("C3")
  end

  def share_texture(sheet, x, y)
    @sheet = sheet
    @tile_uv = [x.fdiv(sheet.width), y.fdiv(sheet.height),
                (x + @width).fdiv(sheet.width), (y + @height).fdiv(sheet.height)].freeze
  end

  def texture_region
    ensure_alive!
    # A modified tile needs its own texture, leaving the other tiles intact.
    return [@sheet, @tile_uv] if @sheet && @revision.zero?

    [self, nil]
  end

  def raster_line(a, b, c, d, limit)
    length = (c - a).abs
    direction = c < a ? -1 : 1
    first, last = [a, c].minmax
    [first, 0].max.upto([last, limit - 1].min) do |coordinate|
      distance = (coordinate - a) * direction
      offset = length.zero? ? 0 : (distance * (d - b).abs + (length - 1) / 2) / length
      yield coordinate, b + (d < b ? -offset : offset)
    end
  end

  def raster_circle(x, y, radius, color, filled)
    ensure_alive!
    raise ArgumentError, "expected integer coordinates" unless x.is_a?(Integer) && y.is_a?(Integer)
    raise ArgumentError, "invalid radius" unless radius.is_a?(Integer) && radius >= 0

    bytes = color_bytes(color)
    outer = radius * radius + radius
    inner = radius * radius - radius
    [y - radius, 0].max.upto([y + radius, @height - 1].min) do |row|
      dy = (row - y)**2
      extent = Integer.sqrt(outer - dy)
      left = [x - extent, 0].max
      right = [x + extent, @width - 1].min
      left.upto(right) do |column|
        next if !filled && (column - x)**2 + dy < inner

        @pixels[(row * @width + column) * 4, 4] = bytes
      end
    end
    @revision += 1
    self
  end

  def transfer_rect(x, y, image, x1, y1, width, height)
    ensure_alive!
    raise ArgumentError, "cannot copy an image onto itself" if image.equal?(self)
    raise FrozenError, "can't modify frozen Image" if frozen?

    source = image.pixel_data
    source_width = image.width
    left = [0, -x, -x1].max
    top = [0, -y, -y1].max
    right = [width, @width - x, source_width - x1].min
    bottom = [height, @height - y, image.height - y1].min
    return self if right <= left || bottom <= top

    top.upto(bottom - 1) do |row|
      src = ((y1 + row) * source_width + x1 + left) * 4
      dst = ((y + row) * @width + x + left) * 4
      yield source, src, dst, (right - left) * 4
    end
    @revision += 1
    self
  end

  def blend_pixel(source, src, dst)
    alpha = source.getbyte(src + 3)
    return if alpha.zero?

    # The texture stores straight RGBA, so normalize RGB by the resulting alpha.
    foreground = alpha * 255
    background = @pixels.getbyte(dst + 3) * (255 - alpha)
    total = foreground + background
    3.times do |channel|
      value = source.getbyte(src + channel) * foreground + @pixels.getbyte(dst + channel) * background
      @pixels.setbyte(dst + channel, value / total)
    end
    @pixels.setbyte(dst + 3, total / 255)
  end

  def initialize_rgba(width, height, pixels)
    @width = width
    @height = height
    @pixels = pixels
    @revision = 0
  end

  def upload_texture(renderer, previous)
    ensure_alive!
    texture, revision = previous
    if texture.nil?
      texture = renderer.create_texture(width: @width, height: @height, pixels: @pixels)
    elsif revision != @revision
      texture.update_pixels(renderer.command_pool, @pixels)
    else
      return previous
    end
    [texture, @revision]
  end

  def ensure_alive!
    raise RuntimeError, "image has been disposed" if disposed?
  end

  def pixel_offset(x, y)
    ensure_alive!
    unless x.is_a?(Integer) && y.is_a?(Integer) && x >= 0 && y >= 0 && x < @width && y < @height
      raise RangeError, "pixel outside image"
    end
    (y * @width + x) * 4
  end

  def color_bytes(color)
    unless color.is_a?(Array) && [3, 4].include?(color.length) &&
           color.all? { |component| component.is_a?(Integer) && component.between?(0, 255) }
      raise ArgumentError, "color must contain RGB or ARGB bytes"
    end
    a, r, g, b = color.length == 3 ? [255, *color] : color
    [r, g, b, a].pack("C4")
  end
end
