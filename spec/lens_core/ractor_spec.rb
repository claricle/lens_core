# frozen_string_literal: true

require "spec_helper"

# The report both the main Ractor and a worker Ractor render, so the two
# renders can be compared. A method rather than a helper in the example group:
# a Ractor.new block cannot reach the example context, but it can call a
# method defined here.
def ractor_sample_report
  LensCore::Report.new(
    producer: LensCore::Producer.new(name: "tool", version: "1.2.3"),
    profile: LensCore::Profile.new(id: "profile-1"),
    valid: false,
    diagnostics: [
      LensCore::Diagnostic.new(
        severity: "error", kind: "unsupported_element",
        requirement_id: "REQ-001", message: "not allowed",
        location: LensCore::Location.xml(line: 3, column: 5, path: "/svg/foo")
      ),
    ],
  )
end

# The context architecture. lens_core keeps no per-Ractor state: every
# module-level value — the location fields, the human renderer's coordinates,
# the shipped schema path — is GLOBAL READ-ONLY content, built once and
# deep-frozen so that any Ractor can read it and build its own reports.
#
# A Ractor.new block cannot reference the example context, so the gem's
# constants are spelled out inside the blocks.
# rubocop:disable-next RSpec/DescribeClass
RSpec.describe "LensCore context architecture" do
  # Every constant reachable from LensCore: nested modules are walked, and a
  # non-module value must be shareable.
  def unshareable_constants(namespace, seen = [], flagged = [])
    namespace.constants(false).each do |name|
      value = namespace.const_get(name, false)
      unless value.is_a?(Module) && value.name.to_s.start_with?("LensCore")
        flagged << "#{namespace}::#{name}" unless Ractor.shareable?(value)
        next
      end
      next if seen.include?(value)

      seen << value
      unshareable_constants(value, seen, flagged)
    end
    flagged
  end

  describe "module-level content (GLOBAL READ-ONLY)" do
    it "publishes every constant deep-frozen and shareable" do
      expect(unshareable_constants(LensCore)).to be_empty
    end

    it "freezes the tables a report is built and rendered from" do
      expect(LensCore::Location::FIELDS).to be_frozen
      expect(LensCore::Location::FIELDS.values).to all(be_frozen)
      expect(LensCore::Renderers::Human::PLACES).to be_frozen
      expect(LensCore::Schema::PATH).to be_frozen
    end

    it "leaves no module holding class-level instance variables" do
      holders = ObjectSpace.each_object(Module).select do |mod|
        mod.name.to_s.start_with?("LensCore") && !mod.instance_variables.empty?
      end

      expect(holders).to be_empty
    end
  end

  describe "report model in a worker Ractor" do
    it "renders the same JSON, YAML and human text as the main Ractor" do
      renderers = [LensCore::Renderers::Json, LensCore::Renderers::Yaml,
                   LensCore::Renderers::Human]
      main = renderers.map { |renderer| renderer.render(ractor_sample_report) }
      worker = ractor_result(Ractor.new do
        [LensCore::Renderers::Json, LensCore::Renderers::Yaml,
         LensCore::Renderers::Human].map do |renderer|
          renderer.render(ractor_sample_report)
        end
      end)

      expect(worker).to eq(main)
    end

    it "round-trips a report through the parser in a worker Ractor" do
      summary = ractor_result(Ractor.new do
        json = LensCore::Renderers::Json.render(ractor_sample_report)
        LensCore::Parsers::Json.parse(json).summary
      end)

      expect(summary).to eq("errors" => 1, "warnings" => 0, "infos" => 0)
    end

    it "reads the shipped schema in a worker Ractor" do
      version = ractor_result(Ractor.new do
        LensCore::Schema.document.fetch("properties")
                           .fetch("schema_version").fetch("const")
      end)

      expect(version).to eq(LensCore::SCHEMA_VERSION)
    end
  end
end
