require "base64"
require "openssl"

module Pulse
  # Encrypts secrets (provider and git tokens) before they are stored, as
  # AES-256-GCM `nonce (12 bytes) || ciphertext || tag (16 bytes)`.
  class Cipher
    class Error < StandardError; end

    NONCE_LEN = 12
    TAG_LEN = 16

    def initialize(base64_key)
      @key = begin
        Base64.strict_decode64(base64_key.strip)
      rescue ArgumentError
        raise Error, "encryption_key is not valid base64"
      end
      raise Error, "encryption_key must decode to 32 bytes (got #{@key.bytesize})" unless @key.bytesize == 32
    end

    def encrypt(plaintext)
      cipher = OpenSSL::Cipher.new("aes-256-gcm").encrypt
      cipher.key = @key
      nonce = cipher.random_iv
      cipher.auth_data = ""
      ciphertext = update(cipher, plaintext) + cipher.final
      (nonce + ciphertext + cipher.auth_tag(TAG_LEN)).b
    end

    def decrypt(data)
      data = data.b
      raise Error, "ciphertext too short" if data.bytesize < NONCE_LEN + TAG_LEN

      cipher = OpenSSL::Cipher.new("aes-256-gcm").decrypt
      cipher.key = @key
      cipher.iv = data.byteslice(0, NONCE_LEN)
      cipher.auth_tag = data.byteslice(-TAG_LEN, TAG_LEN)
      cipher.auth_data = ""
      plain = update(cipher, data.byteslice(NONCE_LEN...-TAG_LEN)) + cipher.final
      plain.force_encoding(Encoding::UTF_8)
    rescue OpenSSL::Cipher::CipherError
      raise Error, "decrypt failed (wrong encryption_key?)"
    end

    private
      # OpenSSL::Cipher#update rejects empty input.
      def update(cipher, data)
        data.empty? ? "".b : cipher.update(data)
      end
  end
end
