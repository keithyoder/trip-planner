# frozen_string_literal: true

# The signed-in Spotify account (at most one row). Tokens are encrypted with a
# key derived from the app's secret, so a database dump alone can't use them.
class SpotifyConnection < ApplicationRecord
  # Spotify's refresh tokens end this long after sign-in; refreshing doesn't extend it.
  AUTHORIZATION_LIFETIME = 180.days
  # An access token this close to expiry is replaced before use.
  EXPIRY_MARGIN = 60.seconds

  def self.current
    order(:id).last
  end

  # Replaces any earlier sign-in with the one just made.
  def self.connect!(tokens)
    transaction do
      delete_all
      connection = new(authorized_at: Time.current)
      connection.store_tokens!(tokens)
      connection
    end
  end

  def self.encryptor
    ActiveSupport::MessageEncryptor.new(Rails.application.key_generator.generate_key('spotify tokens', 32))
  end

  def expires_at
    authorized_at + AUTHORIZATION_LIFETIME
  end

  # Wins the right to ask Spotify once. A single conditional UPDATE, so however
  # many web workers and visitors arrive together, only one of them gets true.
  def claim_check!(interval)
    now = Time.current
    won = self.class.where(id: id)
              .where('next_check_at IS NULL OR next_check_at <= ?', now)
              .update_all(next_check_at: now + interval) == 1
    reload if won
    won
  end

  # Brings the next check forward. A wait longer than the normal interval is
  # Spotify's rate limit asking, and is left alone.
  def expedite_check!(delay, interval)
    self.class.where(id: id)
        .where('next_check_at <= ?', interval.from_now)
        .update_all(next_check_at: delay.from_now)
  end

  def postpone_checks!(duration)
    update!(next_check_at: duration.from_now)
  end

  # A usable access token, refreshing it first when needed.
  def fresh_access_token!
    refresh_access_token! unless access_token_valid?
    decrypt(access_token_ciphertext)
  end

  def forget_access_token!
    update!(access_token_ciphertext: nil, access_token_expires_at: nil)
  end

  def require_reauthorization!
    update!(needs_reauthorization: true, access_token_ciphertext: nil, access_token_expires_at: nil)
  end

  # @param tokens [Spotify::Client::Tokens] refresh_token is nil when Spotify keeps the old one
  def store_tokens!(tokens)
    self.refresh_token_ciphertext = encrypt(tokens.refresh_token) if tokens.refresh_token
    self.access_token_ciphertext = encrypt(tokens.access_token)
    self.access_token_expires_at = tokens.expires_in.seconds.from_now
    save!
  end

  private

  # Locked, and checked again once the lock is held: a poll and a button press
  # refreshing together would both spend the same rotating refresh token.
  def refresh_access_token!
    with_lock do
      store_tokens!(Spotify::Client.refresh(decrypt(refresh_token_ciphertext))) unless access_token_valid?
    end
  end

  def access_token_valid?
    access_token_ciphertext.present? && access_token_expires_at > EXPIRY_MARGIN.from_now
  end

  def encrypt(value)
    self.class.encryptor.encrypt_and_sign(value)
  end

  def decrypt(value)
    self.class.encryptor.decrypt_and_verify(value)
  end
end
