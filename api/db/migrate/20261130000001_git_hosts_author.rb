# The token's owner as git knows them: who the commits of projects using the
# host are authored by. Filled when a host is connected or changed; existing
# ones stay empty (commits keep the configured author) until then.
class GitHostsAuthor < ActiveRecord::Migration[8.1]
  def change
    add_column :git_hosts, :author_name, :text
    add_column :git_hosts, :author_email, :text
  end
end
