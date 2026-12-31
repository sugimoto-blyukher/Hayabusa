# frozen_string_literal: true

root = File.expand_path("..", __dir__)
test_files = Dir.glob("test/**/*_test.rb", base: root).sort
abort "No test files found under #{File.join(root, 'test')}" if test_files.empty?

test_files.each { |relative_path| require File.join(root, relative_path) }
