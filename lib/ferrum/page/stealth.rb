# frozen_string_literal: true

module Ferrum
  class Page
    # Page-level shims that plug detection-vector tells Ferrum's flag defaults
    # and modern Chrome headless=new do not already neutralize, plus the
    # Runtime.addBinding machinery that replaces Runtime.enable under
    # cdp_leak_protection.
    #
    # Shim scripts are injected via Page.addScriptToEvaluateOnNewDocument when
    # the user opts in to cdp_leak_protection. Each shim is an IIFE that guards
    # itself against double-apply.
    #
    # Intentionally NOT included:
    # * `navigator.webdriver` — already neutralized by
    #   `--disable-blink-features=AutomationControlled`.
    # * `window.chrome`, `navigator.plugins`, `navigator.languages` — populated
    #   by Chrome `headless=new`.
    # * WebGL vendor/renderer (`UNMASKED_VENDOR_WEBGL` / `UNMASKED_RENDERER_WEBGL`)
    #   — a plain `getParameter` patch is trivially detected via
    #   `getParameter.toString()`, leaves `gl.VENDOR` / `gl.RENDERER`
    #   disagreeing with the unmasked values, and forces a single default that
    #   rarely matches the UA/platform. Tools like creepjs and browserscan.net
    #   flag the mismatch, so we leave WebGL alone; override it in your own
    #   script if you need a specific fingerprint.
    module Stealth
      # Fixes the bot.sannysoft signature where
      # `navigator.permissions.query({name:"notifications"}).state` returns
      # `"prompt"` while `Notification.permission` returns a different value
      # (historically `"denied"`; in current Chrome `headless=new` it's
      # `"default"`). The mismatch is the tell — the specific strings have
      # shifted over time. We force `state` to track `Notification.permission`
      # so the two always agree.
      PERMISSIONS_SHIM = <<~JS
        (function () {
          if (!navigator || !navigator.permissions || !navigator.permissions.query) return;
          var original = navigator.permissions.query.bind(navigator.permissions);
          navigator.permissions.query = function (descriptor) {
            if (descriptor && descriptor.name === "notifications") {
              return Promise.resolve({
                state: (typeof Notification !== "undefined") ? Notification.permission : "denied",
                onchange: null
              });
            }
            return original(descriptor);
          };
        })();
      JS

      def self.scripts_for(_options)
        [PERMISSIONS_SHIM]
      end

      private

      def cdp_leak_protection?
        @options.cdp_leak_protection == :binding
      end

      def inject_stealth_shims
        Stealth.scripts_for(@options).each do |source|
          command("Page.addScriptToEvaluateOnNewDocument", source: source)
        end
      end

      # Discover the main frame and install a Runtime.addBinding-based
      # execution-context probe. Runs only when cdp_leak_protection is active.
      #
      # Without Runtime.enable we never receive executionContextCreated events.
      # Instead we rely on Runtime.addBinding + Runtime.bindingCalled, which V8
      # still dispatches unconditionally (V8RuntimeAgentImpl::bindingCalled only
      # checks m_activeBindings, not m_enabled).
      #
      # Key subtlety: new contexts created by navigation don't inherit our
      # binding (V8RuntimeAgentImpl::addBindings() early-returns when Runtime is
      # disabled). We re-install on every frameNavigated, and the bootstrap
      # script retries until the binding is present.
      def bootstrap_runtime_binding
        discover_main_frame
        subscribe_runtime_binding_called
        subscribe_rebind_on_frame_navigated

        command("Runtime.addBinding", name: @runtime_binding_name)
        command("Page.addScriptToEvaluateOnNewDocument", source: binding_bootstrap_script)
        kick_initial_binding
      end

      def discover_main_frame
        tree = command("Page.getFrameTree").fetch("frameTree", {})
        root_id = tree.dig("frame", "id")
        return unless root_id && @main_frame.id.nil?

        @main_frame.id = root_id
        @frames.put_if_absent(root_id, @main_frame)
      end

      def subscribe_runtime_binding_called
        on("Runtime.bindingCalled") do |params|
          next unless params["name"] == @runtime_binding_name

          payload = begin
            JSON.parse(params["payload"].to_s)
          rescue JSON::ParserError
            {}
          end

          assign_execution_id(payload, params["executionContextId"])
        end
      end

      # Re-install on every frame navigation so newly-created contexts see the
      # binding. Idempotent in V8 — duplicate names are no-ops.
      def subscribe_rebind_on_frame_navigated
        on("Page.frameNavigated") do
          command("Runtime.addBinding", async: true, name: @runtime_binding_name)
        end
      end

      # The initial (about:blank) context already exists and won't run the
      # on-new-document script. Kick the binding once via Runtime.evaluate
      # (which does not require Runtime.enable) so execution_id is populated
      # for immediate use.
      def kick_initial_binding
        command("Runtime.evaluate", async: true, expression: initial_kick_script)
      end

      def binding_bootstrap_script
        <<~JS
          (function () {
            var NAME = #{@runtime_binding_name.to_json};
            var attempts = 0;
            var tick = function () {
              attempts += 1;
              var fn = window[NAME];
              if (typeof fn === "function") {
                try {
                  fn(JSON.stringify({
                    href: location.href,
                    isMain: window.top === window.self
                  }));
                } catch (_) {}
                return;
              }
              if (attempts < 20) setTimeout(tick, 5);
            };
            tick();
          })();
        JS
      end

      def initial_kick_script
        <<~JS
          (function(){
            try {
              var fn = window[#{@runtime_binding_name.to_json}];
              if (typeof fn === "function") {
                fn(JSON.stringify({href: location.href, isMain: window.top === window.self}));
              }
            } catch(_) {}
          })();
        JS
      end

      def assign_execution_id(payload, execution_id)
        if payload["isMain"]
          @main_frame.execution_id = execution_id
          return
        end

        href = payload["href"]
        frame_id = consume_pending_frame_url(href)
        frame = frame_id && @frames[frame_id]
        # Fallback if URL bookkeeping missed the navigation (e.g. about:blank
        # iframes that never fire frameNavigated with a URL).
        frame ||= frames.find { |f| !f.main? && f.execution_id.nil? }
        frame&.execution_id = execution_id
      end

      def record_pending_frame_url(frame_id, url)
        @pending_frame_urls[frame_id] = url
      end

      def consume_pending_frame_url(href)
        frame_id = nil
        @pending_frame_urls.each_pair do |id, url|
          if url == href
            frame_id = id
            break
          end
        end
        return nil unless frame_id

        @pending_frame_urls.delete(frame_id)
        frame_id
      end
    end
  end
end
