# frozen_string_literal: true

module Hayabusa
  module Assets
    # Base error for asset loading and decoding failures.
    class AssetError < StandardError; end

    # Raised when asset data is malformed, unsupported, unsafe, or exceeds limits.
    class DecodeError < AssetError; end
  end
end

require_relative "assets/png_decoder"
require_relative "assets/wav_decoder"
require_relative "assets/gltf_decoder"
require_relative "assets/loaders"
