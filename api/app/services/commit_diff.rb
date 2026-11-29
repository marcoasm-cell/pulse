# What a run changed: its commit's files, each with its patch, read from the
# project's clone (nothing is stored). Big patches are left out so one lock
# file or generated file doesn't blow up the response.
class CommitDiff
  MAX_FILE_BYTES = 256.kilobytes
  MAX_TOTAL_BYTES = 2.megabytes

  # `status` is added, deleted, renamed or modified; `patch` is nil for binary
  # files and when `too_large`.
  FileChange = Data.define(:path, :old_path, :status, :additions, :deletions, :binary, :patch, :too_large)

  def self.for(project, sha)
    raise Git::Error, "not a commit SHA: #{sha}" unless sha.to_s.match?(/\A\h{7,64}\z/)

    numstat, patch = Git.show(project.dir, sha, project.git_auth)
    new(numstat, patch)
  end

  attr_reader :files

  def initialize(numstat, patch)
    stats = parse_numstat(scrub(numstat))
    patches = scrub(patch).split(/^(?=diff --git )/).select { |p| p.start_with?("diff --git ") }
    # Both list the files in the same order.
    patches = [] if patches.size != stats.size
    total = 0
    @files = stats.each_with_index.map do |(path, old_path, additions, deletions), i|
      text = patches[i]
      binary = additions.nil?
      too_large = !binary && text && (text.bytesize > MAX_FILE_BYTES || total + text.bytesize > MAX_TOTAL_BYTES)
      total += text.bytesize if text && !binary && !too_large
      FileChange.new(path:, old_path:, status: status(text, old_path), additions: additions || 0, deletions: deletions || 0,
        binary:, patch: (text unless binary || too_large), too_large: !!too_large)
    end
  end

  def as_json(*)
    {
      files: files.map(&:to_h),
      additions: files.sum(&:additions),
      deletions: files.sum(&:deletions)
    }
  end

  private
    def scrub(text) = text.dup.force_encoding(Encoding::UTF_8).scrub

    # `git show --numstat -z`: "<added>\t<deleted>\t<path>\0", or for a rename
    # "<added>\t<deleted>\t\0<old path>\0<new path>\0"; "-" counts for binary files.
    def parse_numstat(text)
      fields = text.split("\0")
      stats = []
      until fields.empty?
        additions, deletions, path = fields.shift.sub(/\A\n+/, "").split("\t", 3)
        old_path = nil
        if path.blank?
          old_path = fields.shift
          path = fields.shift
        end
        stats << [ path, old_path, additions == "-" ? nil : additions.to_i, deletions == "-" ? nil : deletions.to_i ]
      end
      stats
    end

    def status(patch, old_path)
      return "renamed" if old_path
      return "modified" unless patch

      header = patch.lines.take_while { |l| !l.start_with?("@@", "---", "Binary files") }.join
      if header.match?(/^new file mode /) then "added"
      elsif header.match?(/^deleted file mode /) then "deleted"
      else "modified"
      end
    end
end
