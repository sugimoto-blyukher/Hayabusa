# frozen_string_literal: true

require "json"
require "minitest/autorun"
require "open3"
require "rbconfig"
require "tmpdir"

class DxrubyReconcileTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  RECONCILE_SCRIPT = File.join(ROOT, "tools", "dxruby", "reconcile_matrix.rb")
  DUMP_SCRIPT = File.join(ROOT, "tools", "dxruby", "dump_runtime_api.rb")

  def test_validates_checked_in_dxruby_matrix_csv
    stdout, stderr, status = Open3.capture3(RbConfig.ruby, RECONCILE_SCRIPT)

    assert status.success?, "reconcile_matrix.rb failed: #{stderr}"
    assert_includes stdout, "Matrix CSV OK:"
  end

  def test_runtime_reconciliation_handles_private_hooks_dynamic_accessors_and_strict_exit_codes
    Dir.mktmpdir("hayabusa-dxruby-reconcile-") do |tmpdir|
      File.write(File.join(tmpdir, "dxruby.rb"), <<~RUBY)
        class Image
          def initialize(width, height); end
          def initialize_dup(source); end
          def initialize_clone(source); end
        end

        class Shader
          def initialize(core); end
        end
      RUBY

      runtime_json = File.join(tmpdir, "runtime.json")
      _out, err, dump_status = Open3.capture3(
        RbConfig.ruby, "-I#{tmpdir}", DUMP_SCRIPT, "--output", runtime_json
      )
      assert dump_status.success?, "dump_runtime_api.rb failed: #{err}"

      matching_csv = File.join(tmpdir, "matching.csv")
      File.write(matching_csv, <<~CSV)
        owner,kind,declaration,status,source
        unqualified,class,Image,unimplemented,dummy:1
        Image,method,"self.new(width, height)",unimplemented,dummy:2
        Image,method,dup,unimplemented,dummy:3
        Image,method,clone,unimplemented,dummy:4
        unqualified,class,Shader,unimplemented,dummy:5
        Shader,method,"self.new(core)",unimplemented,dummy:6
        Shader,method,setter/getter,unimplemented,dummy:7
      CSV

      out, err, status = Open3.capture3(
        RbConfig.ruby, RECONCILE_SCRIPT, "--matrix", matching_csv, "--runtime", runtime_json, "--json", "--strict"
      )
      assert_equal 0, status.exitstatus, "expected strict mode 0, stderr: #{err}"

      report = JSON.parse(out)
      reconciliation = report.fetch("reconciliation")
      assert_equal 4, reconciliation.dig("summary", "methods", "matched")
      assert_equal 1, reconciliation.dig("summary", "methods", "dynamic")
      assert_equal 0, reconciliation.dig("summary", "methods", "manual_only")
      assert_equal 0, reconciliation.dig("summary", "methods", "runtime_only")

      matched_vias = reconciliation.dig("methods", "matched").map { |m| [m["owner"], m["declaration"], m["matched_via"]] }
      assert_includes matched_vias, ["Image", "self.new(width, height)", "private_hook:initialize"]
      assert_includes matched_vias, ["Image", "dup", "private_hook:initialize_dup"]
      assert_includes matched_vias, ["Image", "clone", "private_hook:initialize_clone"]

      dynamic = reconciliation.dig("methods", "dynamic")
      assert_equal [{ "owner" => "Shader", "declaration" => "setter/getter" }],
        dynamic.map { |d| { "owner" => d["owner"], "declaration" => d["declaration"] } }

      mismatch_csv = File.join(tmpdir, "mismatch.csv")
      File.write(mismatch_csv, File.read(matching_csv) + "Image,method,missing_api,unimplemented,dummy:8\n")

      mismatch_out, _mismatch_err, mismatch_status = Open3.capture3(
        RbConfig.ruby, RECONCILE_SCRIPT, "--matrix", mismatch_csv, "--runtime", runtime_json, "--json", "--strict"
      )
      assert_equal 1, mismatch_status.exitstatus
      mismatch_report = JSON.parse(mismatch_out)
      assert_equal 1, mismatch_report.dig("reconciliation", "summary", "methods", "manual_only")
    end
  end

  def test_rejects_duplicate_entries_and_invalid_status_csv
    Dir.mktmpdir("hayabusa-dxruby-invalid-") do |tmpdir|
      duplicate_csv = File.join(tmpdir, "duplicate.csv")
      File.write(duplicate_csv, <<~CSV)
        owner,kind,declaration,status,source
        Image,method,dispose,unimplemented,dummy:1
        Image,method,dispose,unimplemented,dummy:2
      CSV

      _out, err, status = Open3.capture3(RbConfig.ruby, RECONCILE_SCRIPT, "--matrix", duplicate_csv)
      assert_equal 1, status.exitstatus
      assert_match(/duplicate entry/, err)

      invalid_status_csv = File.join(tmpdir, "invalid_status.csv")
      File.write(invalid_status_csv, <<~CSV)
        owner,kind,declaration,status,source
        Image,method,dispose,bogus,dummy:1
      CSV

      _out2, err2, status2 = Open3.capture3(RbConfig.ruby, RECONCILE_SCRIPT, "--matrix", invalid_status_csv)
      assert_equal 1, status2.exitstatus
      assert_match(/invalid status/, err2)
    end
  end
end
