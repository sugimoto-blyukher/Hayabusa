# frozen_string_literal: true

require "json"
require "csv"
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

  def test_adapter_exposes_every_api_marked_implemented
    matrix = File.join(ROOT, "docs", "compatibility", "dxruby-1.4.6-api.csv")
    implemented = CSV.read(matrix, headers: true).reject { |row| row["status"] == "unimplemented" }
    sources = implemented.map { |row| row["source"] }
    Dir.mktmpdir do |dir|
      runtime = File.join(dir, "adapter.json")
      _, error, status = Open3.capture3(RbConfig.ruby, "-I#{File.join(ROOT, 'lib')}", DUMP_SCRIPT, "--output", runtime)
      assert status.success?, error
      output, error, status = Open3.capture3(RbConfig.ruby, RECONCILE_SCRIPT, "--runtime", runtime, "--json")
      assert status.success?, error
      report = JSON.parse(output).fetch("reconciliation")
      missing = %w[types methods constants].flat_map { |kind| report.dig(kind, "manual_only") }
      assert_empty missing.select { |entry| sources.include?(entry["source"]) }
    end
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

  def test_constant_reconciliation_handles_exposures_and_qualified_owners
    Dir.mktmpdir("hayabusa-dxruby-constants-") do |tmpdir|
      runtime_json = File.join(tmpdir, "runtime.json")
      File.write(runtime_json, JSON.generate({
        "types" => [],
        "methods" => [],
        "constants" => [
          { "owner" => "DXRuby", "name" => "C_RED", "value_class" => "Array", "value" => [255, 0, 0] },
          { "owner" => "Object", "name" => "C_RED", "value_class" => "Array", "value" => [255, 0, 0] },
          { "owner" => "DXRuby::Sound", "name" => "TYPE_WAV", "value_class" => "Integer", "value" => 0 },
          { "owner" => "DXRuby::Image", "name" => "TYPE_WAV", "value_class" => "Integer", "value" => 9 },
          { "owner" => "DXRuby::Sound", "name" => "SOUND_ONLY", "value_class" => "Integer", "value" => 1 },
          { "owner" => "DXRuby", "name" => "EXTRA_CONST", "value_class" => "Integer", "value" => 42 }
        ]
      }))

      csv_path = File.join(tmpdir, "constants.csv")
      File.write(csv_path, <<~CSV)
        owner,kind,declaration,status,source
        unqualified,constant,C_RED,unimplemented,dummy:1
        Sound,constant,TYPE_WAV,unimplemented,dummy:2
        Image,constant,SOUND_ONLY,unimplemented,dummy:3
        unqualified,constant,MISSING_CONST,unimplemented,dummy:4
      CSV

      out, _err, status = Open3.capture3(
        RbConfig.ruby, RECONCILE_SCRIPT, "--matrix", csv_path, "--runtime", runtime_json, "--json", "--strict"
      )
      assert_equal 1, status.exitstatus

      reconciliation = JSON.parse(out).fetch("reconciliation")
      assert_equal 2, reconciliation.dig("summary", "constants", "matched")
      assert_equal 2, reconciliation.dig("summary", "constants", "manual_only")
      assert_equal 3, reconciliation.dig("summary", "constants", "runtime_only")

      matched = reconciliation.dig("constants", "matched").each_with_object({}) { |c, h| h[c["name"]] = c }
      assert_equal %w[DXRuby Object], matched.fetch("C_RED").fetch("owners")
      assert_equal 2, matched.fetch("C_RED").fetch("exposures").size
      assert_equal "Sound", matched.fetch("TYPE_WAV").fetch("csv_owner")
      assert_equal ["DXRuby::Sound"], matched.fetch("TYPE_WAV").fetch("owners")
      assert_equal 1, matched.fetch("TYPE_WAV").fetch("exposures").size

      manual_only = reconciliation.dig("constants", "manual_only").map { |c| [c["owner"], c["name"]] }
      assert_includes manual_only, %w[Image SOUND_ONLY]
      assert_includes manual_only, %w[unqualified MISSING_CONST]

      runtime_only = reconciliation.dig("constants", "runtime_only").each_with_object({}) { |c, h| h[c["name"]] = c }
      assert_equal ["DXRuby"], runtime_only.fetch("EXTRA_CONST").fetch("owners")
      assert_equal ["DXRuby::Image"], runtime_only.fetch("TYPE_WAV").fetch("owners")
      assert_equal ["DXRuby::Sound"], runtime_only.fetch("SOUND_ONLY").fetch("owners")
    end
  end

  def test_type_and_method_discrepancies_and_dxruby_prefix_normalization
    Dir.mktmpdir("hayabusa-dxruby-discrepancies-") do |tmpdir|
      runtime_json = File.join(tmpdir, "runtime.json")
      File.write(runtime_json, JSON.generate({
        "types" => [
          { "name" => "DXRuby::Image", "aliases" => [], "kind" => "class" },
          { "name" => "DXRuby::Shader::Core", "aliases" => [], "kind" => "class" },
          { "name" => "DXRuby::Input", "aliases" => [], "kind" => "module" },
          { "name" => "DXRuby::ExtraType", "aliases" => [], "kind" => "class" }
        ],
        "methods" => [
          { "owner" => "DXRuby::Image", "scope" => "instance", "name" => "draw", "arity" => 3, "parameters" => %w[req req req] },
          { "owner" => "DXRuby::Image", "scope" => "instance", "name" => "extra_method", "arity" => 0, "parameters" => [] },
          { "owner" => "DXRuby::Input", "scope" => "singleton", "name" => "key_down?", "arity" => 1, "parameters" => ["req"] }
        ],
        "constants" => []
      }))

      csv_path = File.join(tmpdir, "matrix.csv")
      File.write(csv_path, <<~CSV)
        owner,kind,declaration,status,source
        unqualified,class,Image,unimplemented,dummy:1
        Shader,class,Core,unimplemented,dummy:2
        Image,method,"draw(x, y, img)",unimplemented,dummy:3
        unqualified,class,Input,unimplemented,dummy:4
      CSV

      out, _err, status = Open3.capture3(
        RbConfig.ruby, RECONCILE_SCRIPT, "--matrix", csv_path, "--runtime", runtime_json, "--json", "--strict"
      )
      assert_equal 1, status.exitstatus

      reconciliation = JSON.parse(out).fetch("reconciliation")
      matched_types = reconciliation.dig("types", "matched").map { |t| [t["name"], t["runtime_name"]] }
      assert_includes matched_types, %w[Image DXRuby::Image]
      assert_includes matched_types, %w[Shader::Core DXRuby::Shader::Core]

      manual_types = reconciliation.dig("types", "manual_only")
      assert_equal 1, manual_types.size
      assert_equal "Input", manual_types[0]["name"]
      assert_equal "kind_mismatch (runtime=module)", manual_types[0]["reason"]

      runtime_only_types = reconciliation.dig("types", "runtime_only").map { |t| t["name"] }.sort
      assert_equal %w[DXRuby::ExtraType DXRuby::Input], runtime_only_types

      matched_methods = reconciliation.dig("methods", "matched").map { |m| [m["owner"], m["name"], m["runtime_owner"]] }
      assert_equal [%w[Image draw DXRuby::Image]], matched_methods

      runtime_only_methods = reconciliation.dig("methods", "runtime_only").map { |m| [m["owner"], m["scope"], m["name"]] }
      assert_includes runtime_only_methods, %w[DXRuby::Image instance extra_method]
      assert_includes runtime_only_methods, %w[DXRuby::Input singleton key_down?]
    end
  end

  def test_rejects_strict_without_runtime_and_invalid_private_hooks_json
    Dir.mktmpdir("hayabusa-dxruby-cli-") do |tmpdir|
      csv_path = File.join(tmpdir, "valid.csv")
      File.write(csv_path, <<~CSV)
        owner,kind,declaration,status,source
        unqualified,class,Image,unimplemented,dummy:1
      CSV

      _out, err, status = Open3.capture3(RbConfig.ruby, RECONCILE_SCRIPT, "--matrix", csv_path, "--strict")
      assert_equal 1, status.exitstatus
      assert_includes err, "--strict requires --runtime"

      invalid_hooks_json = File.join(tmpdir, "invalid_hooks.json")
      File.write(invalid_hooks_json, JSON.generate({
        "types" => [],
        "methods" => [],
        "private_hooks" => "not_an_array",
        "constants" => []
      }))

      _out2, err2, status2 = Open3.capture3(
        RbConfig.ruby, RECONCILE_SCRIPT, "--matrix", csv_path, "--runtime", invalid_hooks_json
      )
      assert_equal 1, status2.exitstatus
      assert_match(/private_hooks/, err2)

      no_hooks_json = File.join(tmpdir, "no_hooks.json")
      File.write(no_hooks_json, JSON.generate({
        "types" => [{ "name" => "Image", "aliases" => [], "kind" => "class" }],
        "methods" => [],
        "constants" => []
      }))

      _out3, err3, status3 = Open3.capture3(
        RbConfig.ruby, RECONCILE_SCRIPT, "--matrix", csv_path, "--runtime", no_hooks_json, "--strict"
      )
      assert_equal 0, status3.exitstatus, "expected optional private_hooks omission to succeed: #{err3}"
    end
  end

  def test_dump_runtime_api_boundaries
    Dir.mktmpdir("hayabusa-dxruby-dump-") do |tmpdir|
      File.write(File.join(tmpdir, "dxruby.rb"), <<~RUBY)
        # frozen_string_literal: true

        module DXRuby
          NAN_VAL = Float::NAN
          INF_VAL = Float::INFINITY
          NON_UTF8_VAL = "abc\\xFF".dup.force_encoding(Encoding::ASCII_8BIT)
          SHALLOW_ARY = [[1, 2]].freeze
          DEEP_ARY = [[[1]]].freeze
        end
      RUBY

      out, err, status = Open3.capture3(RbConfig.ruby, "-I#{tmpdir}", DUMP_SCRIPT)
      assert status.success?, "dump_runtime_api.rb failed: #{err}"

      payload = JSON.parse(out)
      constants = payload.fetch("constants").each_with_object({}) { |c, h| h[c["name"]] = c }

      assert_nil constants.fetch("NAN_VAL").fetch("value")
      assert_equal "Float", constants.fetch("NAN_VAL").fetch("value_class")
      assert_nil constants.fetch("INF_VAL").fetch("value")
      assert_equal "Float", constants.fetch("INF_VAL").fetch("value_class")

      non_utf8 = constants.fetch("NON_UTF8_VAL").fetch("value")
      assert_equal Encoding::UTF_8, non_utf8.encoding
      assert non_utf8.valid_encoding?
      assert non_utf8.start_with?("abc")

      assert_equal [[1, 2]], constants.fetch("SHALLOW_ARY").fetch("value")
      assert_nil constants.fetch("DEEP_ARY").fetch("value")
      assert_equal "Array", constants.fetch("DEEP_ARY").fetch("value_class")

      _missing_out, missing_err, missing_status = Open3.capture3(
        { "RUBYOPT" => nil }, RbConfig.ruby, "--disable=gems", DUMP_SCRIPT
      )
      assert_equal 1, missing_status.exitstatus
      assert_includes missing_err, "Failed to load dxruby"
    end
  end

  def test_rejects_duplicate_methods_with_different_signatures
    Dir.mktmpdir("hayabusa-dxruby-dup-sig-") do |tmpdir|
      csv_path = File.join(tmpdir, "duplicate_sig.csv")
      File.write(csv_path, <<~CSV)
        owner,kind,declaration,status,source
        Image,method,"draw(x, y)",unimplemented,dummy:1
        DXRuby::Image,method,"draw(x, y, img)",unimplemented,dummy:2
      CSV

      _out, err, status = Open3.capture3(RbConfig.ruby, RECONCILE_SCRIPT, "--matrix", csv_path)
      assert_equal 1, status.exitstatus
      assert_match(/duplicate entry/, err)
    end
  end

  def test_reconciles_public_initialize_without_runtime_only_false_positive
    Dir.mktmpdir("hayabusa-dxruby-public-init-") do |tmpdir|
      File.write(File.join(tmpdir, "dxruby.rb"), <<~RUBY)
        class Image
          def initialize(width, height); end
          public :initialize
        end
      RUBY

      runtime_json = File.join(tmpdir, "runtime.json")
      _out, err, dump_status = Open3.capture3(
        RbConfig.ruby, "-I#{tmpdir}", DUMP_SCRIPT, "--output", runtime_json
      )
      assert dump_status.success?, "dump_runtime_api.rb failed: #{err}"

      csv_path = File.join(tmpdir, "matrix.csv")
      File.write(csv_path, <<~CSV)
        owner,kind,declaration,status,source
        unqualified,class,Image,unimplemented,dummy:1
        Image,method,"self.new(width, height)",unimplemented,dummy:2
      CSV

      out, rec_err, status = Open3.capture3(
        RbConfig.ruby, RECONCILE_SCRIPT, "--matrix", csv_path, "--runtime", runtime_json, "--json", "--strict"
      )
      assert_equal 0, status.exitstatus, "expected strict mode 0, stderr: #{rec_err}"
      reconciliation = JSON.parse(out).fetch("reconciliation")
      assert_equal 1, reconciliation.dig("summary", "methods", "matched")
      assert_equal 0, reconciliation.dig("summary", "methods", "runtime_only")

      methods_only_json = File.join(tmpdir, "methods_only.json")
      File.write(methods_only_json, JSON.generate({
        "types" => [{ "name" => "DXRuby::Image", "aliases" => ["Image"], "kind" => "class" }],
        "methods" => [
          { "owner" => "DXRuby::Image", "scope" => "instance", "name" => "initialize", "arity" => 2, "parameters" => %w[req req] }
        ],
        "private_hooks" => [],
        "constants" => []
      }))

      out2, rec_err2, status2 = Open3.capture3(
        RbConfig.ruby, RECONCILE_SCRIPT, "--matrix", csv_path, "--runtime", methods_only_json, "--json", "--strict"
      )
      assert_equal 0, status2.exitstatus, "expected strict mode 0 for methods-only hook, stderr: #{rec_err2}"
      reconciliation2 = JSON.parse(out2).fetch("reconciliation")
      assert_equal 1, reconciliation2.dig("summary", "methods", "matched")
      assert_equal 0, reconciliation2.dig("summary", "methods", "runtime_only")
      assert_equal "instance_method:initialize", reconciliation2.dig("methods", "matched", 0, "matched_via")
    end
  end

  def test_reconciles_methods_with_dxruby_prefixed_csv_owner
    Dir.mktmpdir("hayabusa-dxruby-prefixed-owner-") do |tmpdir|
      runtime_json = File.join(tmpdir, "runtime.json")
      File.write(runtime_json, JSON.generate({
        "types" => [{ "name" => "Image", "aliases" => ["DXRuby::Image"], "kind" => "class" }],
        "methods" => [
          { "owner" => "Image", "scope" => "instance", "name" => "draw", "arity" => 2, "parameters" => %w[req req] }
        ],
        "private_hooks" => [
          { "owner" => "Image", "name" => "initialize", "arity" => 2, "parameters" => %w[req req] }
        ],
        "constants" => []
      }))

      csv_path = File.join(tmpdir, "matrix.csv")
      File.write(csv_path, <<~CSV)
        owner,kind,declaration,status,source
        DXRuby,class,Image,unimplemented,dummy:1
        DXRuby::Image,method,"self.new(width, height)",unimplemented,dummy:2
        DXRuby::Image,method,"draw(x, y)",unimplemented,dummy:3
      CSV

      out, err, status = Open3.capture3(
        RbConfig.ruby, RECONCILE_SCRIPT, "--matrix", csv_path, "--runtime", runtime_json, "--json", "--strict"
      )
      assert_equal 0, status.exitstatus, "expected strict mode 0, stderr: #{err}"

      reconciliation = JSON.parse(out).fetch("reconciliation")
      assert_equal 2, reconciliation.dig("summary", "methods", "matched")
      assert_equal 0, reconciliation.dig("summary", "methods", "manual_only")
      assert_equal 0, reconciliation.dig("summary", "methods", "runtime_only")
    end
  end
end
