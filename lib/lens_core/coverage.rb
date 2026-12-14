# frozen_string_literal: true

module LensCore
  # Named coverage counters for a report's profile.
  class Coverage < Node
    MEMBERS = %w[unit counts].freeze

    attr_reader :unit, :counts

    def self.from_h(hash)
      known, extra = split(hash)
      new(unit: known["unit"], counts: known["counts"], extensions: extra)
    end

    def initialize(unit:, counts:, extensions: {})
      @unit = Validation.string(unit, "unit")
      @counts = Validation.coverage_counts(counts)
      super(extensions: extensions)
      freeze
    end

    # Older readers sort the entire coverage object as an extension value.
    def to_h
      super.sort_by { |key, _| key.b }.to_h
    end

    # Accumulates events and produces independent immutable snapshots.
    class Tally
      SEVERITY_COUNTERS = {
        "error" => "errors", "warning" => "warnings", "info" => "infos"
      }.freeze

      def initialize(unit:)
        @unit = Validation.string(unit, "unit")
        @counts = Hash.new do |counts, name|
          counts[name] = Validation::COVERAGE_COUNTERS.to_h { |key| [key, 0] }
        end
      end

      def seen(name)
        increment(name, "seen")
      end

      def checked(name)
        increment(name, "checked")
      end

      def record(name, severity)
        severity = Validation.one_of(severity, SEVERITY_COUNTERS.keys,
                                     "severity")
        increment(name, SEVERITY_COUNTERS.fetch(severity))
      end

      def to_coverage
        Coverage.new(unit: @unit, counts: @counts)
      end

      private

      def increment(name, counter)
        name = Validation.string(name, "counts", allow_empty: true)
        @counts[name][counter] += 1
      end
    end

    private

    def standard_members
      { "counts" => counts, "unit" => unit }
    end
  end
end
