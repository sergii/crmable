# frozen_string_literal: true

# Minimal reference endpoints; authorization is checked on every request.
class OrganizationAccessController < ApplicationController
  def show
    membership = current_membership
    return head :not_found unless AccessPolicy.allowed?(session: Current.session, membership: membership)

    render json: { id: membership.organization_id }
  end

  def team
    membership = current_membership
    team = Team.find_by(id: params[:team_id], organization_id: membership&.organization_id) if membership
    return head :not_found unless team && AccessPolicy.allowed?(session: Current.session, membership: membership, team: team)

    render json: { id: team.id, organization_id: team.organization_id }
  end

  private

  def current_membership
    Membership.find_by(user_id: Current.user.id, organization_id: params[:organization_id])
  end
end
