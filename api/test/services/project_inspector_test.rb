require "test_helper"

class ProjectInspectorTest < ActiveSupport::TestCase
  setup do
    @tmp = Dir.mktmpdir("pulse-inspector-test")
    sh(@tmp, "init", "-b", "main")
  end

  teardown { FileUtils.rm_rf(@tmp) }

  test "a Rails API, a web app and a Python service in one repository" do
    p = inspect_files(
      "backend/.ruby-version" => "3.4.2\n", "backend/Gemfile" => "gem \"pg\"\n", "backend/Gemfile.lock" => "GEM\n  specs:\n    pg (1.7.0)\n",
      "backend/bin/rails" => "", "backend/config/database.yml" => "", "backend/test/a_test.rb" => "",
      "frontend/package.json" => { scripts: { check: "svelte-check", build: "vite build" } }.to_json, "frontend/package-lock.json" => "{}",
      "tracker/requirements.txt" => "numpy\n", "tracker/tests/test_a.py" => "",
      "frontend/node_modules/x/package.json" => "{}")
    assert_equal "(cd backend && mise install) && mise use --global python@3.13", p.languages_command
    assert_equal "(cd backend && bundle install) && (cd frontend && npm ci) && " \
      "(cd tracker && python3 -m venv ~/venvs/tracker && ~/venvs/tracker/bin/pip install -q -r requirements.txt)", p.dependencies_command
    assert_equal "(cd backend && RAILS_ENV=test bin/rails db:prepare && bin/rails test) && (cd frontend && CI=1 npm run check) && " \
      "(cd tracker && ~/venvs/tracker/bin/python -m unittest discover -s tests)", p.test_command
    assert_equal %w[postgres], p.databases
    assert_includes p.notes, "No tests in frontend: proposing its \"check\" script instead"
  end

  test "a Node project at the root, with a workspace" do
    p = inspect_files(".nvmrc" => "20", "pnpm-lock.yaml" => "",
      "package.json" => { scripts: { test: "vitest" }, dependencies: { mysql2: "3" } }.to_json,
      "packages/ui/package.json" => { scripts: { test: "vitest" } }.to_json)
    assert_equal [ "mise install", "npx --yes pnpm install --frozen-lockfile", "CI=1 npm run test", %w[mysql], [] ],
      [ p.languages_command, p.dependencies_command, p.test_command, p.databases, p.notes ]
  end

  test "npm's placeholder test, broken JSON, odd folder names and unknown languages" do
    p = inspect_files("my app/package.json" => { scripts: { test: "echo \"Error: no test specified\" && exit 1" } }.to_json,
      "bad/package.json" => "{", "go.mod" => "module x")
    assert_equal "(cd bad && npm install) && (cd my\\ app && npm install)", p.dependencies_command
    assert_nil p.test_command
    assert_equal [ "Go found in the root folder: add its commands yourself", "bad/package.json isn't valid JSON",
      "No tests found in my app" ], p.notes
  end

  test "nothing to propose" do
    p = inspect_files("README.md" => "hi")
    assert_equal [ nil, nil, nil, [], [] ], p.to_h.values
  end

  private
    def inspect_files(files)
      files.each do |path, text|
        file = File.join(@tmp, path)
        FileUtils.mkdir_p(File.dirname(file))
        File.write(file, text)
      end
      sh(@tmp, "add", "-Af")
      sh(@tmp, "-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "-m", "x")
      ProjectInspector.new(@tmp, "HEAD").proposal
    end
end
