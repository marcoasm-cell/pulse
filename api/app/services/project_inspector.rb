# Reads a project's files at a commit, without running anything, and proposes
# how to prepare it (see Preparation): the commands that install its languages
# (with mise) and dependencies, the one that tests it, and the temporary
# databases it needs. Knows Ruby, Node and Python, in any folder up to
# MAX_DEPTH deep; `notes` says what's left for the user.
class ProjectInspector
  MAX_DEPTH = 2
  MAX_FILE_BYTES = 1.megabyte
  IGNORED = %w[node_modules vendor fixtures examples example].freeze

  VERSION_FILES = %w[.ruby-version .nvmrc .node-version .python-version .tool-versions mise.toml .mise.toml].freeze
  LOCKFILES = {
    "package-lock.json" => "npm ci",
    "pnpm-lock.yaml" => "npx --yes pnpm install --frozen-lockfile",
    "yarn.lock" => "npx --yes yarn install --frozen-lockfile"
  }.freeze
  # What decides what gets installed (see Preparation.fingerprint).
  DEPENDENCY_FILES = [ *VERSION_FILES, *LOCKFILES.keys, "Gemfile", "Gemfile.lock", "package.json", "requirements.txt" ].freeze
  # package.json scripts that check the code, best first.
  NODE_CHECKS = %w[test check typecheck build].freeze
  UNKNOWN = {
    "composer.json" => "PHP", "go.mod" => "Go", "Cargo.toml" => "Rust", "mix.exs" => "Elixir", "pom.xml" => "Java",
    "build.gradle" => "Java", "pyproject.toml" => "Python (pyproject.toml)", "bun.lock" => "Bun", "deno.json" => "Deno"
  }.freeze

  Proposal = Data.define(:languages_command, :dependencies_command, :test_command, :databases, :notes)

  def initialize(dir, sha)
    @dir = dir
    @sha = sha
    @files = Git.files(dir, sha).keys.reject { |path| path.split("/")[..-2].intersect?(IGNORED) }
    @languages, @dependencies, @tests, @notes = [], [], [], []
    @databases = Set.new
  end

  def proposal
    folders.each do |folder|
      in_folder(@languages, folder, "mise install") if VERSION_FILES.any? { |f| file?(folder, f) }
      ruby(folder) if file?(folder, "Gemfile")
      node(folder) if file?(folder, "package.json")
      python(folder) if file?(folder, "requirements.txt")
      UNKNOWN.each do |name, language|
        next if !file?(folder, name) || (name == "pyproject.toml" && file?(folder, "requirements.txt"))
        @notes << "#{language} found in #{label(folder)}: add its commands yourself"
      end
    end
    Proposal.new(languages_command: join(@languages), dependencies_command: join(@dependencies), test_command: join(@tests),
      databases: SandboxDatabases::ENGINES.select { |e| @databases.include?(e) }, notes: @notes)
  end

  private
    # "" is the repository's root.
    def folders
      @files.map { |path| File.dirname(path).then { |d| d == "." ? "" : d } }.uniq
        .select { |d| d.split("/").size <= MAX_DEPTH }.sort
    end

    def ruby(folder)
      in_folder(@dependencies, folder, "bundle install")
      gems = read(folder, "Gemfile.lock") || read(folder, "Gemfile").to_s
      @databases << "postgres" if gems.match?(/^\s+pg \(|^\s*gem ["']pg["']/)
      @databases << "mysql" if gems.match?(/^\s+(?:mysql2|trilogy) \(|^\s*gem ["'](?:mysql2|trilogy)["']/)
      unless %w[.ruby-version .tool-versions mise.toml .mise.toml].any? { |f| file?(folder, f) || file?("", f) }
        @notes << "No .ruby-version in #{label(folder)}: it uses the server's Ruby"
      end

      prepare = "RAILS_ENV=test bin/rails db:prepare && " if file?(folder, "bin/rails") && file?(folder, "config/database.yml")
      if folder?(folder, "spec") then in_folder(@tests, folder, "#{prepare}bundle exec rspec")
      elsif folder?(folder, "test")
        in_folder(@tests, folder, "#{prepare}#{file?(folder, "bin/rails") ? "bin/rails test" : "bundle exec rake test"}")
      else @notes << "No tests found in #{label(folder)}"
      end
    end

    def node(folder)
      lock, install = LOCKFILES.find { |name, _| file?(folder, name) }
      # Part of a workspace: installed from the folder above.
      return if !lock && parents(folder).any? { |parent| file?(parent, "package.json") }

      in_folder(@dependencies, folder, install || "npm install")
      package = begin
        JSON.parse(read(folder, "package.json").to_s)
      rescue JSON::ParserError
        @notes << "#{File.join(label(folder), "package.json")} isn't valid JSON"
        return
      end
      return unless package.is_a?(Hash)

      libraries = [ package["dependencies"], package["devDependencies"] ].grep(Hash).flat_map(&:keys)
      @databases << "postgres" if libraries.intersect?(%w[pg postgres])
      @databases << "mysql" if libraries.intersect?(%w[mysql mysql2])

      scripts = package["scripts"].is_a?(Hash) ? package["scripts"] : {}
      check = NODE_CHECKS.find { |name| scripts[name].present? && !scripts[name].to_s.include?("no test specified") }
      if check
        in_folder(@tests, folder, "CI=1 npm run #{check}")
        @notes << "No tests in #{label(folder)}: proposing its \"#{check}\" script instead" if check != "test"
      else
        @notes << "No tests found in #{label(folder)}"
      end
    end

    # In a virtualenv in the project's home, outside the repository.
    def python(folder)
      unless [ "", folder ].any? { |f| %w[.python-version .tool-versions mise.toml .mise.toml].any? { |v| file?(f, v) } }
        in_folder(@languages, "", "mise use --global python@3.13")
        @notes << "No .python-version in #{label(folder)}: proposing Python 3.13"
      end
      venv = "~/venvs/#{folder.empty? ? "root" : folder.gsub(/[^A-Za-z0-9_.-]+/, "-")}"
      in_folder(@dependencies, folder, "python3 -m venv #{venv} && #{venv}/bin/pip install -q -r requirements.txt")
      requirements = read(folder, "requirements.txt").to_s
      @databases << "postgres" if requirements.match?(/^psycopg/i)
      @databases << "mysql" if requirements.match?(/^(?:mysqlclient|pymysql)/i)

      if requirements.match?(/^pytest\b/i) then in_folder(@tests, folder, "#{venv}/bin/python -m pytest")
      elsif folder?(folder, "tests") then in_folder(@tests, folder, "#{venv}/bin/python -m unittest discover -s tests")
      else @notes << "No tests found in #{label(folder)}"
      end
    end

    def path(folder, name) = folder.empty? ? name : "#{folder}/#{name}"

    def file?(folder, name) = file_set.include?(path(folder, name))

    def file_set = (@file_set ||= @files.to_set)

    def folder?(folder, name) = @files.any? { |f| f.start_with?("#{path(folder, name)}/") }

    def label(folder) = folder.empty? ? "the root folder" : folder

    def parents(folder)
      parts = folder.split("/")
      parts.each_index.map { |i| parts.first(i).join("/") }
    end

    def read(folder, name)
      return unless file?(folder, name)

      type, size = Git.object_info(@dir, @sha, path(folder, name))
      return if type != "blob" || size > MAX_FILE_BYTES

      Git.blob(@dir, @sha, path(folder, name)).force_encoding(Encoding::UTF_8).scrub
    end

    def in_folder(list, folder, command)
      line = folder.empty? ? command : "(cd #{Shellwords.escape(folder)} && #{command})"
      list << line unless list.include?(line)
    end

    def join(commands) = commands.join(" && ").presence
end
