# frozen_string_literal: true

describe "skip_runtime_enable" do
  let(:browser) do
    Ferrum::Browser.new(base_url: Ferrum::Server.server.base_url,
                        skip_runtime_enable: true)
  end

  after { browser.quit }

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
