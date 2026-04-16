# frozen_string_literal: true

module Ferrum
  class Page
    # Execution-context tracking via `Runtime.addBinding` instead of
    # `Runtime.enable`. Used when `skip_runtime_enable` is set on the browser.
    #
    # `Runtime.addBinding` + `Runtime.bindingCalled` are dispatched by V8 even
    # when Runtime is disabled (V8RuntimeAgentImpl::bindingCalled checks
    # m_activeBindings, not m_enabled). The binding must be re-added on every
    # `Page.frameNavigated` because V8RuntimeAgentImpl::addBindings() early-
    # returns when Runtime is disabled, so new contexts don't inherit it.
    module RuntimeBinding
      private

      def skip_runtime_enable?
        @options.skip_runtime_enable == true
      end

      # Discover the main frame and install a Runtime.addBinding-based
      # execution-context probe. Runs only when skip_runtime_enable is active.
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
