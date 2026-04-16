# frozen_string_literal: true

require "stringio"

describe "cdp_leak_protection" do
  context "when :binding is enabled" do
    let(:log) { StringIO.new }
    let(:browser) do
      Ferrum::Browser.new(base_url: Ferrum::Server.server.base_url,
                          cdp_leak_protection: :binding,
                          logger: log)
    end

    after { browser.quit }

    it "never sends Runtime.enable for a page session" do
      browser.goto("/")
      browser.evaluate("1 + 1")
      # Browser-level Target session may still enable Runtime; we only care
      # about page sessions. Each page message has a sessionId; Ferrum logs
      # the full JSON. Assert no "Runtime.enable" is sent to the page session.
      page_session = browser.page.instance_variable_get(:@client).send(:session_id)
      outgoing = log.string.each_line.select { |l| l.start_with?("\u25B6", "▶") }
      page_runtime_enables = outgoing.select do |line|
        line.include?(%("method":"Runtime.enable")) &&
          line.include?(%("sessionId":"#{page_session}"))
      end
      expect(page_runtime_enables).to be_empty
    end

    it "evaluates main-world expressions" do
      browser.goto("/")
      expect(browser.evaluate("1 + 1")).to eq(2)
    end

    it "preserves access to main-world globals set via execute" do
      browser.goto("/")
      browser.execute("window.__ferrumCheck = 7")
      expect(browser.evaluate("window.__ferrumCheck")).to eq(7)
    end

    it "reads the document after navigation" do
      browser.goto("/")
      expect(browser.body).to include("<html")
    end

    it "re-establishes execution context after a second navigation" do
      browser.goto("/")
      browser.goto("/")
      expect(browser.evaluate("document.location.pathname")).to eq("/")
    end
  end

  context "when protection is off (default)" do
    let(:log) { StringIO.new }
    let(:browser) do
      Ferrum::Browser.new(base_url: Ferrum::Server.server.base_url, logger: log)
    end

    after { browser.quit }

    it "still sends Runtime.enable for the page session" do
      browser.goto("/")
      browser.evaluate("1 + 1")
      page_session = browser.page.instance_variable_get(:@client).send(:session_id)
      outgoing = log.string.each_line.select { |l| l.start_with?("\u25B6", "▶") }
      page_runtime_enables = outgoing.select do |line|
        line.include?(%("method":"Runtime.enable")) &&
          line.include?(%("sessionId":"#{page_session}"))
      end
      expect(page_runtime_enables).not_to be_empty
    end
  end
end
