require "test_helper"

class CipherTest < ActiveSupport::TestCase
  KEY = "MDEyMzQ1Njc4OWFiY2RlZjAxMjM0NTY3ODlhYmNkZWY=".freeze # 32 bytes

  test "round trip" do
    cipher = Pulse::Cipher.new(KEY)
    enc = cipher.encrypt("sk-secret")
    assert_not_includes enc, "sk-secret"
    assert_equal 12 + 9 + 16, enc.bytesize
    assert_equal "sk-secret", cipher.decrypt(enc)
  end

  test "rejects a wrong key and a bad key length" do
    enc = Pulse::Cipher.new(KEY).encrypt("x")
    other = Pulse::Cipher.new(Base64.strict_encode64("\x07" * 32))
    assert_raises(Pulse::Cipher::Error) { other.decrypt(enc) }
    assert_raises(Pulse::Cipher::Error) { Pulse::Cipher.new(Base64.strict_encode64("\x00" * 16)) }
  end
end
