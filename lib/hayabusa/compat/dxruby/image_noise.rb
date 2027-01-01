# frozen_string_literal: true

class Image
  class << self
    def perlin_seed(seed)
      @noise_permutation = (0...256).to_a.shuffle(random: Random.new(Integer(seed))).freeze
      nil
    end

    def perlin_noise(x, y, z, repeat_x = 256, repeat_y = 256, repeat_z = 256)
      repeats = [repeat_x, repeat_y, repeat_z]
      unless repeats.all? { |value| value.is_a?(Integer) && value.between?(1, 256) }
        raise ArgumentError, "repeat values must be between 1 and 256"
      end
      coords = [Float(x), Float(y), Float(z)]
      raise ArgumentError, "coordinates must be finite" unless coords.all?(&:finite?)

      perlin_seed(0) unless @noise_permutation
      cell = coords.map(&:floor)
      fraction = coords.zip(cell).map { |value, floor| value - floor }
      fade = fraction.map { |v| v * v * v * (v * (v * 6 - 15) + 10) }
      samples = Array.new(8) do |index|
        offset = [index & 1, (index >> 1) & 1, (index >> 2) & 1]
        lattice = cell.each_index.map { |axis| (cell[axis] + offset[axis]) % repeats[axis] }
        hash = lattice.reduce(0) { |previous, coordinate| @noise_permutation[(previous + coordinate) & 255] }
        dx, dy, dz = fraction.zip(offset).map { |value, delta| value - delta }
        h = hash & 15
        u = h < 8 ? dx : dy
        v = h < 4 ? dy : (h == 12 || h == 14 ? dx : dz)
        ((h & 1).zero? ? u : -u) + ((h & 2).zero? ? v : -v)
      end
      3.times do |axis|
        samples = samples.each_slice(2).map { |a, b| a + fade[axis] * (b - a) }
      end
      ((samples.first + 1.0) * 0.5).clamp(0.0, 1.0)
    end

    def octave_perlin_noise(x, y, z, octave, persistence, repeat_x = 256, repeat_y = 256, repeat_z = 256)
      count = Integer(octave)
      raise ArgumentError, "octave must be positive" unless count.positive?

      amplitude = 1.0
      layers = Array.new(count) do |index|
        layer = [2**index, amplitude]
        amplitude *= Float(persistence)
        layer
      end
      custom_perlin_noise(x, y, z, layers, repeat_x, repeat_y, repeat_z)
    end

    def custom_perlin_noise(x, y, z, layers, repeat_x = 256, repeat_y = 256, repeat_z = 256)
      total = 0.0
      weight = 0.0
      layers.each do |frequency, amplitude|
        amplitude = Float(amplitude)
        raise ArgumentError, "amplitude must be finite and non-negative" unless amplitude.finite? && amplitude >= 0

        total += perlin_noise(x * frequency, y * frequency, z * frequency, repeat_x, repeat_y, repeat_z) * amplitude
        weight += amplitude
      end
      raise ArgumentError, "at least one positive amplitude is required" unless weight.positive?

      total / weight
    end
  end
end
