# frozen_string_literal: true

describe Ferrum::Browser::Options do
  describe "#skip_runtime_enable" do
    it "defaults to false" do
      expect(described_class.new.skip_runtime_enable).to eq(false)
    end

    it "accepts true" do
      expect(described_class.new(skip_runtime_enable: true).skip_runtime_enable).to eq(true)
    end
  end
end
