require_relative "boot"

require "rails/all"

# Require the gems listed in Gemfile, including any gems
# you've limited to :test, :development, or :production.
Bundler.require(*Rails.groups)

module Sure
  class Application < Rails::Application
    # Initialize configuration defaults for originally generated Rails version.
    config.load_defaults 8.1

    # Please, add to the `ignore` list any other `lib` subdirectories that do
    # not contain `.rb` files, or that should not be reloaded or eager loaded.
    # Common ones are `templates`, `generators`, or `middleware`, for example.
    config.autoload_lib(ignore: %w[assets tasks generators])

    # Configuration for the application, engines, and railties goes here.
    #
    # These settings can be overridden in specific environments using the files
    # in config/environments, which are processed later.
    #
    # config.time_zone = "Central Time (US & Canada)"
    # config.eager_load_paths << Rails.root.join("extras")

    # TODO: This is here for incremental adoption of localization.  This can be removed when all translations are implemented.
    config.i18n.fallbacks = true

    # Instance-wide default language (see RegionalDefaults). Untranslated keys
    # still fall back to English rather than to the new default locale.
    if (default_locale = ENV["DEFAULT_LOCALE"].presence&.strip)
      config.i18n.default_locale = default_locale.to_sym
      config.i18n.fallbacks = [ :en ]
    end

    config.app_mode = (ENV["SELF_HOSTED"] == "true" || ENV["SELF_HOSTING_ENABLED"] == "true" ? "self_hosted" : "managed").inquiry

    # Self hosters can optionally set their own encryption keys if they want to use ActiveRecord encryption.
    if Rails.application.credentials.active_record_encryption.present?
      config.active_record.encryption = Rails.application.credentials.active_record_encryption
    end

    config.view_component.previews.controller = "LookbooksController"
    # Fulas Bank: with FULAS_PERF_LOG, the [perf] log lists components too
    # (PerformanceLog). Read at boot: the container restarts to turn it on.
    config.view_component.instrumentation_enabled = ENV["FULAS_PERF_LOG"].present?
    config.lookbook.preview_display_options = {
      theme: [ "light", "dark" ] # available in view as params[:theme]
    }

    # Enable Skylight instrumentation for ActiveJob (background workers)
    # Developers can opt-in to Skylight locally by setting SKYLIGHT_ENABLED=true
    if defined?(Skylight) && config.respond_to?(:skylight)
      config.skylight.probes << "active_job"
      if ENV["SKYLIGHT_ENABLED"] == "true"
        config.skylight.environments += [ "development" ]
      end
    end

    # Rack::Attack's own Railtie (lib/rack/attack/railtie.rb in the gem)
    # already inserts it into the middleware stack — this explicit `use` was
    # a second, redundant insertion (confirmed via `bin/rails middleware`,
    # which listed Rack::Attack twice). Since Rack::Attack's counters
    # increment once per middleware pass, every throttle in
    # config/initializers/rack_attack.rb was silently firing at half its
    # documented limit. Removed rather than kept as a second layer, since
    # nothing in the app relies on it running twice and the halved limits
    # were undocumented/accidental, not a deliberate stricter policy.

    config.x.ui = ActiveSupport::OrderedOptions.new
    default_layout = ENV.fetch("DEFAULT_UI_LAYOUT", "dashboard")
    config.x.ui.default_layout = default_layout.in?(%w[dashboard intro]) ? default_layout : "dashboard"

    config.x.debug_log = ActiveSupport::OrderedOptions.new
    retention_days = ENV.fetch("DEBUG_LOG_RETENTION_DAYS", "90").to_i
    config.x.debug_log.retention_days = retention_days.positive? ? retention_days : 90

    # Fulas Bank: pages travel compressed. A movement list or detail is several
    # hundred KB of HTML and about a tenth of that gzipped, which is felt on a
    # phone reaching the server over Tailscale. Only text: files that are
    # already compressed, and live streams, are sent as they are.
    config.middleware.insert_before 0, Rack::Deflater, if: ->(_env, _status, headers, _body) {
      type = headers["content-type"].to_s
      type.match?(%r{\A(text/|application/(javascript|json|manifest\+json|xml)|image/svg\+xml)}) &&
        !type.start_with?("text/event-stream")
    }

    # Fulas Bank: accounts are entered by hand (balance + imported
    # statements). The "link with Brex / Enable Banking / SimpleFIN…" options
    # stay hidden until bank linking is set up; ACCOUNT_PROVIDER_LINKS=true
    # brings them back.
    config.x.account_provider_links = ActiveModel::Type::Boolean.new.cast(ENV.fetch("ACCOUNT_PROVIDER_LINKS", "false"))

    # Handle OmniAuth/OIDC errors gracefully (must be before OmniAuth middleware)
    require_relative "../app/middleware/omniauth_error_handler"
    config.middleware.use OmniauthErrorHandler
  end
end
