# frozen_string_literal: true

RSpec.describe LensCore::Renderers do
  let(:json) { LensCore::Renderers::Json }
  let(:yaml) { LensCore::Renderers::Yaml }
  let(:human) { LensCore::Renderers::Human }

  %w[xml_report binary_report minimal_report].each do |name|
    describe "fixture #{name}" do
      let(:report) { load_report(name) }

      it "round-trips canonical JSON byte for byte" do
        expect(json.render(report).b).to eq(fixture("valid/#{name}.json"))
      end

      it "renders YAML that parses back to the same report, byte-stably" do
        text = yaml.render(report)

        expect(text.b).to eq(fixture("valid/#{name}.yaml"))
        expect(LensCore::Parsers::Yaml.parse(text)).to eq(report)
      end

      it "renders the human form shown in the fixture" do
        expect(human.render(report).b).to eq(fixture("valid/#{name}.txt"))
      end
    end
  end

  describe "all severities" do
    let(:report) { load_report("xml_report") }

    it "appear in every renderer, in input order" do
      {
        "json" => json.render(report).scan(/"severity": "(\w+)"/),
        "yaml" => yaml.render(report).scan(/severity: (\w+)/),
        "human" => human.render(report).scan(/^(error|warning|info)  /),
      }.each_value do |order|
        expect(order.flatten).to eq(%w[error warning info])
      end
    end

    it "gives the human summary line the derived counts" do
      expect(human.render(report))
        .to include("INVALID: 1 error, 1 warning, 1 info")
    end
  end

  describe "determinism" do
    it "renders the same bytes for equal reports built in different ways" do
      from_json = load_report("binary_report")
      from_yaml = load_report("binary_report", "yaml")

      expect([json, yaml, human].map { |r| r.render(from_json) })
        .to eq([json, yaml, human].map { |r| r.render(from_yaml) })
    end

    it "emits extension keys lexically regardless of input order" do
      doc = fixture_hash("valid/minimal_report.json")
        .merge("zz" => 1, "aa" => { "y" => 1, "b" => 2 })
      rendered = json.render(LensCore::Parsers::Json.parse(JSON.generate(doc)))

      expect(JSON.parse(rendered).keys.last(2)).to eq(%w[aa zz])
      expect(rendered).to include(%("aa": {\n    "b": 2,\n    "y": 1\n  }))
    end

    it "shows a timestamp only when the report carries one" do
      stamped = [json, yaml, human].map do |r|
        r.render(load_report("xml_report")).include?("2026-10-23T09:30:00Z")
      end
      bare = [json, yaml, human].map do |r|
        r.render(load_report("binary_report"))
      end

      expect(stamped).to all(be(true))
      expect(bare.join).not_to match(/timestamp|Checked at/)
    end
  end

  describe "locations" do
    it "survives parse and render with present coordinates only" do
      %w[xml_report binary_report].each do |name|
        original = fixture_hash("valid/#{name}.json")
        rendered = JSON.parse(json.render(load_report(name, "yaml")))

        expect(rendered["diagnostics"].filter_map { |d| d["location"] })
          .to eq(original["diagnostics"].filter_map { |d| d["location"] })
      end
    end

    it "does not write a coordinate into a location that lacked it" do
      text = human.render(load_report("binary_report"))

      expect(text).to include("at byte offset 128, record 3\n")
      expect(text).not_to include("length 0")
    end

    it "renders a coordinate-free location honestly" do
      diagnostic = LensCore::Diagnostic.new(
        severity: "info", kind: "k", requirement_id: "R", message: "m",
        location: LensCore::Location.binary
      )

      expect(human.render(build_report([diagnostic])))
        .to include("at (binary, no coordinates)")
    end
  end

  describe "text" do
    let(:message) { "café — \"quoted\" # not a comment: yes\nsecond line" }
    let(:report) do
      build_report([LensCore::Diagnostic.new(
        severity: "warning", kind: "k", requirement_id: "R", message: message,
      )])
    end

    it "keeps non-ASCII text and special characters through JSON and YAML" do
      from_json = LensCore::Parsers::Json.parse(json.render(report))
      from_yaml = LensCore::Parsers::Yaml.parse(yaml.render(report))

      expect([from_json, from_yaml].map { |r| r.diagnostics.first.message })
        .to eq([message, message])
    end

    it "indents every line of a multi-line message in the human form" do
      expect(human.render(report))
        .to include("  café — \"quoted\" # not a comment: yes\n  second line\n")
    end
  end

  describe "canonical text" do
    let(:ledger_document) do
      document = fixture_hash("valid/ledger_report.json")
      document["timestamp"] = "2026-10-23T09:30:00Z"
      document["coverage"] = {
        "unit" => "record", "counts" => {
          "Z" => { "infos" => 0, "warnings" => 1, "errors" => 0,
                   "checked" => 2, "seen" => 3 },
          "A" => { "seen" => 5, "checked" => 4, "errors" => 2,
                   "warnings" => 3, "infos" => 1 },
        }
      }
      document["diagnostics"][0].merge!(
        "remediation" => "Remove it.",
        "citations" => [{ "uri" => "urn:example", "label" => "Example" }],
        "context" => { "z" => 1, "a" => 2 },
      )

      document
    end

    it "normalizes message and remediation newlines and trailing whitespace" do
      diagnostic = LensCore::Diagnostic.new(
        severity: "info", kind: "k", requirement_id: "R",
        message: "first \t\r\n\r\nsecond\rthird\n",
        remediation: "one \r\ntwo\rthree\n"
      )

      expect(human.render(build_report([diagnostic])).b).to eq(<<~TEXT.b)
        n 1, profile p
        VALID: 0 errors, 0 warnings, 1 info

        info  R  (k)
          first

          second
          third
          fix: one
          fix: two
          fix: three
      TEXT
    end

    it "escapes controls while keeping Unicode and backslashes" do
      diagnostic = LensCore::Diagnostic.new(
        severity: "warning", kind: "k\nnext", requirement_id: "R\rX",
        message: "café\\path\u0000\t\e\u007f\u0085\u009f",
        remediation: "fix\bthis"
      )

      expect(human.render(build_report([diagnostic])).b).to eq(<<~'TEXT'.b)
        n 1, profile p
        VALID: 0 errors, 1 warning, 0 infos

        warning  R\u000dX  (k\u000anext)
          café\path\u0000\u0009\u001b\u007f\u0085\u009f
          fix: fix\u0008this
      TEXT
    end

    it "renders blank remediation lines as shown in the format specification" do
      diagnostics = ["  ", "x\n\ny"].map do |remediation|
        LensCore::Diagnostic.new(
          severity: "info", kind: "k", requirement_id: "R",
          message: "a", remediation: remediation
        )
      end
      text = human.render(build_report(diagnostics))
      fixes = text.lines.grep(/^  fix:/).join
      format = File.read(File.expand_path("../../docs/diagnostics-v1.adoc",
                                          __dir__))

      expect(fixes).to eq("  fix:\n  fix: x\n  fix:\n  fix: y\n")
      expect(format).to include("----\n#{fixes.lines.drop(1).join}----")
    end

    it "ends in one LF even when the final message has whitespace-only lines" do
      diagnostic = LensCore::Diagnostic.new(
        severity: "info", kind: "k", requirement_id: "R",
        message: "m\n \t\r\n\n"
      )

      expect(human.render(build_report([diagnostic])).b).to eq(<<~TEXT.b)
        n 1, profile p
        VALID: 0 errors, 0 warnings, 1 info

        info  R  (k)
          m
      TEXT
    end

    it "orders coverage names and counters and keeps ledger lines in place" do
      expect(human.render(LensCore::Report.from_h(ledger_document)).b)
        .to eq(<<~TEXT.b)
          example-converter 1.0.0, profile example-conversion
          Checked at 2026-10-23T09:30:00Z
          converted emf -> svg
          VALID: 0 errors, 1 warning, 0 infos
          coverage (record):
            A: seen=5, checked=4, errors=2, warnings=3, infos=1
            Z: seen=3, checked=2, errors=0, warnings=1, infos=0

          warning  conversion.unsupported-record  (conversion_loss)
            at byte offset 64, record 2
            An unsupported record was omitted from the output.
            disposition: dropped
            fix: Remove it.
            see: Example urn:example
            context: {"a":2,"z":1}
        TEXT
    end

    it "shows an empty coverage heading without extra blank lines" do
      document = build_report.to_h.merge(
        "coverage" => { "unit" => "element", "counts" => {} },
      )

      expect(human.render(LensCore::Report.from_h(document)).b).to eq(<<~TEXT.b)
        n 1, profile p
        VALID: 0 errors, 0 warnings, 0 infos
        coverage (element):
      TEXT
    end
  end
end
