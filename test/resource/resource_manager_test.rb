# frozen_string_literal: true

require "minitest/autorun"
require_relative "../../lib/hayabusa/resource"

class ResourceManagerTest < Minitest::Test
  class StubLoader < Hayabusa::Resource::AssetLoader
    attr_reader :decode_calls, :realize_calls, :release_calls, :decode_threads, :realize_threads

    def initialize(media_type: :texture, cpu_bytes: 0, gpu_bytes: 0, on_decode: nil, on_realize: nil, on_release: nil)
      @media_type = media_type
      @cpu_bytes = cpu_bytes
      @gpu_bytes = gpu_bytes
      @on_decode = on_decode
      @on_realize = on_realize
      @on_release = on_release
      @decode_calls = []
      @realize_calls = []
      @release_calls = []
      @decode_threads = []
      @realize_threads = []
      @mutex = Mutex.new
    end

    def supports?(_source, media_type)
      media_type == @media_type
    end

    def decode(source, options = {})
      @mutex.synchronize do
        @decode_calls << [source, options]
        @decode_threads << Thread.current
      end
      return @on_decode.call(source, options) if @on_decode

      { source: source, options: options }
    end

    def realize(decoded, context)
      @mutex.synchronize do
        @realize_calls << [decoded, context]
        @realize_threads << Thread.current
      end
      resource = @on_realize ? @on_realize.call(decoded, context) : { decoded: decoded, id: object_id }
      {
        resource: resource,
        cpu_bytes: @cpu_bytes,
        gpu_bytes: @gpu_bytes,
        release: ->(res) {
          @mutex.synchronize { @release_calls << res }
          @on_release&.call(res)
        }
      }
    end
  end

  def test_cache_sharing_reference_counting_and_idempotent_dispose
    loader = StubLoader.new(gpu_bytes: 64)
    manager = Hayabusa::Resource::ResourceManager.new
    manager.register_loader(loader)

    h1 = manager.load("assets/hero.png", media_type: :texture, options: { mipmaps: true, srgb: true })
    h2 = manager.load("./assets/hero.png", media_type: :texture, options: { srgb: true, mipmaps: true })

    assert_equal h1.key, h2.key
    assert_same h1.resource, h2.resource
    assert_equal 1, loader.decode_calls.size
    assert_equal 1, loader.realize_calls.size
    assert_equal 2, manager.stats[:active_handles]

    # Disposing h1 twice must only decrement ref_count once and keep h2 valid.
    h1.dispose
    h1.dispose
    assert h1.disposed?
    refute h1.ready?
    assert_raises(Hayabusa::Resource::ResourceError) { h1.resource }

    assert h2.ready?
    assert_equal 1, manager.stats[:active_handles]
    assert_equal 1, manager.stats[:cached]
    assert_equal 0, loader.release_calls.size

    h2.dispose
    assert_equal 0, manager.stats[:active_handles]
    assert_equal 1, manager.stats[:cached]
    assert_equal 0, loader.release_calls.size

    # Non-String keys can also be used as explicit cache keys.
    k1 = manager.load(:procedural_white, media_type: :texture)
    k2 = manager.load(:procedural_white, media_type: :texture)
    assert_same k1.resource, k2.resource
    k1.dispose
    k2.dispose

    manager.shutdown
    assert_equal 2, loader.release_calls.size
  end

  def test_lru_eviction_and_budget_protection_for_referenced_resources
    released = []
    loader = StubLoader.new(
      gpu_bytes: 50,
      on_realize: ->(decoded, _ctx) { decoded[:source] },
      on_release: ->(res) { released << res }
    )
    manager = Hayabusa::Resource::ResourceManager.new(gpu_budget_bytes: 100)
    manager.register_loader(loader)

    a = manager.load(:a, media_type: :texture)
    a.dispose
    b = manager.load(:b, media_type: :texture)
    b.dispose

    # Touch :a so :b becomes the least recently used unreferenced entry.
    a_again = manager.load(:a, media_type: :texture)
    a_again.dispose

    c = manager.load(:c, media_type: :texture)
    assert_equal [:b], released
    assert_equal 100, manager.stats[:gpu_bytes]

    # Hold both :a and :c active; loading :d must fail without destroying active handles.
    a_held = manager.load(:a, media_type: :texture)
    assert_raises(Hayabusa::Resource::BudgetExceededError) do
      manager.load(:d, media_type: :texture)
    end

    # The rejected resource :d was released immediately; :a and :c remain intact.
    assert_equal %i[b d], released
    assert a_held.ready?
    assert c.ready?
    assert_equal 2, manager.stats[:active_handles]
    assert_equal 100, manager.stats[:gpu_bytes]

    a_held.dispose
    c.dispose
    manager.shutdown
  end

  def test_deferred_release_waits_for_gpu_timeline_value
    released = []
    loader = StubLoader.new(
      gpu_bytes: 128,
      on_realize: ->(decoded, _ctx) { decoded[:source] },
      on_release: ->(res) { released << res }
    )
    manager = Hayabusa::Resource::ResourceManager.new
    manager.register_loader(loader)

    handle = manager.load(:mesh_a, media_type: :texture)
    handle.mark_used(5)
    # Earlier timeline value must not regress the threshold.
    handle.mark_used(3)
    handle.dispose

    assert_equal 1, manager.evict_unused
    assert_equal :release_pending, handle.state
    assert_equal 1, manager.stats[:release_pending]
    assert_equal 128, manager.stats[:gpu_bytes]
    assert_empty released

    assert_equal 0, manager.reap(4)
    assert_equal :release_pending, handle.state
    assert_empty released

    assert_equal 1, manager.reap(5)
    assert_equal :destroyed, handle.state
    assert_equal 0, manager.stats[:release_pending]
    assert_equal 0, manager.stats[:gpu_bytes]
    assert_equal [:mesh_a], released
  end

  def test_error_paths_do_not_cache_or_leak
    manager = Hayabusa::Resource::ResourceManager.new

    assert_raises(Hayabusa::Resource::LoaderNotFoundError) do
      manager.load("missing.png", media_type: :texture)
    end

    failing_decode = StubLoader.new(
      media_type: :bad_decode,
      on_decode: ->(_src, _opt) { raise IOError, "corrupt file" }
    )
    failing_realize = StubLoader.new(
      media_type: :bad_realize,
      on_realize: ->(_dec, _ctx) { raise RuntimeError, "gpu upload failed" }
    )
    manager.register_loader(failing_decode)
    manager.register_loader(failing_realize)

    assert_raises(IOError) { manager.load("a.bin", media_type: :bad_decode) }
    assert_raises(RuntimeError) { manager.load("b.bin", media_type: :bad_realize) }

    assert_equal 0, manager.stats[:cached]
    assert_equal 0, manager.stats[:active_handles]
    assert_equal 0, manager.stats[:release_pending]
  end

  def test_async_load_runs_decode_on_worker_and_realize_on_owner_thread
    main_thread = Thread.current
    loader = StubLoader.new(gpu_bytes: 32)
    manager = Hayabusa::Resource::ResourceManager.new(worker_threads: 1, max_async_queue: 2)
    manager.register_loader(loader)

    handle = manager.load_async(:async_tex, media_type: :texture)
    assert_equal :loading, handle.state
    assert_raises(Hayabusa::Resource::ResourceError) { handle.resource }

    processed = wait_and_drain(manager, expected: 1)
    assert_equal 1, processed
    assert handle.ready?
    refute_equal main_thread, loader.decode_threads.first
    assert_equal main_thread, loader.realize_threads.first

    handle.dispose
    manager.shutdown
  end

  def test_async_queue_limit_cancellation_and_shutdown
    gate = Queue.new
    loader = StubLoader.new(
      on_decode: ->(src, _opt) {
        gate.pop if src == :blocked
        src
      }
    )
    manager = Hayabusa::Resource::ResourceManager.new(worker_threads: 1, max_async_queue: 1)
    manager.register_loader(loader)

    h1 = manager.load_async(:blocked, media_type: :texture)
    assert_raises(Hayabusa::Resource::ResourceError) do
      manager.load_async(:overflow, media_type: :texture)
    end

    assert manager.cancel_async(h1)
    assert_equal :destroyed, h1.state
    gate << :release

    wait_and_drain(manager, expected: 1)
    assert_equal 0, loader.realize_calls.size
    h1.dispose

    # Shutdown is safe and idempotent.
    manager.shutdown
    manager.shutdown
  end

  def test_async_decode_error_marks_handle_failed_and_evicts_from_cache
    loader = StubLoader.new(on_decode: ->(_src, _opt) { raise IOError, "disk error" })
    manager = Hayabusa::Resource::ResourceManager.new(worker_threads: 1)
    manager.register_loader(loader)

    handle = manager.load_async(:broken, media_type: :texture)
    wait_and_drain(manager, expected: 1)

    assert_equal :failed, handle.state
    assert_instance_of IOError, handle.error
    assert_raises(Hayabusa::Resource::ResourceError) { handle.resource }
    assert_equal 0, manager.stats[:cached]

    handle.dispose
    manager.shutdown
  end

  def test_sync_load_rejects_key_already_loading_async
    gate = Queue.new
    loader = StubLoader.new(
      on_decode: ->(src, _opt) {
        gate.pop
        src
      }
    )
    manager = Hayabusa::Resource::ResourceManager.new(worker_threads: 1)
    manager.register_loader(loader)

    h_async = manager.load_async(:in_flight, media_type: :texture)
    assert_raises(Hayabusa::Resource::ResourceError) do
      manager.load(:in_flight, media_type: :texture)
    end
    assert_equal :loading, h_async.state

    gate << :go
    assert_equal 1, wait_and_drain(manager, expected: 1)
    assert h_async.ready?
    assert_equal 1, loader.realize_calls.size

    h_async.dispose
    manager.shutdown
  end

  def test_cancel_async_respects_shared_handles_and_ignores_stale_disposed_handle
    gate = Queue.new
    loader = StubLoader.new(
      on_decode: ->(src, _opt) {
        gate.pop
        src
      }
    )
    manager = Hayabusa::Resource::ResourceManager.new(worker_threads: 1)
    manager.register_loader(loader)

    h1 = manager.load_async(:shared, media_type: :texture)
    h2 = manager.load_async(:shared, media_type: :texture)

    # Cancelling one shared handle detaches only h1; h2 stays alive and loads.
    assert manager.cancel_async(h1)
    assert h1.disposed?
    refute manager.cancel_async(h1)
    assert_equal :loading, h2.state
    h1.dispose # idempotent after cancel_async

    gate << :release_first
    assert_equal 1, wait_and_drain(manager, expected: 1)
    assert h2.ready?

    # Dispose h2 and evict, then start a fresh async load for the same key.
    h2.dispose
    manager.evict_unused

    h3 = manager.load_async(:shared, media_type: :texture)
    # Stale disposed h1 must NOT cancel the new h3 load.
    refute manager.cancel_async(h1)
    assert_equal :loading, h3.state

    gate << :release_second
    assert_equal 1, wait_and_drain(manager, expected: 1)
    assert h3.ready?

    h3.dispose
    manager.shutdown
  end

  def test_release_callback_runs_outside_mutex_when_cancelled_after_realize
    stats_from_release = nil
    release_called = false
    handle_ref = nil
    manager = nil
    loader = StubLoader.new(
      on_realize: ->(decoded, _ctx) {
        # Dispose during realize so process_async_completion takes the post-realize release path.
        handle_ref.dispose
        decoded
      },
      on_release: ->(_res) {
        release_called = true
        stats_from_release = manager.stats
      }
    )
    manager = Hayabusa::Resource::ResourceManager.new(worker_threads: 1)
    manager.register_loader(loader)

    handle_ref = manager.load_async(:cancel_during_realize, media_type: :texture)
    wait_and_drain(manager, expected: 1)

    assert release_called
    assert_kind_of Hash, stats_from_release
    assert_equal 0, stats_from_release[:cached]
    manager.shutdown
  end

  def test_make_room_evicts_immediate_entries_before_deferred_entries
    released = []
    loader = StubLoader.new(
      gpu_bytes: 50,
      on_realize: ->(decoded, _ctx) { decoded[:source] },
      on_release: ->(res) { released << res }
    )
    manager = Hayabusa::Resource::ResourceManager.new(gpu_budget_bytes: 100)
    manager.register_loader(loader)

    # Older entry is deferred (last_used_timeline > 0).
    deferred = manager.load(:deferred_old, media_type: :texture)
    deferred.mark_used(10)
    deferred.dispose

    # Newer entry is immediately releasable (last_used_timeline == 0).
    immediate = manager.load(:immediate_new, media_type: :texture)
    immediate.dispose

    # Loading a 3rd entry must evict :immediate_new first and keep :deferred_old cached.
    newest = manager.load(:newest, media_type: :texture)
    assert_equal [:immediate_new], released
    assert_equal 0, manager.stats[:release_pending]
    assert_equal :ready, deferred.state
    assert_equal 2, manager.stats[:cached]

    newest.dispose
    manager.shutdown
  end

  def test_reap_and_shutdown_continue_destroying_remaining_entries_on_release_error
    released = []
    loader = StubLoader.new(
      on_realize: ->(decoded, _ctx) { decoded[:source] },
      on_release: ->(res) {
        released << res
        raise RuntimeError, "release boom for #{res}" if res == :bad
      }
    )
    manager = Hayabusa::Resource::ResourceManager.new
    manager.register_loader(loader)

    # Verify reap destroys all entries even when the first release raises.
    h1 = manager.load(:bad, media_type: :texture)
    h1.mark_used(1)
    h1.dispose
    h2 = manager.load(:good_reap, media_type: :texture)
    h2.mark_used(1)
    h2.dispose
    manager.evict_unused

    err = assert_raises(RuntimeError) { manager.reap(1) }
    assert_match(/release boom for bad/, err.message)
    assert_equal %i[bad good_reap], released
    assert_equal :destroyed, h1.state
    assert_equal :destroyed, h2.state
    assert_equal 0, manager.stats[:release_pending]

    # Verify shutdown also destroys all remaining cached entries.
    released.clear
    m2 = Hayabusa::Resource::ResourceManager.new
    m2.register_loader(loader)
    s1 = m2.load(:bad, media_type: :texture)
    s2 = m2.load(:good_shutdown, media_type: :texture)
    s1.dispose
    s2.dispose

    err2 = assert_raises(RuntimeError) { m2.shutdown }
    assert_match(/release boom for bad/, err2.message)
    assert_equal %i[bad good_shutdown], released
    assert_equal :destroyed, s1.state
    assert_equal :destroyed, s2.state
  end

  def test_commit_sync_realized_checks_existing_entry_before_eviction
    released = []
    gate = Queue.new
    async_handle = nil
    manager = nil
    loader = StubLoader.new(
      gpu_bytes: 50,
      on_decode: ->(src, _opt) {
        gate.pop if src == :c && Thread.current != Thread.main
        src
      },
      on_realize: ->(decoded, _ctx) {
        if decoded == :c && async_handle.nil?
          # Simulate another load entering :loading after the initial cache miss.
          async_handle = manager.load_async(:c, media_type: :texture)
        end
        decoded
      },
      on_release: ->(res) { released << res }
    )
    manager = Hayabusa::Resource::ResourceManager.new(gpu_budget_bytes: 100, worker_threads: 1)
    manager.register_loader(loader)

    begin
      a = manager.load(:a, media_type: :texture)
      b = manager.load(:b, media_type: :texture)
      a.dispose
      b.dispose

      assert_raises(Hayabusa::Resource::ResourceError) do
        manager.load(:c, media_type: :texture)
      end

      # Existing unreferenced entries :a and :b must not be evicted on loading conflict.
      assert_equal [:c], released
      assert_equal 2, manager.stats[:cached]
      assert_equal 100, manager.stats[:gpu_bytes]

      manager.cancel_async(async_handle) if async_handle
    ensure
      gate << :done
      wait_and_drain(manager, expected: 1) if async_handle
      manager.shutdown
    end
  end

  private

  def wait_and_drain(manager, expected:, timeout: 2.0)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout
    total = 0
    while total < expected && Process.clock_gettime(Process::CLOCK_MONOTONIC) < deadline
      total += manager.drain_async
      Thread.pass if total < expected
    end
    total
  end
end
