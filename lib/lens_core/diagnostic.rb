# frozen_string_literal: true

module LensCore
  # One finding. `kind` is an open vocabulary: producers may introduce new
  # values, consumers must tolerate ones they do not know.
  class Diagnostic < Node
    SEVERITIES = %w[error warning info].freeze
    DISPOSITIONS = %w[dropped approximated substituted preserved].freeze
    MEMBERS = %w[severity kind requirement_id message citations remediation
                 context location disposition].freeze

    attr_reader(*MEMBERS.map(&:to_sym))

    def self.from_h(hash)
      known, extra = split(hash)
      new(
        severity: known["severity"], kind: known["kind"],
        requirement_id: known["requirement_id"], message: known["message"],
        remediation: known["remediation"], context: known.fetch("context", {}),
        disposition: known["disposition"],
        citations: Citation.list_from_h(known.fetch("citations", [])),
        location: location_from(known["location"]), extensions: extra
      )
    end

    def self.location_from(value)
      return nil if value.nil?

      Location.from_h(value)
    rescue SchemaError => e
      raise e.within("location")
    end
    private_class_method :location_from

    def initialize(severity:, kind:, requirement_id:, message:, citations: [],
                   remediation: nil, context: {}, location: nil,
                   disposition: nil, extensions: {})
      initialize_finding(severity, kind, requirement_id, message)
      @citations = Citation.check_list(citations)
      @remediation = Validation.optional_string(remediation, "remediation")
      @context = Validation.context(context)
      @location = check_location(location)
      @disposition = check_disposition(disposition)
      super(extensions: extensions)
      freeze
    end

    SEVERITIES.each do |name|
      define_method(:"#{name}?") { severity == name }
    end

    # Additive v1 members share the sorted extension tail for old readers.
    def to_h
      wire = super
      tail = extensions.merge(wire.slice("disposition"))
      wire.except(*tail.keys).merge(tail.sort_by { |key, _| key.b }.to_h)
    end

    private

    def initialize_finding(severity, kind, requirement_id, message)
      @severity = Validation.one_of(severity, SEVERITIES, "severity")
      @kind = Validation.string(kind, "kind")
      @requirement_id = Validation.string(requirement_id, "requirement_id")
      @message = Validation.string(message, "message")
    end

    def check_disposition(value)
      return nil if value.nil?

      Validation.one_of(value, DISPOSITIONS, "disposition").dup.freeze
    end

    def check_location(location)
      return location if location.nil? || location.is_a?(Location)

      Validation.fail_at("must be a LensCore::Location", "location")
    end

    def standard_members
      MEMBERS.to_h { |name| [name, public_send(name)] }.merge(
        "citations" => citations.map(&:to_h), "location" => location&.to_h,
      )
    end
  end
end
