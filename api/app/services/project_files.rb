# Browsing a project's repository at a commit. Read from git, never from the
# working copy: a run in progress, uncommitted leftovers or a symlink pointing
# out of the clone can't show anything but committed files.
class ProjectFiles
  MAX_FILE_BYTES = 1.megabyte

  class NotFound < StandardError; end

  # `type` is dir, file, symlink or submodule; `size` is nil but for files.
  Entry = Data.define(:name, :path, :type, :size)

  TYPES = { "040000" => "dir", "120000" => "symlink", "160000" => "submodule" }.freeze

  attr_reader :sha

  # At `ref` (a commit SHA, fetched when the clone doesn't have it), or the
  # work branch as last fetched.
  def initialize(project, ref = nil)
    @dir = project.dir
    @sha = if ref.present?
      raise NotFound, "not a commit SHA: #{ref}" unless ref.to_s.match?(/\A\h{7,64}\z/)

      begin
        Git.ensure_commit(@dir, ref, project.git_auth)
      rescue Git::Error
        raise NotFound, "commit #{ref} not found"
      end
      Git.resolve(@dir, ref) or raise NotFound, "commit #{ref} not found"
    else
      Git.resolve(@dir, "refs/remotes/origin/#{Project::WORK_BRANCH}") || Git.resolve(@dir, "HEAD") or
        raise NotFound, "the repository has no commits"
    end
  end

  # A repository-relative path without `.`, `..` or empty segments; "" is the root.
  def self.clean_path(path)
    path = path.to_s.strip.delete_prefix("/").delete_suffix("/")
    return "" if path.empty?

    parts = path.split("/", -1)
    raise NotFound, "invalid path" if parts.any? { |p| p.empty? || p == "." || p == ".." } || path.include?("\0")

    path
  end

  # The directory's entries: directories first, then by name.
  def tree(path)
    path = self.class.clean_path(path)
    type, = Git.object_info(@dir, sha, path)
    raise NotFound, "no directory #{path.inspect}" unless type == "tree"

    entries(path).sort_by { |e| [ e.type == "dir" ? 0 : 1, e.name.downcase, e.name ] }
  end

  # {path, type, size, binary, too_large, content}: content is the text, nil
  # for binary and too large files; a symlink's is where it points.
  def file(path)
    path = self.class.clean_path(path)
    raise NotFound, "no file at the root" if path.empty?

    entry = entries(File.dirname(path).delete_prefix(".")).find { |e| e.path == path }
    raise NotFound, "no file #{path.inspect}" unless entry && %w[file symlink].include?(entry.type)

    too_large = entry.size > MAX_FILE_BYTES
    bytes = Git.blob(@dir, sha, path) unless too_large
    text = bytes&.dup&.force_encoding(Encoding::UTF_8)
    binary = !too_large && (bytes.include?("\0") || !text.valid_encoding?)
    { path:, type: entry.type, size: entry.size, binary:, too_large:, content: (text unless binary || too_large) }
  end

  private
    # `git ls-tree -z --long`: "<mode> <type> <object> <size>\t<name>\0".
    def entries(path)
      prefix = path.empty? ? "" : "#{path}/"
      Git.ls_tree(@dir, sha, path).split("\0").map do |line|
        meta, name = line.split("\t", 2)
        mode, _type, _object, size = meta.split
        name = name.dup.force_encoding(Encoding::UTF_8).scrub
        Entry.new(name:, path: "#{prefix}#{name}", type: TYPES.fetch(mode, "file"), size: (size.to_i if size != "-"))
      end
    end
end
