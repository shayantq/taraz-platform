package httpapi

import (
	"net/http"
	"strings"
	"time"

	"taraz/demo/internal/access"
	"taraz/demo/internal/core"
	"taraz/demo/internal/iam"
)

func (a *api) platformRoutes(mux *http.ServeMux) {
	mux.HandleFunc("GET /api/v2/session/scopes", a.withSession("identity", a.listScopes))
	mux.HandleFunc("POST /api/v2/session/scope", a.withSession("identity", a.switchScope))
	mux.HandleFunc("POST /api/v2/platform/users", a.authenticated(a.createUser))
	mux.HandleFunc("POST /api/v2/platform/tenants", a.authenticated(a.createTenant))
	mux.HandleFunc("POST /api/v2/platform/tenants/{tenantId}/organizations", a.authenticated(a.assignOrganization))
	mux.HandleFunc("POST /api/v2/platform/tenants/{tenantId}/gateway", a.authenticated(a.gatewayGrant))
	mux.HandleFunc("POST /api/v2/platform/organizations/{orgId}/members", a.authenticated(a.setMember))
	mux.HandleFunc("GET /api/v2/organization/access", a.permitted(access.MembersManage, a.organizationAccess))
	mux.HandleFunc("POST /api/v2/organization/members", a.permitted(access.MembersManage, a.setMember))
	mux.HandleFunc("POST /api/v2/organization/teams", a.permitted(access.MembersManage, a.createTeam))
	mux.HandleFunc("POST /api/v2/organization/teams/{teamId}/members", a.permitted(access.MembersManage, a.setTeamMember))
	mux.HandleFunc("GET /api/v2/organization/audit", a.permitted(access.AuditRead, a.organizationAudit))
	mux.HandleFunc("POST /api/v2/gateway/access-check", a.permitted(access.GatewayTest, a.checkGateway))
}

func (a *api) listScopes(w http.ResponseWriter, r *http.Request) {
	items, err := a.Identity.ListScopes(r.Context())
	if err != nil {
		fail(w, err, "")
		return
	}
	writeJSON(w, 200, pageResponse{Items: items})
}

func (a *api) switchScope(w http.ResponseWriter, r *http.Request) {
	var input struct{ OrganizationID string }
	if err := decode(w, r, &input); err != nil {
		fail(w, err, "")
		return
	}
	org, err := core.Identifier(input.OrganizationID, 32)
	if err != nil {
		fail(w, err, "")
		return
	}
	token, session, err := a.Identity.SwitchScope(r.Context(), requestToken(r), org)
	if err != nil {
		fail(w, err, "")
		return
	}
	age := max(1, int(time.Until(session.Expires).Seconds()))
	a.setSessionCookie(w, token, age)
	writeJSON(w, 200, session)
}

func (a *api) createUser(w http.ResponseWriter, r *http.Request) {
	var input iam.UserDraft
	if err := decode(w, r, &input); err != nil {
		fail(w, err, "")
		return
	}
	id, err := a.Identity.CreateUser(r.Context(), input)
	if err != nil {
		fail(w, err, "")
		return
	}
	writeID(w, 201, id)
}

func (a *api) createTenant(w http.ResponseWriter, r *http.Request) {
	var input struct{ Name string }
	if err := decode(w, r, &input); err != nil {
		fail(w, err, "")
		return
	}
	id, err := a.Tenants.CreateTenant(r.Context(), input.Name)
	if err != nil {
		fail(w, err, "")
		return
	}
	writeID(w, 201, id)
}

func (a *api) assignOrganization(w http.ResponseWriter, r *http.Request) {
	tenant, err := core.Identifier(r.PathValue("tenantId"), 32)
	if err != nil {
		fail(w, err, "")
		return
	}
	var input struct{ OrganizationID string }
	if err = decode(w, r, &input); err != nil {
		fail(w, err, "")
		return
	}
	org, err := core.Identifier(input.OrganizationID, 32)
	if err == nil {
		err = a.Tenants.AssignTenantOrganization(r.Context(), tenant, org)
	}
	if err != nil {
		fail(w, err, "")
		return
	}
	w.WriteHeader(204)
}

func (a *api) gatewayGrant(w http.ResponseWriter, r *http.Request) {
	tenant, err := core.Identifier(r.PathValue("tenantId"), 32)
	if err != nil {
		fail(w, err, "")
		return
	}
	var input access.GatewayGrant
	if err = decode(w, r, &input); err != nil {
		fail(w, err, "")
		return
	}
	if err = a.SetGatewayGrant(r.Context(), tenant, input); err != nil {
		fail(w, err, "")
		return
	}
	w.WriteHeader(204)
}

func (a *api) setMember(w http.ResponseWriter, r *http.Request) {
	actor := core.ActorFrom(r.Context())
	org := actor.OrgID
	if pathID := r.PathValue("orgId"); pathID != "" {
		var err error
		org, err = core.Identifier(pathID, 32)
		if err != nil {
			fail(w, err, "")
			return
		}
	}
	var input iam.MembershipDraft
	if err := decode(w, r, &input); err != nil {
		fail(w, err, "")
		return
	}
	if org == 0 {
		fail(w, forbidden, "")
		return
	}
	if err := a.Identity.SetMembership(r.Context(), org, input); err != nil {
		fail(w, err, "")
		return
	}
	w.WriteHeader(204)
}

func (a *api) organizationAccess(w http.ResponseWriter, r *http.Request) {
	data, err := a.Identity.OrganizationAccess(r.Context())
	if err != nil {
		fail(w, err, "")
		return
	}
	writeJSON(w, 200, data)
}

func (a *api) createTeam(w http.ResponseWriter, r *http.Request) {
	var input struct{ Name string }
	if err := decode(w, r, &input); err != nil {
		fail(w, err, "")
		return
	}
	id, err := a.Tenants.CreateTeam(r.Context(), input.Name)
	if err != nil {
		fail(w, err, "")
		return
	}
	writeID(w, 201, id)
}

func (a *api) setTeamMember(w http.ResponseWriter, r *http.Request) {
	id, err := core.Identifier(r.PathValue("teamId"), 32)
	if err != nil {
		fail(w, err, "")
		return
	}
	var input iam.TeamMembershipDraft
	if err = decode(w, r, &input); err != nil {
		fail(w, err, "")
		return
	}
	if err = a.Identity.SetTeamMember(r.Context(), id, input); err != nil {
		fail(w, err, "")
		return
	}
	w.WriteHeader(204)
}

func (a *api) organizationAudit(w http.ResponseWriter, r *http.Request) {
	data, err := a.Audit.OrganizationEvents(r.Context())
	if err != nil {
		fail(w, err, "")
		return
	}
	writeJSON(w, 200, pageResponse{Items: data})
}

func (a *api) checkGateway(w http.ResponseWriter, r *http.Request) {
	var input struct{ Scope string }
	if err := decode(w, r, &input); err != nil {
		fail(w, err, "")
		return
	}
	scheme, secret, ok := strings.Cut(r.Header.Get("Authorization"), " ")
	if !ok || !strings.EqualFold(scheme, "Bearer") || secret == "" || len(secret) > 256 || strings.ContainsAny(secret, " \t\r\n") {
		fail(w, forbidden, "")
		return
	}
	admission, err := a.CheckGatewayKey(r.Context(), secret, input.Scope)
	if err != nil {
		fail(w, err, "")
		return
	}
	writeJSON(w, 200, admission)
}
