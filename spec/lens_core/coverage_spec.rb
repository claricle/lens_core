# frozen_string_literal: true

RSpec.describe LensCore::Coverage do
  let(:fixture_name) { "valid/coverage_report.json" }
  let(:document) { fixture_hash(fixture_name) }

  def build_tally(names)
    tally = LensCore::Coverage::Tally.new(unit: "chunk")
    names.each do |name|
      tally.seen(name)
      tally.checked(name)
    end
    tally.seen("DATA")
    tally.seen("DATA")
    tally.checked("DATA")
    tally.record("DATA", :warning)
    tally.record("DATA", "info")
    tally.record("DATA", "error")
    tally
  end

  def report_with(coverage)
    original = load_report("coverage_report")
    LensCore::Report.new(producer: original.producer, profile: original.profile,
                         valid: original.valid, coverage: coverage)
  end

  it "takes an immutable snapshot of all five counters" do
    tally = build_tally(%w[DATA HEADER])
    coverage = tally.to_coverage
    tally.seen("DATA")

    expect(coverage.to_h).to eq(document.fetch("coverage"))
    expect(coverage).to be_frozen
    expect(coverage.counts).to be_frozen
    expect(coverage.counts.fetch("DATA")).to be_frozen
    expect(tally.to_coverage.counts.dig("DATA", "seen")).to eq(4)
  end

  %i[Json Yaml].each do |format|
    it "keeps #{format} bytes across round trips and tally insertion orders" do
      renderer = LensCore::Renderers.const_get(format)
      parser = LensCore::Parsers.const_get(format)
      report = report_with(build_tally(%w[DATA HEADER]).to_coverage)
      reordered = report_with(build_tally(%w[HEADER DATA]).to_coverage)
      bytes = renderer.render(report)

      expect(bytes).to eq(renderer.render(reordered))
      expect(renderer.render(parser.parse(bytes))).to eq(bytes)
      expect(parser.parse(bytes).coverage).to eq(report.coverage)
    end
  end

  it "renders the canonical fixture directly from a tally" do
    report = report_with(build_tally(%w[HEADER DATA]).to_coverage)

    expect(LensCore::Renderers::Json.render(report).b)
      .to eq(fixture(fixture_name))
  end

  it "locates checked greater than seen on the report's named counter" do
    document["coverage"]["counts"]["DATA"]["checked"] = 4

    expect { LensCore::Parsers::Json.parse(JSON.generate(document)) }
      .to raise_error(LensCore::SchemaError) do |error|
        expect(error.path).to eq(%w[coverage counts DATA checked])
        expect(error.detail).to eq("must be <= seen")
      end
  end

  it "rejects a tally snapshot with more checks than units seen" do
    tally = LensCore::Coverage::Tally.new(unit: "chunk")
    tally.checked("DATA")

    expect { tally.to_coverage }
      .to raise_error(LensCore::SchemaError, /counts.DATA.checked/)
  end

  { "unknown" => 0, "checked" => nil, "errors" => -1,
    "warnings" => 0.5, "infos" => "0" }.each do |counter, value|
    it "rejects #{counter} set to #{value.inspect}" do
      wire = document.fetch("coverage")
      wire["counts"]["DATA"][counter] = value

      expect { described_class.from_h(wire) }
        .to raise_error(LensCore::SchemaError) do |error|
          expect(error.path).to eq(["counts", "DATA", counter])
        end
    end
  end

  it "rejects a missing counter without defaulting to zero" do
    wire = document.fetch("coverage")
    wire["counts"]["DATA"].delete("infos")

    expect { described_class.from_h(wire) }
      .to raise_error(LensCore::SchemaError, /counts.DATA.infos/)
  end
end
