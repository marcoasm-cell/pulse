# The current user's organizations (`/api/organizations`): any user can start
# one (as its admin); its admins rename it. Switching to one gives a new token,
# for that organization.
class Api::OrganizationsController < Api::BaseController
  # → [{id, name, role}], in the order the user joined them.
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

  private
    def memberships
      current_user.organization_memberships.includes(:organization).order(:created_at, :organization_id)
    end

    def membership(id)
      memberships.find_by!(organization_id: id)
    end
end
