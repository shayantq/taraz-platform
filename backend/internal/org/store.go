package org

import (
	"context"
	"database/sql"
	"errors"
	"net/mail"
	"strings"

	mssql "github.com/microsoft/go-mssqldb"

	"taraz/demo/internal/core"
	"taraz/demo/internal/core/sqlserver"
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
	err := s.db.QueryRowContext(ctx, `EXEC dbo.sp_SaveTarazOrganization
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
	err = s.db.QueryRowContext(ctx, `INSERT dbo.Projects (OrgID, ProjectName, ProjectBudgetCap, IsActive)
		OUTPUT inserted.ProjectID SELECT OrgID, @name, @budget, @active FROM dbo.Organizations WHERE OrgID=@org`,
		sql.Named("org", orgID), sql.Named("name", name), sql.Named("budget", budget),
		sql.Named("active", *input.Active)).Scan(&id)
	return id, projectError(err)
}

func (s *Store) UpdateProject(ctx context.Context, id int64, input ProjectDraft) error {
	name, budget, err := projectFields(input)
	if err != nil {
		return err
	}
	err = sqlserver.Affected(s.db.ExecContext(ctx,
		`UPDATE dbo.Projects SET ProjectName=@name, ProjectBudgetCap=@budget, IsActive=@active WHERE ProjectID=@id`,
		sql.Named("id", id), sql.Named("name", name), sql.Named("budget", budget), sql.Named("active", *input.Active)))
	return projectError(err)
}
