namespace :pulse do
  desc "Checks agent runs can start in the sandbox (bubblewrap)"
  task sandbox_check: :environment do
    if Sandbox.enabled?
      Sandbox.check!
      puts "sandbox OK (#{Pulse.settings.sandbox.bwrap})"
    else
      puts "sandbox off ([sandbox] enabled = false): agent runs are not isolated"
    end
  rescue Sandbox::Error => e
    abort e.message
  end
end
