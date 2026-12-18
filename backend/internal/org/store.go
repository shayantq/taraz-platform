package org

import (
	"context"
	"database/sql"
	"errors"
	"net/mail"
	"strings"

	mssql "github.com/microsoft/go-mssqldb"

	"taraz/demo/internal/core"
)

var ErrDuplicateProject = errors.New("duplicate project name")

type Store struct{ db *sql.DB }

func New(db *sql.DB) *Store { return &Store{db: db} }

type OrganizationDraft struct {
	Name, Email, Phone, Status string
	ParentID, Budget           *string
}

func (s *Store) SaveOrganization(ctx context.Context, orgID *int64, input OrganizationDraft) (int64, error) {
	name := strings.TrimSpace(input.Name)
	email := strings.ToLower(strings.TrimSpace(input.Email))
	phone := strings.TrimSpace(input.Phone)
	status, validStatus := map[string]string{"active": "Active", "closed": "Closed", "suspended": "Suspended"}[input.Status]
	parsed, mailErr := mail.ParseAddress(email)
	if name == "" || !core.Within(name, 160) || !core.Within(email, 254) || !core.Within(phone, 32) ||
		!validStatus || mailErr != nil || parsed.Address != email {
		return 0, core.ErrInvalidInput
	}
	var idParam, parentID, budget any
	if orgID != nil {
		idParam = *orgID
	}
	if input.ParentID != nil {
		value, err := core.Identifier(*input.ParentID, 32)
		if err != nil {
			return 0, err
		}
		parentID = value
	}
	if input.Budget != nil {
		value, err := core.Decimal(*input.Budget, 2, 16)
		if err != nil {
			return 0, err
		}
		budget = value
	}
	var id int64
	err := s.db.QueryRowContext(ctx, `EXEC org.SaveOrganization
		@OrgID=@org, @Name=@name, @Email=@email, @Phone=@phone, @ParentID=@parent, @Budget=@budget, @Status=@status`,
		sql.Named("org", idParam), sql.Named("name", name), sql.Named("email", email), sql.Named("phone", phone),
		sql.Named("parent", parentID), sql.Named("budget", budget), sql.Named("status", status)).Scan(&id)
	return id, err
}

type ProjectDraft struct {
	Name, Budget string
	Active       *bool
}

func projectFields(input ProjectDraft) (string, string, error) {
	name := strings.TrimSpace(input.Name)
	budget, err := core.Decimal(input.Budget, 2, 16)
	if name == "" || !core.Within(name, 160) || input.Active == nil || err != nil || strings.Trim(budget, "0.") == "" {
		return "", "", core.ErrInvalidInput
	}
	return name, budget, nil
}

func projectError(err error) error {
	var conflict mssql.Error
	if errors.As(err, &conflict) && (conflict.Number == 2601 || conflict.Number == 2627) {
		return ErrDuplicateProject
	}
	return err
}

func (s *Store) CreateProject(ctx context.Context, orgID int64, input ProjectDraft) (int64, error) {
	name, budget, err := projectFields(input)
	if err != nil {
		return 0, err
	}
	var id int64
	err = s.db.QueryRowContext(ctx, `EXEC org.CreateProject @OrgID=@org, @Name=@name, @Budget=@budget, @Active=@active`,
		sql.Named("org", orgID), sql.Named("name", name), sql.Named("budget", budget),
		sql.Named("active", *input.Active)).Scan(&id)
	return id, projectError(err)
}

func (s *Store) UpdateProject(ctx context.Context, id int64, input ProjectDraft) error {
	name, budget, err := projectFields(input)
	if err != nil {
		return err
	}
	_, err = s.db.ExecContext(ctx,
		`EXEC org.UpdateProject @ProjectID=@id, @Name=@name, @Budget=@budget, @Active=@active`,
		sql.Named("id", id), sql.Named("name", name), sql.Named("budget", budget), sql.Named("active", *input.Active))
	return projectError(err)
}

func (s *Store) CreateTenant(ctx context.Context, name string) (int64, error) {
	name = strings.TrimSpace(name)
	if name == "" || !core.Within(name, 160) {
		return 0, core.ErrInvalidInput
	}
	var id int64
	err := s.db.QueryRowContext(ctx, `EXEC org.CreateTenant @ActorID=@actor,@Name=@name`, sql.Named("actor", core.ActorFrom(ctx).UserID), sql.Named("name", name)).Scan(&id)
	return id, err
}

func (s *Store) AssignTenantOrganization(ctx context.Context, tenant, org int64) error {
	_, err := s.db.ExecContext(ctx, `EXEC org.AssignTenantOrganization @ActorID=@actor,@TenantID=@tenant,@OrgID=@org`,
		sql.Named("actor", core.ActorFrom(ctx).UserID), sql.Named("tenant", tenant), sql.Named("org", org))
	return err
}

func (s *Store) CreateTeam(ctx context.Context, name string) (int64, error) {
	name = strings.TrimSpace(name)
	if name == "" || !core.Within(name, 160) {
		return 0, core.ErrInvalidInput
	}
	actor := core.ActorFrom(ctx)
	var id int64
	err := s.db.QueryRowContext(ctx, `EXEC org.CreateTeam @ActorID=@actor,@TenantID=@tenant,@OrgID=@org,@Name=@name`,
		sql.Named("actor", actor.UserID), sql.Named("tenant", actor.TenantID), sql.Named("org", actor.OrgID), sql.Named("name", name)).Scan(&id)
	return id, err
}
