# The current user's organizations (`/api/organizations`): any user can start
# one (as its admin); its admins rename it and set its logo. Switching to one
# gives a new token, for that organization.
class Api::OrganizationsController < Api::BaseController
  # → [{id, name, role, logo_updated_at}], in the order the user joined them.
  def index
    render json: memberships.map(&:organization_json)
  end

  # POST {name}
  def create
    organization = Organization.new(name: params.require(:name))
    bad_request!(organization.errors.full_messages.to_sentence) unless organization.valid?

    organization = Organization.create_for!(current_user, name: organization.name)
    render json: membership(organization.id).organization_json, status: :created
  end

  # PATCH {name}: admins only.
  def update
    member = membership(params[:id])
    forbidden!("only the organization's admins can rename it") unless member.admin?

    organization = member.organization
    organization.name = params.require(:name)
    bad_request!(organization.errors.full_messages.to_sentence) unless organization.valid?
    organization.save!
    render json: member.organization_json
  end

  # POST → {token, user}: a token for working in this organization.
  def switch
    render json: auth_response(current_user, membership(params[:id]).organization)
  end

  # GET: the logo, for any member.
  def logo
    logo = membership(params[:id]).organization.logo or not_found!("no logo")
    send_data logo.data, type: logo.content_type, filename: logo.filename, disposition: "inline"
  end

  # PUT {data, content_type?}: data base64 (or a data: URL, which carries its
  # content type). Admins only.
  def update_logo
    member = admin_membership(params[:id])
    member.organization.update_logo!(*logo_param)
    render json: member.organization_json
  end

  # DELETE: admins only.
  def destroy_logo
    member = admin_membership(params[:id])
    member.organization.update_logo!
    render json: member.organization_json
  end

  private
    def admin_membership(id)
      membership(id).tap do |member|
        forbidden!("only the organization's admins can change its logo") unless member.admin?
      end
    end

    # The `data` (and `content_type`) params as [content_type, bytes].
    def logo_param
      data = params.require(:data).to_s
      content_type = params[:content_type].to_s.presence
      if (url = data.match(/\Adata:([^;,]+);base64,/))
        content_type ||= url[1]
        data = url.post_match
      end
      types = OrganizationLogo::TYPES.keys
      bad_request!("the logo must be one of: #{types.join(", ")}") unless types.include?(content_type)
      bytes = begin
        Base64.strict_decode64(data.delete("\r\n"))
      rescue ArgumentError
        bad_request!("logo data must be base64")
      end
      bad_request!("the logo is empty") if bytes.empty?
      bad_request!("the logo can be at most #{OrganizationLogo::MAX_BYTES / 1024 / 1024} MB") if bytes.bytesize > OrganizationLogo::MAX_BYTES
      [ content_type, bytes ]
    end

    def memberships
      current_user.organization_memberships.includes(:organization).order(:created_at, :organization_id)
    end

    def membership(id)
      memberships.find_by!(organization_id: id)
    end
end
