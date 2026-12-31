# frozen_string_literal: true

module Hayabusa
  module Resource
    # Coordinates shared resource caching, reference counting, LRU budget eviction,
    # timeline-based deferred GPU release, and bounded background CPU decoding.
    #
    # Threading contract (docs/implementation-spec.md §4.3, §7.1):
    # - AssetLoader#decode may run on worker threads when worker_threads > 0.
    # - AssetLoader#realize and resource release callbacks run on the owner thread
    #   (via #load, #drain_async, #evict_unused, #reap, or #shutdown).
    class ResourceManager
      SHUTDOWN_SENTINEL = Object.new.freeze

      # @api private
      Entry = Struct.new(
        :key,
        :state,
        :resource,
        :cpu_bytes,
        :gpu_bytes,
        :release_proc,
        :ref_count,
        :last_used_timeline,
        :last_access,
        :error,
        :cancelled,
        keyword_init: true
      )

      def initialize(
        context: nil,
        cpu_budget_bytes: nil,
        gpu_budget_bytes: nil,
        worker_threads: 0,
        max_async_queue: 64
      )
        @context = context
        @cpu_budget_bytes = validate_optional_budget(cpu_budget_bytes, "cpu_budget_bytes")
        @gpu_budget_bytes = validate_optional_budget(gpu_budget_bytes, "gpu_budget_bytes")
        @worker_count = validate_integer_at_least(worker_threads, 0, "worker_threads")
        @max_async_queue = validate_integer_at_least(max_async_queue, 1, "max_async_queue")

        @mutex = Mutex.new
        @loaders = []
        @cache = {}
        @release_pending = []
        @access_clock = 0
        @in_flight_async = 0
        @shutdown = false

        @work_queue = nil
        @completion_queue = nil
        @workers = []
        start_workers if @worker_count > 0
      end

      def register_loader(loader)
        unless loader.respond_to?(:supports?) && loader.respond_to?(:decode) && loader.respond_to?(:realize)
          raise ArgumentError, "loader must respond to #supports?, #decode, and #realize"
        end

        @mutex.synchronize do
          @loaders << loader
        end
        self
      end

      # Synchronously resolves a shared resource handle. Cache hits reuse the
      # existing entry and bump its reference count and LRU timestamp.
      def load(source, media_type:, options: {})
        ensure_not_shutdown!
        norm_options = normalize_value(options || {})
        key = build_cache_key(source, media_type, norm_options)

        cached = @mutex.synchronize do
          entry = @cache[key]
          if entry
            if entry.state == :ready
              entry.ref_count += 1
              entry.last_access = next_access_tick
              entry
            elsif entry.state == :loading
              raise ResourceError, "Resource #{key.inspect} is already loading asynchronously"
            end
          end
        end
        return Handle.new(self, cached) if cached

        loader = find_loader(source, media_type)
        decoded = loader.decode(source, norm_options)
        realized = normalize_realized(loader.realize(decoded, @context))

        entry = commit_sync_realized(key, realized)
        Handle.new(self, entry)
      end

      # Initiates an asynchronous resource load.
      # When worker_threads == 0, decodes and realizes synchronously on the caller thread.
      def load_async(source, media_type:, options: {})
        ensure_not_shutdown!
        norm_options = normalize_value(options || {})
        key = build_cache_key(source, media_type, norm_options)

        existing = @mutex.synchronize do
          entry = @cache[key]
          if entry && (entry.state == :ready || entry.state == :loading)
            entry.ref_count += 1
            entry.last_access = next_access_tick
            entry
          end
        end
        return Handle.new(self, existing) if existing

        loader = find_loader(source, media_type)

        if @worker_count == 0
          return load(source, media_type: media_type, options: norm_options)
        end

        entry = @mutex.synchronize do
          if @in_flight_async >= @max_async_queue
            raise ResourceError, "Async load queue is full (limit: #{@max_async_queue})"
          end

          new_entry = Entry.new(
            key: key,
            state: :loading,
            resource: nil,
            cpu_bytes: 0,
            gpu_bytes: 0,
            release_proc: nil,
            ref_count: 1,
            last_used_timeline: 0,
            last_access: next_access_tick,
            error: nil,
            cancelled: false
          )
          @cache[key] = new_entry
          @in_flight_async += 1
          new_entry
        end

        @work_queue << { entry: entry, loader: loader, source: source, options: norm_options }
        Handle.new(self, entry)
      end

      # Cancels an in-flight async load request for this handle.
      # If other handles share the same loading entry, only this handle's reference
      # is released so remaining callers are unaffected.
      def cancel_async(handle)
        raise ArgumentError, "handle must be a Hayabusa::Resource::Handle" unless handle.is_a?(Handle)
        return false unless handle.owned_by?(self)
        return false if handle.disposed?

        entry = handle.entry
        @mutex.synchronize do
          return false unless entry.state == :loading

          if entry.ref_count > 1
            entry.ref_count -= 1
            handle.mark_disposed!
            return true
          end

          entry.ref_count = 0
          entry.cancelled = true
          entry.state = :destroyed
          @cache.delete(entry.key) if @cache[entry.key].equal?(entry)
          handle.mark_disposed!
          true
        end
      end

      # Realizes completed background decodes on the owner/main thread.
      # Returns the number of completion items processed.
      def drain_async(max_items: nil)
        unless max_items.nil?
          max_items = validate_integer_at_least(max_items, 0, "max_items")
        end
        return 0 if @completion_queue.nil? || max_items == 0

        processed = 0
        while max_items.nil? || processed < max_items
          item = pop_completion_nonblock
          break if item.nil?

          processed += 1
          process_async_completion(item)
        end
        processed
      end

      # Evicts all unreferenced (:ready and ref_count == 0) cached entries in LRU order.
      # Returns the number of evicted entries.
      def evict_unused
        to_release = []
        @mutex.synchronize do
          unused = @cache.values
            .select { |entry| entry.state == :ready && entry.ref_count == 0 }
            .sort_by(&:last_access)

          unused.each do |entry|
            @cache.delete(entry.key)
            to_release << entry
          end
        end

        run_all_capturing_first_error(to_release) { |entry| schedule_release(entry) }
        to_release.size
      end

      # Destroys deferred-release entries whose last_used_timeline <= completed_timeline_value.
      # Returns the number of destroyed entries.
      def reap(completed_timeline_value)
        validate_timeline_value!(completed_timeline_value)

        ready_to_destroy = []
        @mutex.synchronize do
          remaining = []
          @release_pending.each do |entry|
            if entry.last_used_timeline <= completed_timeline_value
              ready_to_destroy << entry
            else
              remaining << entry
            end
          end
          @release_pending = remaining
        end

        run_all_capturing_first_error(ready_to_destroy) { |entry| destroy_entry(entry) }
        ready_to_destroy.size
      end

      # Stops worker threads and releases all managed resources safely.
      def shutdown(completed_timeline_value: Float::INFINITY)
        validate_timeline_value!(completed_timeline_value)

        already_shutdown = @mutex.synchronize do
          if @shutdown
            true
          else
            @shutdown = true
            false
          end
        end
        return 0 if already_shutdown

        stop_workers
        discard_pending_completions

        to_release = @mutex.synchronize do
          entries = @cache.values
          @cache.clear
          entries
        end

        first_error = nil
        to_release.each do |entry|
          if entry.state == :ready
            begin
              schedule_release(entry)
            rescue StandardError => e
              first_error ||= e
            end
          else
            @mutex.synchronize do
              entry.cancelled = true
              entry.state = :destroyed
            end
          end
        end

        reaped = 0
        begin
          reaped = reap(completed_timeline_value)
        rescue StandardError => e
          first_error ||= e
        end

        raise first_error if first_error

        reaped
      end

      def stats
        @mutex.synchronize do
          cached = 0
          active_handles = 0
          cpu_bytes = 0
          gpu_bytes = 0

          @cache.each_value do |entry|
            active_handles += entry.ref_count if entry.state == :ready || entry.state == :loading
            if entry.state == :ready
              cached += 1
              cpu_bytes += entry.cpu_bytes
              gpu_bytes += entry.gpu_bytes
            end
          end

          @release_pending.each do |entry|
            cpu_bytes += entry.cpu_bytes
            gpu_bytes += entry.gpu_bytes
          end

          {
            cached: cached,
            active_handles: active_handles,
            release_pending: @release_pending.size,
            cpu_bytes: cpu_bytes,
            gpu_bytes: gpu_bytes
          }.freeze
        end
      end

      # @api private
      def release_handle_entry(entry)
        @mutex.synchronize do
          entry.ref_count -= 1 if entry.ref_count > 0
          entry.last_access = next_access_tick if entry.ref_count == 0
        end
      end

      # @api private
      def mark_entry_used(entry, timeline_value)
        @mutex.synchronize do
          if timeline_value > entry.last_used_timeline
            entry.last_used_timeline = timeline_value
          end
        end
      end

      private

      def start_workers
        @work_queue = Queue.new
        @completion_queue = Queue.new
        @worker_count.times do
          @workers << Thread.new { worker_loop }
        end
      end

      def stop_workers
        return if @workers.empty?

        @workers.size.times { @work_queue << SHUTDOWN_SENTINEL }
        @workers.each(&:join)
        @workers.clear
      end

      def worker_loop
        loop do
          job = @work_queue.pop
          break if job.equal?(SHUTDOWN_SENTINEL)

          entry = job[:entry]
          if @mutex.synchronize { entry.cancelled }
            @completion_queue << { entry: entry, loader: job[:loader], decoded: nil, error: nil }
            next
          end

          begin
            decoded = job[:loader].decode(job[:source], job[:options])
            @completion_queue << { entry: entry, loader: job[:loader], decoded: decoded, error: nil }
          rescue StandardError => e
            @completion_queue << { entry: entry, loader: job[:loader], decoded: nil, error: e }
          end
        end
      end

      def pop_completion_nonblock
        @completion_queue.pop(true)
      rescue ThreadError
        nil
      end

      def discard_pending_completions
        return if @completion_queue.nil?

        while (item = pop_completion_nonblock)
          entry = item[:entry]
          @mutex.synchronize do
            @in_flight_async -= 1 if @in_flight_async > 0
            entry.cancelled = true
            entry.state = :destroyed
          end
        end
      end

      def process_async_completion(item)
        entry = item[:entry]
        loader = item[:loader]

        skip = @mutex.synchronize do
          @in_flight_async -= 1 if @in_flight_async > 0
          if entry.cancelled || entry.ref_count == 0
            entry.state = :destroyed
            @cache.delete(entry.key) if @cache[entry.key].equal?(entry)
            true
          else
            false
          end
        end
        return if skip

        if item[:error]
          fail_entry(entry, item[:error])
          return
        end

        begin
          realized = normalize_realized(loader.realize(item[:decoded], @context))
        rescue StandardError => e
          fail_entry(entry, e)
          return
        end

        cancelled_during_realize = @mutex.synchronize do
          if entry.cancelled || entry.ref_count == 0
            entry.state = :destroyed
            @cache.delete(entry.key) if @cache[entry.key].equal?(entry)
            true
          else
            false
          end
        end
        if cancelled_during_realize
          invoke_release_proc(realized[:release_proc], realized[:resource])
          return
        end

        begin
          to_release = make_room_for(realized[:cpu_bytes], realized[:gpu_bytes])
        rescue BudgetExceededError => e
          invoke_release_proc(realized[:release_proc], realized[:resource])
          fail_entry(entry, e)
          return
        end

        to_release.each { |evicted| schedule_release(evicted) }

        cancelled_after_realize = @mutex.synchronize do
          if entry.cancelled || entry.ref_count == 0
            entry.state = :destroyed
            @cache.delete(entry.key) if @cache[entry.key].equal?(entry)
            true
          else
            entry.resource = realized[:resource]
            entry.cpu_bytes = realized[:cpu_bytes]
            entry.gpu_bytes = realized[:gpu_bytes]
            entry.release_proc = realized[:release_proc]
            entry.state = :ready
            entry.last_access = next_access_tick
            false
          end
        end

        if cancelled_after_realize
          invoke_release_proc(realized[:release_proc], realized[:resource])
        end
      end

      def commit_sync_realized(key, realized)
        action, entry = @mutex.synchronize { resolve_existing_locked(key) }
        return finish_duplicate_commit(key, realized, action, entry) if action

        to_release = make_room_for(realized[:cpu_bytes], realized[:gpu_bytes])
        to_release.each { |evicted| schedule_release(evicted) }

        action, committed = @mutex.synchronize do
          existing_action, existing_entry = resolve_existing_locked(key)
          if existing_action
            [existing_action, existing_entry]
          else
            new_entry = Entry.new(
              key: key,
              state: :ready,
              resource: realized[:resource],
              cpu_bytes: realized[:cpu_bytes],
              gpu_bytes: realized[:gpu_bytes],
              release_proc: realized[:release_proc],
              ref_count: 1,
              last_used_timeline: 0,
              last_access: next_access_tick,
              error: nil,
              cancelled: false
            )
            @cache[key] = new_entry
            [nil, new_entry]
          end
        end
        return finish_duplicate_commit(key, realized, action, committed) if action

        committed
      rescue BudgetExceededError
        invoke_release_proc(realized[:release_proc], realized[:resource])
        raise
      end

      def resolve_existing_locked(key)
        existing = @cache[key]
        if existing&.state == :ready
          existing.ref_count += 1
          existing.last_access = next_access_tick
          [:reuse_ready, existing]
        elsif existing&.state == :loading
          [:loading_conflict, nil]
        end
      end

      def finish_duplicate_commit(key, realized, action, entry)
        invoke_release_proc(realized[:release_proc], realized[:resource])
        if action == :loading_conflict
          raise ResourceError, "Resource #{key.inspect} is already loading asynchronously"
        end

        entry
      end

      # Evicts unreferenced cached entries in LRU order until cpu_bytes/gpu_bytes
      # fit within configured budgets. Immediately-releasable entries are evicted
      # before deferred-release entries. Never evicts referenced (ref_count > 0) entries.
      def make_room_for(cpu_bytes, gpu_bytes)
        evicted = []
        @mutex.synchronize do
          used_cpu, used_gpu = current_usage_locked
          if within_budget?(used_cpu + cpu_bytes, used_gpu + gpu_bytes)
            return evicted
          end

          immediate, deferred = @cache.values
            .select { |entry| entry.state == :ready && entry.ref_count == 0 }
            .sort_by(&:last_access)
            .partition { |entry| entry.last_used_timeline == 0 }

          (immediate + deferred).each do |candidate|
            break if within_budget?(used_cpu + cpu_bytes, used_gpu + gpu_bytes)

            @cache.delete(candidate.key)
            evicted << candidate
            # Only entries that can be released immediately reduce usage right away.
            # Deferred entries remain accounted for in @release_pending until #reap.
            if candidate.last_used_timeline == 0
              used_cpu -= candidate.cpu_bytes
              used_gpu -= candidate.gpu_bytes
            end
          end

          unless within_budget?(used_cpu + cpu_bytes, used_gpu + gpu_bytes)
            # Restore candidates so a failed load does not silently drop cached entries.
            evicted.each { |candidate| @cache[candidate.key] = candidate }
            raise BudgetExceededError,
              "Resource (#{cpu_bytes} CPU / #{gpu_bytes} GPU bytes) exceeds configured budget"
          end
        end

        evicted
      end

      def current_usage_locked
        cpu = 0
        gpu = 0
        @cache.each_value do |entry|
          next unless entry.state == :ready

          cpu += entry.cpu_bytes
          gpu += entry.gpu_bytes
        end
        @release_pending.each do |entry|
          cpu += entry.cpu_bytes
          gpu += entry.gpu_bytes
        end
        [cpu, gpu]
      end

      def within_budget?(cpu_total, gpu_total)
        return false if @cpu_budget_bytes && cpu_total > @cpu_budget_bytes
        return false if @gpu_budget_bytes && gpu_total > @gpu_budget_bytes

        true
      end

      def schedule_release(entry)
        defer = @mutex.synchronize do
          if entry.last_used_timeline > 0
            entry.state = :release_pending
            @release_pending << entry
            true
          else
            false
          end
        end

        destroy_entry(entry) unless defer
      end

      def destroy_entry(entry)
        invoke_release_proc(entry.release_proc, entry.resource)
      ensure
        @mutex.synchronize do
          entry.state = :destroyed
          entry.resource = nil
          entry.release_proc = nil
          entry.cpu_bytes = 0
          entry.gpu_bytes = 0
        end
      end

      def run_all_capturing_first_error(items)
        first_error = nil
        items.each do |item|
          begin
            yield item
          rescue StandardError => e
            first_error ||= e
          end
        end
        raise first_error if first_error
      end

      def fail_entry(entry, error)
        @mutex.synchronize do
          entry.error = error
          entry.state = :failed
          @cache.delete(entry.key) if @cache[entry.key].equal?(entry)
        end
      end

      def invoke_release_proc(release_proc, resource)
        return if release_proc.nil?

        if release_proc.arity == 0
          release_proc.call
        else
          release_proc.call(resource)
        end
      end

      def find_loader(source, media_type)
        candidates = @mutex.synchronize { @loaders.dup }
        loader = candidates.find { |candidate| candidate.supports?(source, media_type) }
        unless loader
          raise LoaderNotFoundError, "No loader supports source=#{source.inspect}, media_type=#{media_type.inspect}"
        end

        loader
      end

      def normalize_realized(result)
        if result.is_a?(Hash) && result.key?(:resource)
          resource = result[:resource]
          cpu_bytes = validate_byte_count(result.fetch(:cpu_bytes, 0), "cpu_bytes")
          gpu_bytes = validate_byte_count(result.fetch(:gpu_bytes, 0), "gpu_bytes")
          release_proc = result[:release]
          if !release_proc.nil? && !release_proc.respond_to?(:call)
            raise ArgumentError, "realize :release must respond to #call"
          end
        else
          resource = result
          cpu_bytes = resource.respond_to?(:cpu_bytes) ? validate_byte_count(resource.cpu_bytes, "cpu_bytes") : 0
          gpu_bytes = resource.respond_to?(:gpu_bytes) ? validate_byte_count(resource.gpu_bytes, "gpu_bytes") : 0
          release_proc =
            if resource.respond_to?(:release)
              ->(res) { res.release }
            elsif resource.respond_to?(:dispose)
              ->(res) { res.dispose }
            end
        end

        { resource: resource, cpu_bytes: cpu_bytes, gpu_bytes: gpu_bytes, release_proc: release_proc }
      end

      def build_cache_key(source, media_type, normalized_options)
        [canonical_source(source), media_type, normalized_options].freeze
      end

      def canonical_source(source)
        return source unless source.is_a?(String)
        return source if source.include?("://")

        File.expand_path(source)
      end

      def normalize_value(value)
        case value
        when Hash
          value.sort_by { |k, _| [k.class.name, k.to_s] }.each_with_object({}) do |(k, v), out|
            out[k] = normalize_value(v)
          end.freeze
        when Array
          value.map { |v| normalize_value(v) }.freeze
        when String
          value.frozen? ? value : value.dup.freeze
        else
          value
        end
      end

      def next_access_tick
        @access_clock += 1
      end

      def ensure_not_shutdown!
        @mutex.synchronize do
          raise ResourceError, "ResourceManager has been shut down" if @shutdown
        end
      end

      def validate_optional_budget(value, name)
        return nil if value.nil?

        validate_byte_count(value, name)
      end

      def validate_byte_count(value, name)
        unless value.is_a?(Integer) && value >= 0
          raise ArgumentError, "#{name} must be a non-negative Integer"
        end

        value
      end

      def validate_integer_at_least(value, minimum, name)
        unless value.is_a?(Integer) && value >= minimum
          raise ArgumentError, "#{name} must be an Integer >= #{minimum}"
        end

        value
      end

      def validate_timeline_value!(value)
        return if value == Float::INFINITY
        return if value.is_a?(Integer) && value >= 0

        raise ArgumentError, "completed_timeline_value must be a non-negative Integer or Float::INFINITY"
      end
    end
  end
end
