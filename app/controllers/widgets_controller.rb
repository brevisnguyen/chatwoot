# TODO : Delete this and associated spec once 'api/widget/config' end point is merged
class WidgetsController < ActionController::Base
  include WidgetHelper

  RESET_TOKEN = 'reset'.freeze
  # The host-only cookie used before the token cookie was shared across subdomains
  LEGACY_TOKEN_COOKIE = :cw_conversation

  before_action :set_global_config
  before_action :set_web_widget
  before_action :ensure_account_is_active
  before_action :ensure_location_is_supported
  before_action :set_token
  before_action :set_contact
  before_action :build_contact
  before_action :update_contact_ip
  after_action :persist_widget_token
  after_action :allow_iframe_requests

  private

  def set_global_config
    @global_config = GlobalConfig.get(
      'LOGO_THUMBNAIL',
      'BRAND_NAME',
      'WIDGET_BRAND_URL',
      'DIRECT_UPLOADS_ENABLED',
      'MAXIMUM_FILE_UPLOAD_SIZE',
      'INSTALLATION_NAME'
    )
  end

  def set_web_widget
    @web_widget = ::Channel::WebWidget.find_by!(website_token: permitted_params[:website_token])
  rescue ActiveRecord::RecordNotFound
    Rails.logger.error('web widget does not exist')
    render json: { error: 'web widget does not exist' }, status: :not_found
  end

  def set_token
    @token = if permitted_params[:cw_conversation] == RESET_TOKEN
               nil
             else
               permitted_params[:cw_conversation].presence || cookies[token_cookie].presence || cookies[LEGACY_TOKEN_COOKIE].presence
             end
    @auth_token_params = if @token.present?
                           ::Widget::TokenService.new(token: @token).decode_token
                         else
                           {}
                         end
  end

  def set_contact
    return if @auth_token_params[:source_id].nil?

    @contact_inbox = ::ContactInbox.find_by(
      inbox_id: @web_widget.inbox.id,
      source_id: @auth_token_params[:source_id]
    )

    @contact = @contact_inbox&.contact
  end

  def build_contact
    return if @contact.present?

    @contact_inbox, @token = build_contact_inbox_with_token(@web_widget, additional_attributes)
    @contact = @contact_inbox.contact
  end

  # A returning visitor keeps the same contact, so record the IP they are on now.
  # Not update!: a contact with invalid legacy data should still get the widget.
  def update_contact_ip
    return unless @web_widget.inbox.account.feature_enabled?('ip_lookup')

    attributes = @contact.additional_attributes || {}
    return if (attributes['updated_at_ip'] || attributes['created_at_ip']) == request.remote_ip

    updated = @contact.update(additional_attributes: attributes.merge('updated_at_ip' => request.remote_ip))
    ContactIpLookupJob.perform_later(@contact) if updated
  end

  # Persist the auth token as a first-party cookie so a direct widget load
  # (outside the SDK, which keeps the token in the parent page cookie) resumes
  # the same session/conversation on reload instead of creating a new one.
  def persist_widget_token
    return if @token.blank?

    cookies.delete(LEGACY_TOKEN_COOKIE) if cookies[LEGACY_TOKEN_COOKIE].present?
    cookies[token_cookie] = {
      value: @token,
      domain: :all,
      expires: 180.days.from_now,
      httponly: true,
      same_site: :lax,
      secure: request.ssl?
    }
  end

  # One cookie per widget, shared across subdomains (a.domain.com, b.domain.com) so they resume the same session
  def token_cookie
    "cw_widget_#{@web_widget.website_token}"
  end

  def ensure_account_is_active
    render json: { error: 'Account is suspended' }, status: :unauthorized unless @web_widget.inbox.account.active?
  end

  def ensure_location_is_supported; end

  def additional_attributes
    if @web_widget.inbox.account.feature_enabled?('ip_lookup')
      { created_at_ip: request.remote_ip }
    else
      {}
    end
  end

  def permitted_params
    params.permit(:website_token, :cw_conversation)
  end

  def allow_iframe_requests
    if @web_widget.allowed_domains.blank? || embedded_from_non_web_origin?
      response.headers.delete('X-Frame-Options')
    else
      domains = @web_widget.allowed_domains.split(',').map(&:strip).join(' ')
      response.headers['Content-Security-Policy'] = "frame-ancestors #{domains}"
    end
  end

  # Mobile WebViews (iOS/Android) load content from file:// or null origins,
  # which cannot match any domain in frame-ancestors. When the per-inbox flag
  # is enabled, skip frame-ancestors for these requests.
  def embedded_from_non_web_origin?
    return false unless @web_widget.allow_mobile_webview?

    origin = request.headers['Origin']
    origin.blank? || origin == 'null' || origin&.start_with?('file://')
  end
end

WidgetsController.prepend_mod_with('WidgetsController')
