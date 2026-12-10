require 'rails_helper'

# rubocop:disable RSpec/DescribeClass
describe 'Rack::Attack auth throttles' do
  let(:ip) { '203.0.113.7' }

  def throttle_key(name, env)
    Rack::Attack.throttles.fetch(name).block.call(Rack::Attack::Request.new(env))
  end

  def build_env(path, body, content_type)
    {
      'REQUEST_METHOD' => 'POST',
      'PATH_INFO' => path,
      'SCRIPT_NAME' => '',
      'QUERY_STRING' => '',
      'CONTENT_TYPE' => content_type,
      'CONTENT_LENGTH' => body.bytesize.to_s,
      'REMOTE_ADDR' => ip,
      'rack.input' => StringIO.new(body),
      'rack.url_scheme' => 'http',
      'action_dispatch.remote_ip' => ip
    }
  end

  def json_env(body, path = '/auth/sign_in')
    build_env(path, body.to_json, 'application/json')
  end

  def form_env(params, path = '/auth/sign_in')
    build_env(path, Rack::Utils.build_nested_query(params), 'application/x-www-form-urlencoded')
  end

  describe 'super_admin_login/email' do
    it 'keys the scoped form email, normalized' do
      env = form_env({ 'super_admin' => { 'email' => ' Admin@Example.COM ', 'password' => 'x' } }, '/super_admin/sign_in')
      expect(throttle_key('super_admin_login/email', env)).to eq('admin@example.com')
    end

    it 'skips requests without an email instead of sharing a blank key' do
      env = form_env({ 'super_admin' => { 'password' => 'x' } }, '/super_admin/sign_in')
      expect(throttle_key('super_admin_login/email', env)).to be_nil
    end

    it 'buckets non-string emails together' do
      env = form_env({ 'super_admin' => { 'email' => ['a@example.com'] } }, '/super_admin/sign_in')
      expect(throttle_key('super_admin_login/email', env)).to eq(Rack::Attack::Request::NON_STRING_EMAIL_KEY)
    end
  end

  describe 'login/ip' do
    it 'counts form-encoded password sign-ins by ip' do
      expect(throttle_key('login/ip', form_env({ 'email' => 'a@b.com', 'password' => 'x' }))).to eq(ip)
    end

    it 'counts JSON password sign-ins by ip' do
      expect(throttle_key('login/ip', json_env({ email: 'a@b.com', password: 'x' }))).to eq(ip)
    end

    it 'skips form-encoded verification submissions carrying mfa_token' do
      expect(throttle_key('login/ip', form_env({ 'mfa_token' => 'tok', 'otp_code' => '123456' }))).to be_nil
    end

    it 'skips JSON verification submissions carrying mfa_token' do
      expect(throttle_key('login/ip', json_env({ mfa_token: 'tok', otp_code: '123456' }))).to be_nil
    end

    it 'keys on the client ip behind a proxy, not a client-supplied Forwarded header' do
      env = form_env({ 'email' => 'a@example.com', 'password' => 'x' })
      env.merge!('REMOTE_ADDR' => '10.0.0.1', 'HTTP_X_FORWARDED_FOR' => ip, 'HTTP_FORWARDED' => 'for=198.51.100.9')
      expect(throttle_key('login/ip', env)).to eq(ip)
    end

    it 'keys on a public peer address, not a client-supplied X-Forwarded-For' do
      env = form_env({ 'email' => 'a@example.com', 'password' => 'x' })
      env['HTTP_X_FORWARDED_FOR'] = '198.51.100.9'
      env['action_dispatch.remote_ip'] = '198.51.100.9'
      expect(throttle_key('login/ip', env)).to eq(ip)
    end
  end

  describe 'api/v1/widget/conversations' do
    it 'keys on the client ip behind a proxy, not a client-supplied Forwarded header' do
      env = form_env({ 'website_token' => 'widget-token' }, '/api/v1/widget/conversations')
      env.merge!('REMOTE_ADDR' => '10.0.0.1', 'HTTP_X_FORWARDED_FOR' => ip, 'HTTP_FORWARDED' => 'for=198.51.100.9')
      expect(throttle_key('api/v1/widget/conversations', env)).to eq(ip)
    end
  end

  describe 'login/email' do
    it 'keys JSON password sign-ins by normalized email' do
      key = throttle_key('login/email', json_env({ email: ' User@Example.COM ', password: 'x' }))
      expect(key).to eq('user@example.com')
    end

    it 'keys sign-ins that pass the email via request header' do
      env = build_env('/auth/sign_in', '{"password":"x"}', 'application/json')
      env['HTTP_EMAIL'] = ' User@Example.COM '
      expect(throttle_key('login/email', env)).to eq('user@example.com')
    end

    it 'skips JSON verification submissions carrying mfa_token' do
      expect(throttle_key('login/email', json_env({ mfa_token: 'tok', otp_code: '123456' }))).to be_nil
    end

    it 'skips requests without an email instead of sharing a blank key' do
      expect(throttle_key('login/email', json_env({ otp_code: '123456' }))).to be_nil
    end

    it 'counts a non-string email under one shared key' do
      expect(throttle_key('login/email', json_env({ email: ['a@b.com'], password: 'x' }))).to eq('non-string-email')
    end

    it 'keys by the email header when the body email is false, matching the controller' do
      env = json_env({ email: false, password: 'x' })
      env['HTTP_EMAIL'] = 'User@Example.com'
      expect(throttle_key('login/email', env)).to eq('user@example.com')
    end

    it 'keys by the query string email when the body also sends one, matching the controller params' do
      env = form_env({ 'email' => ['other@example.com'], 'password' => 'x' })
      env['QUERY_STRING'] = 'email=User@Example.com'
      expect(throttle_key('login/email', env)).to eq('user@example.com')
    end

    it 'skips malformed JSON bodies without raising' do
      env = build_env('/auth/sign_in', '{"email": broken', 'application/json')
      expect(throttle_key('login/email', env)).to be_nil
    end
  end

  describe 'malformed query strings' do
    it 'falls back to the per-ip throttle instead of raising on an over-nested query' do
      env = build_env('/auth/sign_in', '{}', 'application/json')
      env['QUERY_STRING'] = "a#{'[b]' * 200}=x"
      expect(throttle_key('login/ip', env)).to eq(ip)
    end
  end

  describe 'mfa_login/ip' do
    it 'counts JSON verification submissions by ip' do
      expect(throttle_key('mfa_login/ip', json_env({ mfa_token: 'tok', otp_code: '123456' }))).to eq(ip)
    end
  end

  describe 'mfa_login/user' do
    let(:user) { create(:user) }
    let(:mfa_token) { Mfa::TokenService.new(user: user).generate_token }

    it 'keys verification submissions by the user the token was issued to' do
      expect(throttle_key('mfa_login/user', json_env({ mfa_token: mfa_token, otp_code: '123456' }))).to eq(user.id)
    end

    it 'shares one key across alternate encodings of the same token' do
      padded_token = "#{mfa_token}=="
      expect(Mfa::TokenService.new(token: padded_token).verify_token).to eq(user)

      expect(throttle_key('mfa_login/user', form_env({ 'mfa_token' => padded_token, 'otp_code' => '123456' }))).to eq(user.id)
    end

    it 'skips tokens that do not verify' do
      expect(throttle_key('mfa_login/user', json_env({ mfa_token: 'tok', otp_code: '123456' }))).to be_nil
    end

    it 'skips expired tokens' do
      token = mfa_token
      travel_to(Mfa::TokenService::MFA_TOKEN_EXPIRY.from_now + 1.minute) do
        expect(throttle_key('mfa_login/user', json_env({ mfa_token: token, otp_code: '123456' }))).to be_nil
      end
    end

    it 'keys by the query string token when the body also sends one, matching the controller params' do
      env = form_env({ 'mfa_token' => 'body-token', 'otp_code' => '123456' })
      env['QUERY_STRING'] = "mfa_token=#{mfa_token}"
      expect(throttle_key('mfa_login/user', env)).to eq(user.id)
    end

    it 'keys by the query string token when the body sends an array' do
      env = form_env({ 'mfa_token' => ['other-token'], 'otp_code' => '123456' })
      env['QUERY_STRING'] = "mfa_token=#{mfa_token}"
      expect(throttle_key('mfa_login/user', env)).to eq(user.id)
    end
  end

  describe 'mfa_login/token' do
    let(:user) { create(:user) }

    it 'keys tokens that do not verify by the raw token' do
      expect(throttle_key('mfa_login/token', json_env({ mfa_token: 'tok', otp_code: '123456' }))).to eq('tok')
    end

    it 'leaves MFA login tokens to the per-user throttle' do
      mfa_token = Mfa::TokenService.new(user: user).generate_token
      expect(throttle_key('mfa_login/token', json_env({ mfa_token: mfa_token, otp_code: '123456' }))).to be_nil
    end
  end

  describe 'reset_password/email' do
    it 'keys JSON requests by normalized email' do
      key = throttle_key('reset_password/email', json_env({ email: ' User@Example.COM ' }, '/auth/password'))
      expect(key).to eq('user@example.com')
    end

    it 'skips requests without an email instead of sharing a blank key' do
      expect(throttle_key('reset_password/email', json_env({ redirect_url: '/' }, '/auth/password'))).to be_nil
    end

    it 'ignores the email header, which this endpoint does not honor' do
      env = build_env('/auth/password', '{}', 'application/json')
      env['HTTP_EMAIL'] = 'victim@example.com'
      expect(throttle_key('reset_password/email', env)).to be_nil
    end
  end

  describe 'resend_confirmation/email' do
    it 'skips requests without an email instead of sharing a blank key' do
      expect(throttle_key('resend_confirmation/email', json_env({}, '/resend_confirmation'))).to be_nil
    end
  end

  describe 'throttle event logging' do
    it 'logs which rule matched' do
      env = form_env({ 'email' => 'a@b.com', 'password' => 'x' })
      env['rack.attack.matched'] = 'login/ip'
      request = Rack::Attack::Request.new(env)

      expect(Rails.logger).to receive(:warn).with(a_string_including('matched_rule: "login/ip"'))
      ActiveSupport::Notifications.instrument('throttle.rack_attack', request: request)
    end
  end
end

# rubocop:enable RSpec/DescribeClass
