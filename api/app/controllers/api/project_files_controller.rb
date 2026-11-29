# A project's repository, read-only, for anyone who can see the project:
# `ref` is a commit SHA (e.g. a run's), or empty for the work branch as last
# fetched. See ProjectFiles.
class Api::ProjectFilesController < Api::BaseController
  # GET ?path=&ref= → {sha, path, entries: [{name, path, type, size}]}
  def tree
    files = project_files
    path = ProjectFiles.clean_path(params[:path])
    render json: { sha: files.sha, path:, entries: files.tree(path).map(&:to_h) }
  rescue ProjectFiles::NotFound => e
    not_found!(e.message)
  end

  # GET ?path=&ref= → {sha, path, type, size, binary, too_large, content}
  def show
    files = project_files
    render json: { sha: files.sha, **files.file(params[:path]) }
  rescue ProjectFiles::NotFound => e
    not_found!(e.message)
  end

  private
    def project_files
      project = current_projects.find(params[:project_id])
      conflict!("project is #{project.status}; its repository isn't cloned") unless project.ready?

      ProjectFiles.new(project, params[:ref].presence)
    rescue Git::Error => e
      conflict!("cannot read the repository: #{e.message}")
    end
end
