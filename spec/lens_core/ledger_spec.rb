# frozen_string_literal: true

RSpec.describe "conversion ledgers" do # rubocop:disable RSpec/DescribeClass
  let(:document) { fixture_hash("valid/ledger_report.json") }
  let(:conversion) do
    LensCore::Conversion.new(source_format: "emf", target_format: "svg")
  end
  let(:diagnostic) do
    LensCore::Diagnostic.new(
      severity: "warning", kind: "conversion_loss",
      requirement_id: "conversion.unsupported-record",
      message: "An unsupported record was omitted from the output.",
      location: LensCore::Location.binary(byte_offset: 64, record_index: 2),
      disposition: "dropped"
    )
  end
  let(:report) do
    LensCore::Report.new(
      producer: LensCore::Producer.new(name: "example-converter",
                                       version: "1.0.0"),
      profile: LensCore::Profile.new(id: "example-conversion"), valid: true,
      diagnostics: [diagnostic], conversion: conversion
    )
  end

  it "builds the canonical ledger fixture with dedicated members" do
    expect(LensCore::Renderers::Json.render(report).b)
      .to eq(fixture("valid/ledger_report.json"))
    expect(report.conversion).to eq(conversion)
    expect(report.diagnostics.first.disposition).to eq("dropped")
    expect(report.extensions).to be_empty
    expect(diagnostic.extensions).to be_empty
  end

  it "has immutable value semantics" do
    source = +"emf"
    value = LensCore::Conversion.new(source_format: source,
                                     target_format: "svg")
    source.replace("changed")

    expect(value).to eq(conversion)
    expect(value.hash).to eq(conversion.hash)
    expect(value).to be_frozen
    expect(value.source_format).to be_frozen
    expect(value.target_format).to be_frozen
    expect(LensCore::Conversion.from_h(value.to_h)).to eq(value)
  end

  it "keeps a disposition immutable without freezing caller input" do
    disposition = +"preserved"
    value = LensCore::Diagnostic.from_h(
      document["diagnostics"][0].merge("disposition" => disposition),
    )
    disposition.replace("changed")

    expect(value.disposition).to eq("preserved")
    expect(value.disposition).to be_frozen
  end

  invalid_dispositions = [nil, "lost", "", false, 1, [], {}]
  invalid_conversions = [nil, false, [], "emf -> svg"]
  format_members = %w[source_format target_format]
  invalid_formats = [nil, "", false, 1, []]

  %w[Json Yaml].each do |format|
    describe format do
      let(:renderer) { LensCore::Renderers.const_get(format) }

      define_method(:parse_document) do
        text = format == "Json" ? JSON.generate(document) : YAML.dump(document)
        LensCore::Parsers.const_get(format).parse(text)
      end

      it "round-trips the ledger byte for byte" do
        text = renderer.render(report)
        parsed = LensCore::Parsers.const_get(format).parse(text)

        expect(parsed).to eq(report)
        expect(renderer.render(parsed).b).to eq(text.b)
        expect(LensCore::Renderers::Json.render(parsed).b)
          .to eq(fixture("valid/ledger_report.json"))
      end

      invalid_dispositions.each do |bad|
        it "rejects disposition #{bad.inspect} with its diagnostic path" do
          document["diagnostics"][0]["disposition"] = bad

          expect do
            parse_document
          end.to raise_error(LensCore::SchemaError) { |error|
                   expect(error.path).to eq(["diagnostics", 0,
                                             "disposition"])
                   expect(error.message)
                     .to include("diagnostics[0].disposition:")
                 }
        end
      end

      invalid_conversions.each do |bad|
        it "rejects conversion #{bad.inspect} with its report path" do
          document["conversion"] = bad

          expect do
            parse_document
          end.to raise_error(LensCore::SchemaError) { |error|
                   expect(error.path).to eq(["conversion"])
                 }
        end
      end

      format_members.each do |member|
        invalid_formats.each do |bad|
          it "rejects #{member} #{bad.inspect} with its conversion path" do
            document["conversion"][member] = bad

            expect do
              parse_document
            end.to raise_error(LensCore::SchemaError) { |error|
                     expect(error.path).to eq(["conversion", member])
                   }
          end
        end

        it "requires #{member}" do
          document["conversion"].delete(member)

          expect do
            parse_document
          end.to raise_error(LensCore::SchemaError) { |error|
                   expect(error.path).to eq(["conversion", member])
                 }
        end
      end
    end
  end

  describe "optional and independent members" do
    it "omits both members when absent" do
      bare = load_report("binary_report")

      expect(bare.conversion).to be_nil
      expect(bare.to_h).not_to have_key("conversion")
      expect(bare.diagnostics.first.disposition).to be_nil
      expect(bare.diagnostics.first.to_h).not_to have_key("disposition")
    end

    %w[dropped approximated substituted preserved].each do |disposition|
      it "accepts #{disposition} without conversion or a special kind" do
        document.delete("conversion")
        document["diagnostics"][0].merge!("disposition" => disposition,
                                          "kind" => "custom_kind")
        parsed = LensCore::Report.from_h(document)

        expect(parsed.diagnostics.first.disposition).to eq(disposition)
        expect(parsed.valid).to be(true)
        expect(parsed.summary).to eq(document["summary"])
      end
    end

    it "allows conversion without disposition" do
      document["diagnostics"][0].delete("disposition")

      expect(LensCore::Report.from_h(document).conversion).to eq(conversion)
    end

    it "rejects a non-model conversion in a Ruby report" do
      [false, {}, "emf"].each do |bad|
        expect do
          LensCore::Report.new(
            producer: report.producer, profile: report.profile,
            valid: true, conversion: bad
          )
        end.to raise_error(LensCore::SchemaError, /conversion: must be a LensCore::Conversion/)
      end
    end
  end

  describe "old-reader compatibility" do
    # Reproduce the original Node serializer: fixed standard members followed
    # by recursively sorted extensions, without the new model's ordering code.
    def legacy_node(standard, extensions)
      klass = Class.new(LensCore::Node) do
        define_singleton_method(:members) { standard.keys }
        define_method(:standard_members) { standard }
        private :standard_members
      end
      klass.new(extensions: extensions)
    end

    it "renders JSON and YAML byte-identically through the old-reader path" do
      extra = { "z_note" => nil,
                "a_note" => { "z" => [{ "b" => 1, "a" => 2 }] } }
      document.merge!(extra)
      document["diagnostics"][0].merge!(extra)
      document["conversion"].merge!(extra)
      finding = document["diagnostics"][0]
      old_finding = legacy_node(finding.except("disposition", *extra.keys),
                                extra.merge("disposition" => "dropped"))
      old_report = legacy_node(
        document.except("conversion", *extra.keys)
          .merge("diagnostics" => [old_finding.to_h]),
        extra.merge("conversion" => document["conversion"]),
      )
      parsed = LensCore::Report.from_h(document)

      [LensCore::Renderers::Json, LensCore::Renderers::Yaml].each do |renderer|
        expect(renderer.render(parsed).b).to eq(renderer.render(old_report).b)
      end
    end
  end

  describe "human rendering" do
    it "shows the conversion header and diagnostic disposition" do
      expect(LensCore::Renderers::Human.render(report)).to eq(<<~TEXT)
        example-converter 1.0.0, profile example-conversion
        converted emf -> svg
        VALID: 0 errors, 1 warning, 0 infos

        warning  conversion.unsupported-record  (conversion_loss)
          at byte offset 64, record 2
          An unsupported record was omitted from the output.
          disposition: dropped
      TEXT
    end
  end
end
