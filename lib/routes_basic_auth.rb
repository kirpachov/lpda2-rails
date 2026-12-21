# frozen_string_literal: true

class RoutesBasicAuth
  class << self
    def call(klass, username:, password:)
      raise ArgumentError, "klass must be a class" unless klass.is_a?(Class)

      credentials_present = username.is_a?(String) && username.present? && password.is_a?(String) && password.present?

      Rack::Builder.new do
        if credentials_present
          use Rack::Auth::Basic do |provided_username, provided_password|
            ActiveSupport::SecurityUtils.secure_compare(provided_username, username) &
              ActiveSupport::SecurityUtils.secure_compare(provided_password, password)
          end
        elsif Rails.env.production?
          # SECURITY: fail closed. In production, a missing username/password must never expose the app
          # (e.g. Sidekiq Web, which shows job arguments and can enqueue/delete jobs).
          puts "No username or password provided. #{klass} is disabled."
          Rails.logger.error "No username or password provided. #{klass} is disabled (production)."
          use Rack::Auth::Basic do |_provided_username, _provided_password|
            false
          end
        else
          puts "No username or password provided. Basic auth is disabled for #{klass}."
          Rails.logger.warn "No username or password provided. Basic auth is disabled for #{klass}."
        end

        map "/" do
          run klass
        end
      end
    end
  end
end
