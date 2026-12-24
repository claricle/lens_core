# frozen_string_literal: true

require "json"

module LensCore
  module Renderers
    # Report -> plain text for people. No colour, no terminal control codes,
    # no wrapping: the same report always yields the same text.
    #
    #   svg-lens 0.2.4, profile example-profile
    #   INVALID: 1 error, 1 warning, 1 info
    #
    #   error  REQ-001  (unsupported_element)
    #     at line 3, column 5, /svg/foo
    #     <message>
    #     fix: <remediation>
    #     see: <label> <uri>
    #     context: {"key":"value"}
    module Human
      # How each coordinate reads, in display order.
      #
      # GLOBAL READ-ONLY: deep-frozen with Ractor.make_shareable — a plain
      # +freeze+ leaves the pairs inside mutable, and therefore unshareable.
      PLACES = Ractor.make_shareable(
        {
          "xml" => [["line", "line "], ["column", "column "], ["path", ""]],
          "binary" => [
            ["byte_offset", "byte offset "],
            ["byte_length", "length "],
            ["record_index", "record "],
            ["record_type", ""],
          ],
        },
      )

      COVERAGE_COUNTERS = %w[seen checked errors warnings infos].freeze

      module_function

      def render(report)
        lines = header(report)
        report.diagnostics.each { |d| lines.push("", *entry(d)) }
        lines.map! { |line| canonical_line(line) }
        lines.pop while lines.last == ""
        "#{lines.join("\n")}\n"
      end

      def header(report)
        ["#{report.producer.name} #{report.producer.version}, " \
         "profile #{report.profile.id}",
         *("Checked at #{report.to_h['timestamp']}" if report.timestamp),
         *conversion_line(report.conversion),
         verdict(report),
         *coverage_lines(report.coverage)]
      end

      def conversion_line(conversion)
        return [] unless conversion

        ["converted #{conversion.source_format} -> #{conversion.target_format}"]
      end

      def coverage_lines(coverage)
        return [] unless coverage

        rows = coverage.counts.sort_by do |name, _|
          name.b
        end.map do |name, counts|
          counters = COVERAGE_COUNTERS.map do |key|
            "#{key}=#{counts.fetch(key)}"
          end
          "  #{name}: #{counters.join(', ')}"
        end
        ["coverage (#{coverage.unit}):", *rows]
      end

      def canonical_line(line)
        line.sub(/[ \t]+\z/, "").gsub(/[\u0000-\u001f\u007f-\u009f]/) do |char|
          format('\\u%04x', char.ord)
        end
      end

      def verdict(report)
        counts = report.summary.map do |key, count|
          noun = key.delete_suffix("s")
          "#{count} #{noun}#{'s' unless count == 1}"
        end
        "#{report.valid ? 'VALID' : 'INVALID'}: #{counts.join(', ')}"
      end

      def entry(diagnostic)
        [headline(diagnostic),
         *location_line(diagnostic.location),
         *message_lines(diagnostic.message),
         *disposition_line(diagnostic.disposition),
         *remediation_line(diagnostic.remediation),
         *diagnostic.citations.map { |c| citation_line(c) },
         *context_line(diagnostic.context)]
      end

      def location_line(location)
        location ? ["  at #{place(location)}"] : []
      end

      def message_lines(message, prefix = "  ")
        message.gsub(/\r\n?/, "\n").split("\n").map do |line|
          "#{prefix}#{line}"
        end
      end

      def disposition_line(disposition)
        disposition ? ["  disposition: #{disposition}"] : []
      end

      def remediation_line(remediation)
        return [] unless remediation

        message_lines(remediation, "  fix: ")
      end

      def citation_line(citation)
        "  see: #{[citation.label, citation.uri].compact.join(' ')}"
      end

      def headline(diagnostic)
        "#{diagnostic.severity}  #{diagnostic.requirement_id}  " \
          "(#{diagnostic.kind})"
      end

      def context_line(context)
        context.empty? ? [] : ["  context: #{::JSON.generate(context)}"]
      end

      def place(location)
        parts = PLACES.fetch(location.type).filter_map do |key, prefix|
          value = location.coordinates[key]
          "#{prefix}#{value}" unless value.nil?
        end
        parts.empty? ? "(#{location.type}, no coordinates)" : parts.join(", ")
      end
    end
  end
end
