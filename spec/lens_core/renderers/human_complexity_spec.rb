# frozen_string_literal: true

require "open3"
require "rbconfig"

RSpec.describe LensCore::Renderers::Human do
  it "stays within the configured ABC complexity limit" do
    output, status = Open3.capture2e(
      RbConfig.ruby, Gem.bin_path("rubocop", "rubocop"),
      "--only", "Metrics/AbcSize", "lib/lens_core/renderers/human.rb",
      chdir: File.expand_path("../../..", __dir__)
    )

    expect(status).to be_success, output
  end
end
