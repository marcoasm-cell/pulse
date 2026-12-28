# Looks at what an agent run changed before it's pushed, and says why it should
# wait for someone's OK instead ([runs] in the config): too many files changed
# or deleted, files that decide how the project is built, deployed or
# configured, or what looks like a password or key.
module RunGuard
  # Known key formats: few false positives.
  SECRETS = {
    "a private key" => /-----BEGIN (?:[A-Z]+ )*PRIVATE KEY-----/,
    "an AWS access key" => /\b(?:AKIA|ASIA)[0-9A-Z]{16}\b/,
    "a GitHub token" => /\b(?:gh[pousr]_[A-Za-z0-9]{36,}|github_pat_[A-Za-z0-9_]{50,})/,
    "a GitLab token" => /\bglpat-[A-Za-z0-9_-]{20,}/,
    "an Anthropic key" => /\bsk-ant-[A-Za-z0-9_-]{30,}/,
    "a Google API key" => /\bAIza[0-9A-Za-z_-]{35}/,
    "a Slack token" => /\bxox[abeoprs]-[A-Za-z0-9-]{20,}/,
    "a Stripe live key" => /\b[rs]k_live_[A-Za-z0-9]{20,}/,
    "an npm token" => /\bnpm_[A-Za-z0-9]{36}\b/
  }.freeze
  # `password = "..."` and the like, with a long literal of letters and digits.
  ASSIGNED_SECRET = /(?:passw(?:or)?d|secret|token|api_?key|private_?key)["']?\s*(?:=>|[:=])\s*(["'])(?=[^"']*[0-9])(?=[^"']*[A-Za-z])[A-Za-z0-9+\/=_-]{16,}\1/i

  GLOB = File::FNM_PATHNAME | File::FNM_DOTMATCH | File::FNM_EXTGLOB
  MAX_LISTED = 5

  module_function

  # Why the changes between the commits `base` and `sha` should be held; empty
  # when they can be pushed.
  def reasons(dir, base, sha, limits = Pulse.settings.runs)
    changes = Git.changes(dir, base, sha)
    deleted = changes.count { |status, _| status == "D" }
    paths = changes.flat_map { |_, *paths| paths }
    protected_paths = paths.select { |path| limits.protected_paths.any? { |glob| File.fnmatch?(glob, path, GLOB) } }

    reasons = []
    if limits.max_files.positive? && changes.size > limits.max_files
      reasons << "it changes #{changes.size} files (the limit is #{limits.max_files})"
    end
    if limits.max_deletions.positive? && deleted > limits.max_deletions
      reasons << "it deletes #{deleted} files (the limit is #{limits.max_deletions})"
    end
    reasons << "it changes protected files: #{list(protected_paths)}" if protected_paths.any?
    if limits.check_secrets
      secrets = secrets_in(Git.patch(dir, base, sha))
      reasons << "it may contain secrets: #{list(secrets)}" if secrets.any?
    end
    reasons
  end

  # What the patch adds that looks like a secret, as "<kind> in <file>": never
  # the value itself.
  def secrets_in(patch)
    file = nil
    in_header = false
    patch.dup.force_encoding(Encoding::UTF_8).scrub.each_line(chomp: true).filter_map do |line|
      if line.start_with?("diff --git ")
        in_header = true
        next
      elsif in_header
        file = line.delete_prefix("+++ ").delete_prefix("b/").chomp("\t") if line.start_with?("+++ ")
        in_header = false if line.start_with?("@@")
        next
      end
      next unless line.start_with?("+")

      kind = SECRETS.find { |_, pattern| line.match?(pattern) }&.first
      kind ||= "a password or key" if line.match?(ASSIGNED_SECRET)
      "#{kind} in #{file}" if kind
    end.uniq
  end

  def list(items)
    items = items.uniq
    more = items.size - MAX_LISTED
    "#{items.first(MAX_LISTED).join(", ")}#{" and #{more} more" if more > 0}"
  end
end
