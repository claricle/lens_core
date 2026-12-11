# frozen_string_literal: true

module LensCore
  # Source and target formats for a conversion ledger.
  class Conversion < Node
    MEMBERS = %w[source_format target_format].freeze

    attr_reader :source_format, :target_format

    def self.from_h(hash)
      known, extra = split(hash)
      new(source_format: known["source_format"],
          target_format: known["target_format"], extensions: extra)
    end

    def initialize(source_format:, target_format:, extensions: {})
      @source_format = Validation.string(source_format, "source_format")
      @target_format = Validation.string(target_format, "target_format")
      super(extensions: extensions)
      freeze
    end

    # Older readers sort the entire conversion object as an extension value.
    def to_h
      super.sort_by { |key, _| key.b }.to_h
    end

    private

    def standard_members
      { "source_format" => source_format, "target_format" => target_format }
    end
  end
end
