# Example data for development: `bin/rails db:seed` (or db:prepare on a new database).
# Safe to re-run. Every user's password is "password123".
#
# Projects point at example repositories and have no clone on disk, so the runs
# are all finished: the dispatcher has nothing to pick up.

users = [
  { email: "marco@example.com", name: "Marco Marques", provider: "claude_code", model: "claude-sonnet-5-5" },
].to_h do |attrs|
  user = User.find_by(email: attrs[:email]) ||
    User.register!(email: attrs[:email], name: attrs[:name], password: "123456")
  user.settings.update!(provider: attrs[:provider], model: attrs[:model])
  [ attrs[:email].split("@").first.to_sym, user ]
end

# projects = [
#   { user: :ana, name: "Website", repo_url: "https://github.com/example/website.git", status: "ready", branch: "dev" },
#   { user: :ana, name: "Billing API", repo_url: "git@github.com:example/billing-api.git", status: "ready", branch: "main" },
#   { user: :bruno, name: "Mobile App", repo_url: "https://github.com/example/mobile-app.git", status: "failed",
#     error: "git clone failed: Repository not found." },
#   { user: :marco, name: "Pulse", repo_url: "https://github.com/example/pulse.git", status: "ready", branch: "dev" },
#   { user: :marco, name: "Docs Site", repo_url: "https://github.com/example/docs-site.git", status: "ready", branch: "main" },
#   { user: :marco, name: "Infra", repo_url: "git@github.com:example/infra.git", status: "failed",
#     error: "git clone failed: Permission denied (publickey)." },
#   { user: :carla, name: "Data Pipeline", repo_url: "https://github.com/example/data-pipeline.git", status: "ready", branch: "dev" }
# ].to_h do |attrs|
#   repo_name = Project.repo_name(attrs[:repo_url])
#   project = Project.find_or_initialize_by(repo_name:)
#   project.update!(attrs.except(:user).merge(user: users.fetch(attrs[:user])))
#   [ repo_name.to_sym, project ]
# end

# def seed_run(prompt:, user:, project:, status:, provider: "claude_code", parent: nil, **attrs)
#   AgentRun.find_or_initialize_by(project:, prompt:).tap do |run|
#     run.update!({ user:, status:, provider:, parent_run: parent,
#       started_at: 2.hours.ago, finished_at: 2.hours.ago + 3.minutes }.merge(attrs))
#   end
# end

# ana = users.fetch(:ana)
# website = projects.fetch(:website)

# header = seed_run(prompt: "Add a sticky header with the logo and main navigation", user: ana, project: website,
#   status: "completed", result: "Added Header component and wired it into the layout.",
#   commit_sha: "3f9c2a1e8b7d6c5f4e3d2c1b0a9f8e7d6c5b4a39", model: "claude-sonnet-5-5")
# failed = seed_run(prompt: "Fix the contact form validation", user: ana, project: website,
#   status: "failed", result: "Updated the email regex.", error: "git push failed: remote rejected (protected branch)")
# seed_run(prompt: "Retry: fix the contact form validation and push again", user: ana, project: website,
#   status: "completed", parent: failed, result: "Pushed the validation fix.",
#   commit_sha: "a1b2c3d4e5f60718293a4b5c6d7e8f9012345678")
# seed_run(prompt: "Make the header collapse on mobile", user: ana, project: website,
#   status: "cancelled", parent: header, finished_at: 1.hour.ago)
# seed_run(prompt: "Add an endpoint to download invoices as PDF", user: ana, project: projects.fetch(:"billing-api"),
#   status: "completed", result: "Nothing to change: the endpoint already exists.")

# marco = users.fetch(:marco)
# pulse = projects.fetch(:pulse)

# dark_mode = seed_run(prompt: "Add a dark mode toggle to the web app", user: marco, project: pulse,
#   status: "completed", result: "Added a theme toggle in the header, saved in localStorage.",
#   commit_sha: "7e1d4b9c2a0f3e8d5c6b7a8f9e0d1c2b3a4f5e6d", model: "claude-sonnet-5-5")
# seed_run(prompt: "Follow the system theme until the user picks one", user: marco, project: pulse,
#   status: "completed", parent: dark_mode, result: "The toggle now starts from prefers-color-scheme.",
#   commit_sha: "c0ffee1234567890abcdef1234567890abcdef12", model: "claude-sonnet-5-5")
# seed_run(prompt: "Show run duration on the project page", user: marco, project: pulse,
#   status: "failed", error: "timed out after 60 minutes", finished_at: 2.hours.ago + 60.minutes)
# seed_run(prompt: "Fix broken links in the getting started guide", user: marco, project: projects.fetch(:"docs-site"),
#   status: "completed", result: "Fixed 4 links pointing at the old /guide paths.",
#   commit_sha: "0a1b2c3d4e5f60718293a4b5c6d7e8f901234567")
# seed_run(prompt: "Add a retry with backoff to the S3 export step", user: users.fetch(:carla),
#   project: projects.fetch(:"data-pipeline"), status: "completed", result: "Wrapped the upload in a 3-attempt retry.",
#   commit_sha: "fedcba9876543210fedcba9876543210fedcba98")

# # Tracker connections with made-up tasks (Trackers::Demo, development only).
# # OpenProject's fails, to show the error banner.
# {
#   marco: { "jira" => "demo", "github" => "demo", "linear" => "demo", "trello" => "demo",
#            "openproject" => "demo-error" },
#   ana: { "github" => "demo", "gitlab" => "demo" }
# }.each do |user, sources|
#   sources.each do |source, token|
#     integration = users.fetch(user).integrations.find_or_initialize_by(source:)
#     base_url = { "jira" => "https://example.atlassian.net", "openproject" => "https://example.openproject.com" }[source]
#     username = "demo-api-key" if source == "trello"
#     integration.update!(token:, base_url:, username:, account: "#{user}@example.com")
#   end
# end

# puts "Seeded #{User.count} users, #{Project.count} projects, #{AgentRun.count} runs, " \
#   "#{Integration.count} tracker connections (password: password123)"
