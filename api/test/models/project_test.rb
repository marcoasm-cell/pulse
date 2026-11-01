require "test_helper"

class ProjectTest < ActiveSupport::TestCase
  test "repo name from url" do
    assert_equal "api", Project.repo_name("https://github.com/org/api.git")
    assert_equal "api", Project.repo_name("https://github.com/org/api/")
    assert_equal "my_repo", Project.repo_name("git@github.com:org/my_repo.git")
    assert_equal "api", Project.repo_name("git@host:api")
    assert_equal "web.app", Project.repo_name("ssh://git@host:22/org/web.app.git")
    assert_nil Project.repo_name("https://github.com/org/.ssh.git")
    assert_nil Project.repo_name("git@host:")
  end
end
