package httpapi

import (
	"context"
	"encoding/json"
	"time"

	"taraz/demo/internal/funds"
	"taraz/demo/internal/iam"
	"taraz/demo/internal/meter"
	"taraz/demo/internal/org"
	"taraz/demo/internal/price"
	"taraz/demo/internal/read"
)

type sessions interface {
	Authenticate(string, string, time.Time) (string, iam.Session, error)
	Lookup(string, time.Time) (iam.Session, bool)
	Revoke(string)
}

type organizationCommands interface {
	SaveOrganization(context.Context, *int64, org.OrganizationDraft) (int64, error)
	CreateProject(context.Context, int64, org.ProjectDraft) (int64, error)
	UpdateProject(context.Context, int64, org.ProjectDraft) error
}

type keyCommands interface {
	Issue(context.Context, int64, iam.KeyDraft, time.Time) (int64, string, error)
	Rotate(context.Context, int64) (int64, string, error)
	Revoke(context.Context, int64) error
}

type financialCommands interface {
	TopUp(context.Context, int64, string, funds.TopUpInput) (funds.TopUpReceipt, error)
	ApplySimulation(context.Context, string, string, meter.Simulation) (funds.SimulationReceipt, int64, error)
}

type readModel interface {
	Snapshot(context.Context) (map[string]json.RawMessage, error)
	List(context.Context, read.Collection) (json.RawMessage, error)
	Item(context.Context, read.Collection, int64) (json.RawMessage, error)
	Related(context.Context, read.Collection, int64) (json.RawMessage, error)
	Usage(context.Context, read.Filter, int) ([]read.UsageRow, error)
	UsageByID(context.Context, int64) (read.UsageRow, error)
	ProjectUsage(context.Context, int64, read.Filter) (json.RawMessage, error)
	Dashboard(context.Context, string, read.Filter) (json.RawMessage, error)
	Overview(context.Context, int64, int, time.Time) (map[string]any, error)
	Export(context.Context, string, read.Filter) (read.ExportFile, error)
	Archive(context.Context) (int, error)
}

// Dependencies are the ports needed by the v1 demo adapter.
type Dependencies struct {
	Sessions      sessions
	Organizations organizationCommands
	Keys          keyCommands
	Funds         financialCommands
	Read          readModel
	UpdateModel   func(context.Context, int64, price.ModelDraft) error
	MarkAlertRead func(context.Context, int64) error
	Ready         func(context.Context) error
	Zone          *time.Location
	SecureCookies bool
}
