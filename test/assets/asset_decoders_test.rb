# frozen_string_literal: true

require "minitest/autorun"
require "json"
require "stringio"
require "tmpdir"
require "zlib"
require_relative "../../lib/hayabusa/assets"
require_relative "../../lib/hayabusa/resource"

class AssetDecodersTest < Minitest::Test
  def test_png_encode_rgba_roundtrip
    rgba = [
      255, 0, 0, 255,   0, 255, 0, 128,
      0, 0, 255, 255,   255, 255, 0, 0
    ].pack("C*")

    encoded = Hayabusa::Assets::PngDecoder.encode_rgba(2, 2, rgba)
    decoded = Hayabusa::Assets::PngDecoder.decode_bytes(encoded)

    assert_equal 2, decoded.width
    assert_equal 2, decoded.height
    assert_equal :rgba8, decoded.format
    assert_equal rgba, decoded.pixels
    assert_equal Encoding::BINARY, decoded.pixels.encoding
  end

  def test_png_all_five_scanline_filters
    width = 3
    height = 5 # One row per filter type: 0 None, 1 Sub, 2 Up, 3 Average, 4 Paeth
    bpp = 4
    rows = [
      [10, 20, 30, 255,  40, 50, 60, 200,  70, 80, 90, 150],
      [15, 25, 35, 255,  60, 10, 240, 180, 5, 250, 12, 255],
      [100, 120, 140, 255, 110, 130, 150, 220, 120, 140, 160, 190],
      [200, 210, 220, 255, 180, 190, 200, 240, 160, 170, 180, 100],
      [1, 2, 3, 255,      250, 240, 230, 200, 128, 64, 32, 128]
    ]

    raw = String.new(encoding: Encoding::BINARY)
    row_bytes = width * bpp
    height.times do |y|
      filter = y
      cur = rows[y]
      prev = y > 0 ? rows[y - 1] : Array.new(row_bytes, 0)
      raw << filter
      row_bytes.times do |x|
        a = x >= bpp ? cur[x - bpp] : 0
        b = prev[x]
        c = (y > 0 && x >= bpp) ? prev[x - bpp] : 0
        pred =
          case filter
          when 0 then 0
          when 1 then a
          when 2 then b
          when 3 then (a + b) >> 1
          when 4 then paeth_predictor(a, b, c)
          end
        raw << ((cur[x] - pred) & 0xFF)
      end
    end

    png = build_png(width, height, 6, Zlib::Deflate.deflate(raw))
    decoded = Hayabusa::Assets::PngDecoder.decode_bytes(png)

    assert_equal rows.flatten.pack("C*"), decoded.pixels
  end

  def test_png_indexed_plte_and_trns
    palette = [255, 0, 0,  0, 255, 0,  0, 0, 255].pack("C*")
    trns = [128, 255].pack("C*") # index 2 defaults to 255
    raw = [0, 0, 1, 2].pack("C*") # filter=0, pixels=[0, 1, 2]

    png = build_png(3, 1, 3, Zlib::Deflate.deflate(raw), extra_chunks: [["PLTE", palette], ["tRNS", trns]])
    decoded = Hayabusa::Assets::PngDecoder.decode_bytes(png)

    expected = [
      255, 0, 0, 128,
      0, 255, 0, 255,
      0, 0, 255, 255
    ].pack("C*")
    assert_equal expected, decoded.pixels
  end

  def test_png_rejects_bad_crc
    rgba = [255, 0, 0, 255].pack("C*")
    png = Hayabusa::Assets::PngDecoder.encode_rgba(1, 1, rgba).dup
    png.setbyte(png.bytesize - 1, png.getbyte(png.bytesize - 1) ^ 0xFF)

    assert_raises(Hayabusa::Assets::DecodeError) do
      Hayabusa::Assets::PngDecoder.decode_bytes(png)
    end
  end

  def test_png_rejects_oversized_dimensions
    rgba = [255, 0, 0, 255].pack("C*")
    png = Hayabusa::Assets::PngDecoder.encode_rgba(1, 1, rgba)
    # Use small limit to verify rejection without allocating huge test data.
    assert_raises(Hayabusa::Assets::DecodeError) do
      Hayabusa::Assets::PngDecoder.decode_bytes(png, max_width: 0)
    end

    big_png = build_png(4096, 4096, 6, Zlib::Deflate.deflate("\x00".b))
    assert_raises(Hayabusa::Assets::DecodeError) do
      Hayabusa::Assets::PngDecoder.decode_bytes(big_png, max_width: 1024, max_height: 1024)
    end
  end

  def test_png_rejects_zlib_expansion_bomb
    # Header declares 1x1 RGBA (expected raw = 5 bytes), but IDAT inflates to 64 KB.
    bomb_payload = Zlib::Deflate.deflate("\x00".b * 65_536)
    png = build_png(1, 1, 6, bomb_payload)

    assert_raises(Hayabusa::Assets::DecodeError) do
      Hayabusa::Assets::PngDecoder.decode_bytes(png)
    end
  end

  def test_wav_encode_pcm16_roundtrip
    samples = [0, 16_384, -16_384, 32_767, -32_768, 123]
    wav = Hayabusa::Assets::WavDecoder.encode_pcm16(channels: 2, sample_rate: 48_000, samples: samples)
    decoded = Hayabusa::Assets::WavDecoder.decode(StringIO.new(wav))

    assert_equal :s16, decoded.format
    assert_equal 2, decoded.channels
    assert_equal 48_000, decoded.sample_rate
    assert_equal 3, decoded.frame_count
    assert_equal samples, decoded.pcm_bytes.unpack("s<*")
  end

  def test_wav_float32_and_pcm24_to_s32_and_skips_junk
    float_samples = [0.0, 0.5, -0.5, 1.0]
    f32_wav = build_wav(format_tag: 3, channels: 1, sample_rate: 44_100, bits_per_sample: 32, pcm: float_samples.pack("e*"), extra_chunk: ["JUNK", "abc"])
    f32_decoded = Hayabusa::Assets::WavDecoder.decode_bytes(f32_wav)

    assert_equal :f32, f32_decoded.format
    assert_equal 4, f32_decoded.frame_count
    assert_equal float_samples, f32_decoded.pcm_bytes.unpack("e*")

    # 24-bit signed LE sample: 0x123456 and -1 (0xFFFFFF)
    pcm24 = [0x56, 0x34, 0x12, 0xFF, 0xFF, 0xFF].pack("C*")
    s24_wav = build_wav(format_tag: 1, channels: 1, sample_rate: 48_000, bits_per_sample: 24, pcm: pcm24)
    s24_decoded = Hayabusa::Assets::WavDecoder.decode_bytes(s24_wav)

    assert_equal :s32, s24_decoded.format
    assert_equal 2, s24_decoded.frame_count
    assert_equal [0x12345600, -256], s24_decoded.pcm_bytes.unpack("l<*")
  end

  def test_wav_rejects_invalid_header
    assert_raises(Hayabusa::Assets::DecodeError) do
      Hayabusa::Assets::WavDecoder.decode_bytes("NOT_A_WAV_FILE")
    end
  end

  def test_glb_encode_decode_cube_with_embedded_png
    cube = Hayabusa::Renderer::MeshData.cube
    rgba = [255, 64, 32, 255].pack("C*")
    png = Hayabusa::Assets::PngDecoder.encode_rgba(1, 1, rgba)

    glb = Hayabusa::Assets::GltfDecoder.encode_glb(
      mesh_data: cube,
      base_color_factor: [0.5, 0.75, 1.0, 1.0],
      png_bytes: png
    )
    model = Hayabusa::Assets::GltfDecoder.decode_glb_bytes(glb)

    assert_equal 1, model.meshes.length
    assert_equal 1, model.nodes.length
    assert_equal 1, model.textures.length

    mesh_entry = model.meshes.first
    decoded_mesh = mesh_entry[:mesh_data]
    assert_equal 24, decoded_mesh.vertex_count
    assert_equal 36, decoded_mesh.index_count
    assert_equal cube.indices, decoded_mesh.indices
    assert_equal [0.5, 0.75, 1.0, 1.0], mesh_entry[:base_color_factor]
    assert_equal 0, mesh_entry[:base_color_texture_index]
    assert_equal rgba, model.textures.first.pixels
  end

  def test_gltf_rejects_path_traversal_uri
    Dir.mktmpdir do |dir|
      gltf = {
        asset: { version: "2.0" },
        buffers: [{ uri: "../escape.bin", byteLength: 16 }]
      }
      gltf_path = File.join(dir, "bad.gltf")
      File.write(gltf_path, JSON.generate(gltf))

      assert_raises(Hayabusa::Assets::DecodeError) do
        Hayabusa::Assets::GltfDecoder.decode(gltf_path)
      end
    end
  end

  def test_resource_manager_async_decode_and_main_thread_realize
    Dir.mktmpdir do |dir|
      png_path = File.join(dir, "tex.png")
      glb_path = File.join(dir, "cube.glb")
      wav_path = File.join(dir, "se.wav")

      png_bytes = Hayabusa::Assets::PngDecoder.encode_rgba(1, 1, [0, 255, 128, 255].pack("C*"))
      File.binwrite(png_path, png_bytes)
      File.binwrite(glb_path, Hayabusa::Assets::GltfDecoder.encode_glb(mesh_data: Hayabusa::Renderer::MeshData.cube, png_bytes: png_bytes))
      File.binwrite(wav_path, Hayabusa::Assets::WavDecoder.encode_pcm16(channels: 1, sample_rate: 44_100, samples: [0, 1000, -1000]))

      context = FakeResourceContext.new
      manager = Hayabusa::Resource::ResourceManager.new(context: context, worker_threads: 1)
      manager.register_loader(Hayabusa::Assets::PngTextureLoader.new)
      manager.register_loader(Hayabusa::Assets::GltfMeshLoader.new)
      manager.register_loader(Hayabusa::Assets::WavAudioLoader.new)

      tex_h = manager.load_async(png_path, media_type: :texture)
      mesh_h = manager.load_async(glb_path, media_type: :model)
      wav_h = manager.load_async(wav_path, media_type: :audio)

      wait_until { [tex_h, mesh_h, wav_h].all?(&:ready?) || drain_once(manager) }

      assert_equal :texture, tex_h.resource[:kind]
      assert_equal 1, mesh_h.resource[:meshes].length
      assert_equal 1, mesh_h.resource[:textures].length
      assert_equal :s16, wav_h.resource[:audio].format
      # 1 PNG texture + 1 GLB mesh + 1 embedded GLB texture + 1 WAV audio buffer
      assert_equal 4, context.live_count

      manager.shutdown
      assert_equal 0, context.live_count
    end
  end

  def test_png_grayscale_and_rgb_trns_transparency
    gray_raw = [0, 10, 128, 255].pack("C*") # filter=0, 3 pixels
    gray_trns = [128].pack("n")
    gray_png = build_png(3, 1, 0, Zlib::Deflate.deflate(gray_raw), extra_chunks: [["tRNS", gray_trns]])
    gray_decoded = Hayabusa::Assets::PngDecoder.decode_bytes(gray_png)
    assert_equal [
      10, 10, 10, 255,
      128, 128, 128, 0,
      255, 255, 255, 255
    ].pack("C*"), gray_decoded.pixels

    rgb_raw = [0, 255, 0, 0, 1, 2, 3].pack("C*") # filter=0, 2 pixels
    rgb_trns = [1, 2, 3].pack("nnn")
    rgb_png = build_png(2, 1, 2, Zlib::Deflate.deflate(rgb_raw), extra_chunks: [["tRNS", rgb_trns]])
    rgb_decoded = Hayabusa::Assets::PngDecoder.decode_bytes(rgb_png)
    assert_equal [
      255, 0, 0, 255,
      1, 2, 3, 0
    ].pack("C*"), rgb_decoded.pixels
  end

  def test_wav_rejects_mismatched_block_align_and_chunk_past_container_end
    # block_align=4 instead of expected 2 for 1ch 16-bit PCM
    fmt_bad_align = [1, 1, 44_100, 176_400, 4, 16].pack("vvVVvv")
    pcm = [0, 0].pack("s<*")
    body = "WAVE".b + "fmt ".b + [fmt_bad_align.bytesize].pack("V") + fmt_bad_align +
           "data".b + [pcm.bytesize].pack("V") + pcm
    bad_align_wav = "RIFF".b + [body.bytesize].pack("V") + body
    assert_raises(Hayabusa::Assets::DecodeError) do
      Hayabusa::Assets::WavDecoder.decode_bytes(bad_align_wav)
    end

    # RIFF declares a smaller container_end than the trailing data chunk size
    valid_wav = Hayabusa::Assets::WavDecoder.encode_pcm16(channels: 1, sample_rate: 44_100, samples: [0, 1, 2, 3])
    truncated_riff = valid_wav.dup
    truncated_riff[4, 4] = [valid_wav.bytesize - 10].pack("V")
    assert_raises(Hayabusa::Assets::DecodeError) do
      Hayabusa::Assets::WavDecoder.decode_bytes(truncated_riff)
    end

    # The PCM is complete, but the declared RIFF container extends beyond EOF.
    truncated_riff[4, 4] = [valid_wav.bytesize].pack("V")
    assert_raises(Hayabusa::Assets::DecodeError) do
      Hayabusa::Assets::WavDecoder.decode_bytes(truncated_riff)
    end
  end

  def test_gltf_rejects_invalid_accessor_indices_and_unsupported_features
    tri_bin = [0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0, 0.0].pack("e*")
    idx_bin = [0, 1, 2].pack("V*")
    bin = tri_bin + idx_bin

    base_gltf = lambda do
      {
        "asset" => { "version" => "2.0" },
        "buffers" => [{ "byteLength" => bin.bytesize }],
        "bufferViews" => [
          { "buffer" => 0, "byteOffset" => 0, "byteLength" => tri_bin.bytesize },
          { "buffer" => 0, "byteOffset" => tri_bin.bytesize, "byteLength" => idx_bin.bytesize }
        ],
        "accessors" => [
          { "bufferView" => 0, "byteOffset" => 0, "componentType" => 5126, "count" => 3, "type" => "VEC3" },
          { "bufferView" => 1, "byteOffset" => 0, "componentType" => 5125, "count" => 3, "type" => "SCALAR" }
        ],
        "meshes" => [{
          "primitives" => [{ "attributes" => { "POSITION" => 0 }, "indices" => 1 }]
        }]
      }
    end

    neg_offset = base_gltf.call
    neg_offset["accessors"][0]["byteOffset"] = -4
    assert_raises(Hayabusa::Assets::DecodeError) do
      Hayabusa::Assets::GltfDecoder.decode_glb_bytes(pack_glb(neg_offset, bin))
    end

    neg_index = base_gltf.call
    neg_index["meshes"][0]["primitives"][0]["attributes"]["POSITION"] = -1
    assert_raises(Hayabusa::Assets::DecodeError) do
      Hayabusa::Assets::GltfDecoder.decode_glb_bytes(pack_glb(neg_index, bin))
    end

    float_index = base_gltf.call
    float_index["accessors"][1]["componentType"] = 5126
    assert_raises(Hayabusa::Assets::DecodeError) do
      Hayabusa::Assets::GltfDecoder.decode_glb_bytes(pack_glb(float_index, bin))
    end

    ext_required = base_gltf.call
    ext_required["extensionsRequired"] = ["KHR_draco_mesh_compression"]
    assert_raises(Hayabusa::Assets::DecodeError) do
      Hayabusa::Assets::GltfDecoder.decode_glb_bytes(pack_glb(ext_required, bin))
    end

    sparse_acc = base_gltf.call
    sparse_acc["accessors"][0]["sparse"] = { "count" => 1 }
    assert_raises(Hayabusa::Assets::DecodeError) do
      Hayabusa::Assets::GltfDecoder.decode_glb_bytes(pack_glb(sparse_acc, bin))
    end
  end

  def test_gltf_mesh_loader_release_closes_all_resources_on_error
    cube = Hayabusa::Renderer::MeshData.cube
    png = Hayabusa::Assets::PngDecoder.encode_rgba(1, 1, [255, 0, 0, 255].pack("C*"))
    decoded = Hayabusa::Assets::GltfDecoder.decode_glb_bytes(
      Hayabusa::Assets::GltfDecoder.encode_glb(mesh_data: cube, png_bytes: png)
    )
    # Duplicate mesh entry so there are 2 meshes + 1 texture
    decoded_two = Hayabusa::Assets::GltfDecoder::DecodedModel.new(
      [decoded.meshes.first, decoded.meshes.first],
      decoded.nodes,
      decoded.textures
    )

    closed = []
    mesh_call = 0
    ctx = Object.new
    ctx.define_singleton_method(:create_mesh) do |_md|
      mesh_call += 1
      idx = mesh_call
      obj = Object.new
      obj.define_singleton_method(:gpu_bytes) { 16 }
      obj.define_singleton_method(:close) do
        closed << :"mesh_#{idx}"
        raise "close failure" if idx == 1
      end
      obj
    end
    ctx.define_singleton_method(:create_texture) do |_w, _h, _px|
      obj = Object.new
      obj.define_singleton_method(:gpu_bytes) { 4 }
      obj.define_singleton_method(:close) { closed << :texture }
      obj
    end

    loader = Hayabusa::Assets::GltfMeshLoader.new
    entry = loader.realize(decoded_two, ctx)

    err = assert_raises(RuntimeError) { entry[:release].call }
    assert_equal "close failure", err.message
    assert_equal %i[mesh_1 mesh_2 texture], closed
  end

  private

  def drain_once(manager)
    manager.drain_async
    false
  end

  def wait_until(timeout: 2.0)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout
    until yield
      raise "Timed out waiting for async resource load" if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline

      sleep 0.005
    end
  end

  def paeth_predictor(a, b, c)
    p = a + b - c
    pa = (p - a).abs
    pb = (p - b).abs
    pc = (p - c).abs
    if pa <= pb && pa <= pc
      a
    elsif pb <= pc
      b
    else
      c
    end
  end

  def build_png(width, height, color_type, idat, extra_chunks: [])
    out = String.new(encoding: Encoding::BINARY)
    out << Hayabusa::Assets::PngDecoder::SIGNATURE
    out << pack_png_chunk("IHDR", [width, height, 8, color_type, 0, 0, 0].pack("NNC5"))
    extra_chunks.each { |type, payload| out << pack_png_chunk(type, payload) }
    out << pack_png_chunk("IDAT", idat)
    out << pack_png_chunk("IEND", "".b)
    out
  end

  def pack_png_chunk(type, payload)
    type_bin = type.b
    crc = Zlib.crc32(type_bin + payload)
    [payload.bytesize].pack("N") + type_bin + payload + [crc].pack("N")
  end

  def build_wav(format_tag:, channels:, sample_rate:, bits_per_sample:, pcm:, extra_chunk: nil)
    block_align = channels * (bits_per_sample / 8)
    byte_rate = sample_rate * block_align
    fmt = [format_tag, channels, sample_rate, byte_rate, block_align, bits_per_sample].pack("vvVVvv")

    body = String.new(encoding: Encoding::BINARY)
    body << "WAVE".b
    body << "fmt ".b << [fmt.bytesize].pack("V") << fmt
    if extra_chunk
      id, payload = extra_chunk
      payload_bin = payload.b
      body << id.b << [payload_bin.bytesize].pack("V") << payload_bin
      body << "\x00".b if (payload_bin.bytesize & 1) == 1
    end
    body << "data".b << [pcm.bytesize].pack("V") << pcm

    "RIFF".b + [body.bytesize].pack("V") + body
  end

  def pack_glb(gltf_hash, bin)
    json = JSON.generate(gltf_hash).b
    json << (" ".b * ((4 - (json.bytesize % 4)) % 4))
    padded_bin = bin.b.dup
    padded_bin << ("\x00".b * ((4 - (padded_bin.bytesize % 4)) % 4))
    total = 12 + 8 + json.bytesize + 8 + padded_bin.bytesize
    [Hayabusa::Assets::GltfDecoder::GLB_MAGIC, 2, total].pack("VVV") +
      [json.bytesize, Hayabusa::Assets::GltfDecoder::GLB_CHUNK_JSON].pack("VV") + json +
      [padded_bin.bytesize, Hayabusa::Assets::GltfDecoder::GLB_CHUNK_BIN].pack("VV") + padded_bin
  end

  class FakeResourceContext
    attr_reader :live_count

    def initialize
      @live_count = 0
    end

    def create_texture(width, height, pixels)
      @live_count += 1
      owner = self
      closed = false
      res = { kind: :texture, width: width, height: height, bytes: pixels.bytesize }
      res.define_singleton_method(:gpu_bytes) { pixels.bytesize }
      res.define_singleton_method(:close) do
        next if closed

        closed = true
        owner.decrement_live
      end
      res
    end

    def create_mesh(mesh_data)
      @live_count += 1
      owner = self
      closed = false
      bytes = mesh_data.vertex_count * Hayabusa::Renderer::MeshData::VERTEX_BYTE_SIZE + mesh_data.index_count * 4
      res = { kind: :mesh, vertices: mesh_data.vertex_count, indices: mesh_data.index_count }
      res.define_singleton_method(:gpu_bytes) { bytes }
      res.define_singleton_method(:close) do
        next if closed

        closed = true
        owner.decrement_live
      end
      res
    end

    def create_audio_buffer(decoded)
      @live_count += 1
      owner = self
      closed = false
      res = { kind: :audio, audio: decoded }
      res.define_singleton_method(:close) do
        next if closed

        closed = true
        owner.decrement_live
      end
      res
    end

    def decrement_live
      @live_count -= 1
    end
  end
end
