# frozen_string_literal: true

require "fileutils"
require "minitest/autorun"
require "open3"
require "rbconfig"
require "tmpdir"

class SetupLinuxTest < Minitest::Test
  SCRIPT = File.expand_path("../../tools/setup_linux.sh", __dir__)

  def setup
    skip "Linux only" unless RbConfig::CONFIG["host_os"].include?("linux")
  end

  def test_help_prints_usage_and_exits_zero
    stdout, stderr, status = Open3.capture3("bash", SCRIPT, "--help")

    assert status.success?, "expected --help to exit 0, stderr: #{stderr}"
    assert_includes stdout, "Usage: tools/setup_linux.sh"
    assert_includes stdout, "--sdl3-prefix PATH"
    assert_includes stdout, "--dry-run"
  end

  def test_dry_run_reports_component_status_and_respects_flags
    skip "apt-get not available" unless system("command -v apt-get >/dev/null 2>&1")

    Dir.mktmpdir("hayabusa-setup-flags-") do |tmpdir|
      stdout, stderr, status = Open3.capture3(
        "bash", SCRIPT, "--dry-run", "--no-headless", "--no-bundle", "--sdl3-prefix", tmpdir
      )

      assert status.success?, "expected --dry-run to exit 0, stderr: #{stderr}"
      assert_includes stdout, "Vulkan loader:"
      assert_includes stdout, "Vulkan headers:"
      assert_includes stdout, "Vulkan validation layer:"
      assert_includes stdout, "SDL3 runtime:"
      assert_includes stdout, "SDL3 headers:"
      refute_includes stdout, "xvfb"
      refute_includes stdout, "bundle install"
    end
  end

  def test_dry_run_plans_sdl3_cmake_build_when_sdl3_is_missing
    skip "apt-get not available" unless system("command -v apt-get >/dev/null 2>&1")

    Dir.mktmpdir("hayabusa-setup-missing-") do |tmpdir|
      env = {
        "HAYABUSA_SDL3_LIBRARY" => "",
        "SDL3_HEADERS" => "",
        "PKG_CONFIG_LIBDIR" => tmpdir
      }
      stdout, stderr, status = Open3.capture3(
        env,
        "bash", SCRIPT, "--dry-run", "--no-headless", "--no-bundle", "--sdl3-prefix", tmpdir
      )

      assert status.success?, "expected --dry-run to exit 0, stderr: #{stderr}"
      if stdout.include?("SDL3 runtime: installed") && stdout.include?("SDL3 headers: installed")
        skip "host system already provides SDL3 runtime and headers"
      end

      assert_includes stdout, "SDL3-3.2.10"
      assert_includes stdout, "sha256sum -c -"
      assert_includes stdout, "-DCMAKE_INSTALL_PREFIX=\"#{tmpdir}\""
      assert_includes stdout, "-DCMAKE_INSTALL_LIBDIR=lib"
    end
  end

  def test_dry_run_skips_cmake_build_when_sdl3_headers_and_library_exist
    skip "apt-get not available" unless system("command -v apt-get >/dev/null 2>&1")

    Dir.mktmpdir("hayabusa-setup-present-") do |tmpdir|
      lib_file = File.join(tmpdir, "libSDL3.so.0")
      sdl3_inc = File.join(tmpdir, "include", "SDL3")
      FileUtils.mkdir_p(sdl3_inc)
      File.write(lib_file, "")
      File.write(File.join(sdl3_inc, "SDL.h"), "")
      File.write(File.join(sdl3_inc, "SDL_vulkan.h"), "")

      env = {
        "HAYABUSA_SDL3_LIBRARY" => lib_file,
        "SDL3_HEADERS" => tmpdir
      }
      stdout, stderr, status = Open3.capture3(env, "bash", SCRIPT, "--dry-run", "--no-bundle")

      assert status.success?, "expected --dry-run to exit 0, stderr: #{stderr}"
      assert_includes stdout, "SDL3 runtime: installed (#{lib_file})"
      assert_includes stdout, "SDL3 headers: installed (#{File.join(sdl3_inc, 'SDL.h')})"
      assert_includes stdout, "skipping CMake build and installation"
      refute_includes stdout, "cmake -S"
    end
  end

  def test_rejects_invalid_options_and_prefix_arguments
    _stdout, stderr, status = Open3.capture3("bash", SCRIPT, "--unknown-flag")
    assert_equal 1, status.exitstatus
    assert_includes stderr, "Unknown option: --unknown-flag"

    _stdout, stderr, status = Open3.capture3("bash", SCRIPT, "--sdl3-prefix")
    assert_equal 1, status.exitstatus
    assert_includes stderr, "--sdl3-prefix requires an absolute directory path"

    _stdout, stderr, status = Open3.capture3("bash", SCRIPT, "--sdl3-prefix", "relative/path")
    assert_equal 1, status.exitstatus
    assert_includes stderr, "--sdl3-prefix requires an absolute directory path"
  end
end
