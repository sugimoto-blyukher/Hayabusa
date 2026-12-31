# frozen_string_literal: true

require "minitest/autorun"
require "open3"
require "rbconfig"

class SetupLinuxTest < Minitest::Test
  SCRIPT = File.expand_path("../../tools/setup_linux.sh", __dir__)

  def setup
    skip "Linux only" unless RbConfig::CONFIG["host_os"].include?("linux")
  end

  def test_help_prints_usage_and_exits_zero
    stdout, stderr, status = Open3.capture3("bash", SCRIPT, "--help")

    assert status.success?, "expected --help to exit 0, stderr: #{stderr}"
    assert_includes stdout, "Usage: tools/setup_linux.sh"
    assert_includes stdout, "--dry-run"
  end

  def test_dry_run_prints_planned_commands_and_respects_no_headless_and_no_bundle
    skip "apt-get not available" unless system("command -v apt-get >/dev/null 2>&1")

    stdout, stderr, status = Open3.capture3("bash", SCRIPT, "--dry-run", "--no-headless", "--no-bundle")

    assert status.success?, "expected --dry-run to exit 0, stderr: #{stderr}"
    assert_includes stdout, "[dry-run]"
    assert_includes stdout, "apt-get install -y --no-install-recommends"
    refute_includes stdout, "xvfb"
    refute_includes stdout, "bundle install"
    assert_includes stdout, "SDL3_HEADERS=/usr ruby tools/check_sdl3_abi.rb"
  end

  def test_rejects_unknown_option_with_exit_code_one
    _stdout, stderr, status = Open3.capture3("bash", SCRIPT, "--unknown-flag")

    assert_equal 1, status.exitstatus
    assert_includes stderr, "Unknown option: --unknown-flag"
  end
end
