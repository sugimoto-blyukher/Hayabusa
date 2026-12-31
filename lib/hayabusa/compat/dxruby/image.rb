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

  def delayed_dispose
    ensure_alive!
    Window.__send__(:schedule_disposal, self)
  end

  def initialize_copy(other)
    super
    other.width
    @pixels = @pixels.dup
  end

  def freeze
    @pixels.freeze
    super
  end

  def dispose
    @pixels = nil
    nil
  end

  def disposed?
    @pixels.nil?
  end

  private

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
