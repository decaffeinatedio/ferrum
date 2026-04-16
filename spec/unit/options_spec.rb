# frozen_string_literal: true

describe Ferrum::Browser::Options do
  describe "#cdp_leak_protection" do
    it "defaults to false" do
      expect(described_class.new.cdp_leak_protection).to eq(false)
    end

    it "accepts false explicitly" do
      expect(described_class.new(cdp_leak_protection: false).cdp_leak_protection).to eq(false)
    end

    it "accepts :binding" do
      expect(described_class.new(cdp_leak_protection: :binding).cdp_leak_protection).to eq(:binding)
    end

    it "rejects unknown values" do
      expect { described_class.new(cdp_leak_protection: :bogus) }
        .to raise_error(ArgumentError, /cdp_leak_protection/)
    end
  end
end
