# frozen_string_literal: true

describe "stealth shims" do
  context "when cdp_leak_protection is :binding" do
    let(:browser) do
      Ferrum::Browser.new(base_url: Ferrum::Server.server.base_url,
                          cdp_leak_protection: :binding)
    end

    after { browser.quit }

    it "aligns Permissions.query({name:'notifications'}) with Notification.permission" do
      browser.goto("/")
      result = browser.evaluate_async(<<~JS, 2)
        var resolve = arguments[0];
        navigator.permissions.query({ name: "notifications" }).then(function (r) {
          resolve({
            state: r.state,
            notification: (typeof Notification !== "undefined") ? Notification.permission : "denied"
          });
        });
      JS
      expect(result["state"]).to eq(result["notification"])
    end
  end

  context "when protection is off (default)" do
    let(:browser) { Ferrum::Browser.new(base_url: Ferrum::Server.server.base_url) }

    after { browser.quit }

    it "leaves the sannysoft Permissions/Notification mismatch in place" do
      browser.goto("/")
      result = browser.evaluate_async(<<~JS, 2)
        var resolve = arguments[0];
        navigator.permissions.query({ name: "notifications" }).then(function (r) {
          resolve({
            state: r.state,
            notification: (typeof Notification !== "undefined") ? Notification.permission : "denied"
          });
        });
      JS
      # Empirically verified against Chrome headless=new (2026-04):
      # Permissions.query state == "prompt" while Notification.permission
      # == "default". The exact strings have shifted over Chrome releases
      # (historically "denied"); the invariant we rely on is that the two
      # disagree without our shim.
      expect(result["state"]).not_to eq(result["notification"])
    end
  end
end
