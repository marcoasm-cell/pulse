ENV["RAILS_ENV"] ||= "test"
require_relative "../config/environment"
require "rails/test_help"

# Stands in for the provider CLIs.
Pulse.settings.providers.transform_values! do |p|
  p.with(command: File.expand_path("fake_provider", __dir__), args: [])
end

module ActiveSupport
  class TestCase
    # Builds a bare "remote" repository with `main` and `dev` branches in `root`
    # and returns its path.
    def create_remote(root)
      bare = File.join(root, "remote.git")
      seed = File.join(root, "seed")
      FileUtils.mkdir_p(seed)
      sh(root, "init", "--bare", "-b", "main", bare)
      sh(seed, "init", "-b", "main")
      File.write(File.join(seed, "README.md"), "hello\n")
      sh(seed, "add", ".")
      sh(seed, "-c", "user.name=t", "-c", "user.email=t@t", "commit", "-m", "init")
      sh(seed, "remote", "add", "origin", bare)
      sh(seed, "push", "origin", "main", "main:dev")
      bare
    end

    def sh(dir, *args)
      out, err, status = Open3.capture3("git", *args, chdir: dir)
      assert status.success?, "git #{args.inspect}: #{err}"
      out.strip
    end
  end
end

class ActionDispatch::IntegrationTest
  def register(email: "ana@example.com", password: "password123")
    post "/api/auth/register", params: { email:, name: "Ana", password: }, as: :json
    assert_response :created
    response.parsed_body
  end

  def auth(token)
    { "Authorization" => "Bearer #{token}" }
  end
end
