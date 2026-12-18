package read

import (
	"context"
	"database/sql"
	"encoding/base64"
	"encoding/json"
	"net/url"
	"strconv"
	"strings"
	"time"

	"taraz/demo/internal/access"
	"taraz/demo/internal/core"
)

type UsageRow struct {
	ID          string `json:"id"`
	RequestID   string `json:"requestId"`
	KeyID       string `json:"keyId"`
	ProjectID   string `json:"projectId"`
	OrgID       string `json:"orgId"`
	ModelID     string `json:"modelId"`
	KeyPrefix   string `json:"keyPrefix"`
	ProjectName string `json:"projectName"`
	OrgName     string `json:"orgName"`
	ModelCode   string `json:"modelCode"`
	Input       int    `json:"input"`
	Output      int    `json:"output"`
	InputRate   string `json:"inputRate"`
	OutputRate  string `json:"outputRate"`
	Calculated  string `json:"calculated"`
	Charged     string `json:"charged"`
	Latency     int    `json:"latency"`
	Status      int    `json:"status"`
	RequestedAt string `json:"requestedAt"`
	Archived    bool   `json:"archived"`
}

const usageSelect = `SELECT TOP (@take) CONVERT(varchar(20), h.UsageLogID) AS id, LOWER(CONVERT(char(36), h.RequestID)) AS requestId,
	CONVERT(varchar(20), h.KeyID) AS keyId, CONVERT(varchar(20), p.ProjectID) AS projectId,
	CONVERT(varchar(20), p.OrgID) AS orgId, CONVERT(varchar(20), h.ModelID) AS modelId,
	k.KeyPrefix AS keyPrefix, p.ProjectName AS projectName, o.OrgName AS orgName, m.ModelCode AS modelCode,
	h.PromptTokens AS [input], h.CompletionTokens AS [output], CONVERT(varchar(32), h.AppliedInputRate) AS inputRate,
	CONVERT(varchar(32), h.AppliedOutputRate) AS outputRate, CONVERT(varchar(32), h.CalculatedCost) AS calculated,
	CONVERT(varchar(32), h.ChargedCost) AS charged, h.LatencyMs AS latency, h.StatusCode AS status,
	CONVERT(varchar(23), h.RequestedAt, 126) + 'Z' AS requestedAt, h.IsArchived AS archived
	FROM meter.UsageHistory AS h
	INNER JOIN iam.KeyMetadata AS k ON k.KeyID=h.KeyID
	INNER JOIN org.Projects AS p ON p.ProjectID=k.ProjectID
	INNER JOIN org.Organizations AS o ON o.OrgID=p.OrgID
	INNER JOIN models.Catalog AS m ON m.ModelID=h.ModelID`

type Filter struct {
	from, to     time.Time
	org, project int64
	status       int
	source       string
	query        string
	request      string
	period       string
	cursorAt     time.Time
	cursorID     int64
}

func ParseFilter(q url.Values, now time.Time, zone *time.Location) (Filter, error) {
	filter := Filter{
		to: now.UTC(), period: q.Get("period"), source: q.Get("source"),
		query: strings.TrimSpace(q.Get("q")), request: strings.ToLower(q.Get("request")),
	}
	var err error
	if value := q.Get("org"); value != "" {
		filter.org, err = core.Identifier(value, 32)
		if err != nil {
			return filter, err
		}
	}
	if value := q.Get("project"); value != "" {
		filter.project, err = core.Identifier(value, 32)
		if err != nil {
			return filter, err
		}
	}
	if value := q.Get("status"); value != "" {
		filter.status, err = strconv.Atoi(value)
		if err != nil || filter.status < 100 || filter.status > 599 {
			return filter, core.ErrInvalidInput
		}
	}
	if !core.Within(filter.query, 160) || (filter.request != "" && !core.ValidUUID(filter.request)) ||
		(filter.source != "" && filter.source != "active" && filter.source != "archive") {
		return filter, core.ErrInvalidInput
	}
	local := filter.to.In(zone)
	today := time.Date(local.Year(), local.Month(), local.Day(), 0, 0, 0, 0, zone)
	switch filter.period {
	case "", "all":
	case "month":
		filter.from = time.Date(local.Year(), local.Month(), 1, 0, 0, 0, 0, zone).UTC()
	case "week":
		filter.from = today.AddDate(0, 0, -6).UTC()
	case "30-days":
		filter.from = today.AddDate(0, 0, -29).UTC()
	default:
		return filter, core.ErrInvalidInput
	}
	if value := q.Get("from"); value != "" {
		filter.from, err = time.Parse(time.RFC3339Nano, value)
		if err != nil || filter.from.Year() < 1 || filter.from.Year() > 9999 {
			return filter, core.ErrInvalidInput
		}
		filter.from = filter.from.UTC()
	}
	if value := q.Get("to"); value != "" {
		filter.to, err = time.Parse(time.RFC3339Nano, value)
		if err != nil || filter.to.Year() < 1 || filter.to.Year() > 9999 {
			return filter, core.ErrInvalidInput
		}
		filter.to = filter.to.UTC()
	}
	if !filter.from.Before(filter.to) {
		return filter, core.ErrInvalidInput
	}
	if cursor := q.Get("cursor"); cursor != "" {
		decoded, decodeErr := base64.RawURLEncoding.DecodeString(cursor)
		date, id, found := strings.Cut(string(decoded), "|")
		if decodeErr != nil || !found || len(cursor) > 100 {
			return filter, core.ErrInvalidInput
		}
		filter.cursorAt, err = time.Parse(time.RFC3339Nano, date)
		if err != nil {
			return filter, core.ErrInvalidInput
		}
		filter.cursorID, err = core.Identifier(id, 64)
		if err != nil {
			return filter, core.ErrInvalidInput
		}
	}
	return filter, nil
}

func (s *Store) Usage(ctx context.Context, filter Filter, take int) ([]UsageRow, error) {
	conditions := []string{"h.RequestedAt < CONVERT(datetime2(3), @to)"}
	args := []any{sql.Named("to", filter.to), sql.Named("take", take)}
	actor := core.ActorFrom(ctx)
	if !actor.Operator && filter.org != 0 && filter.org != actor.OrgID {
		return nil, access.ErrDenied
	}
	predicate, scopeArgs, err := access.OrgPredicate(actor, "p.OrgID", access.WorkspaceRead)
	if err != nil {
		return nil, err
	}
	conditions = append(conditions, predicate)
	args = append(args, scopeArgs...)
	add := func(condition, name string, value any) {
		conditions = append(conditions, condition)
		args = append(args, sql.Named(name, value))
	}
	if !filter.from.IsZero() {
		add("h.RequestedAt >= CONVERT(datetime2(3), @from)", "from", filter.from)
	}
	if filter.org != 0 {
		add("p.OrgID=@org", "org", filter.org)
	}
	if filter.project != 0 {
		add("p.ProjectID=@project", "project", filter.project)
	}
	if filter.status != 0 {
		add("h.StatusCode=@status", "status", filter.status)
	}
	if filter.source != "" {
		add("h.IsArchived=@archived", "archived", filter.source == "archive")
	}
	if filter.request != "" {
		add("h.RequestID=CONVERT(uniqueidentifier,@request)", "request", filter.request)
	}
	if filter.query != "" {
		add(`(CHARINDEX(LOWER(@q), LOWER(CONVERT(char(36), h.RequestID))) > 0 OR
			CHARINDEX(LOWER(@q), LOWER(m.ModelCode)) > 0 OR CHARINDEX(LOWER(@q), LOWER(k.KeyPrefix)) > 0)`, "q", filter.query)
	}
	if filter.cursorID != 0 {
		add(`(h.RequestedAt < CONVERT(datetime2(3), @cursorTime) OR
			(h.RequestedAt = CONVERT(datetime2(3), @cursorTime) AND h.UsageLogID < @cursorID))`, "cursorTime", filter.cursorAt.UTC())
		args = append(args, sql.Named("cursorID", filter.cursorID))
	}
	return s.loadUsage(ctx, " WHERE "+strings.Join(conditions, " AND ")+" ORDER BY h.RequestedAt DESC, h.UsageLogID DESC", args...)
}

func (s *Store) loadUsage(ctx context.Context, constraint string, args ...any) ([]UsageRow, error) {
	data, err := s.readJSON(ctx, usageSelect+constraint, args...)
	if err != nil {
		return nil, err
	}
	var rows []UsageRow
	err = json.Unmarshal(data, &rows)
	return rows, err
}

func reportStart(filter Filter) time.Time {
	if filter.from.IsZero() {
		return time.Date(1, time.January, 1, 0, 0, 0, 0, time.UTC)
	}
	return filter.from
}

func (s *Store) UsageByID(ctx context.Context, id int64) (UsageRow, error) {
	predicate, scopeArgs, err := access.OrgPredicate(core.ActorFrom(ctx), "p.OrgID", access.WorkspaceRead)
	if err != nil {
		return UsageRow{}, err
	}
	args := append([]any{sql.Named("take", 1), sql.Named("id", id)}, scopeArgs...)
	rows, err := s.loadUsage(ctx, " WHERE h.UsageLogID=@id AND "+predicate, args...)
	if err != nil {
		return UsageRow{}, err
	}
	if len(rows) != 1 {
		return UsageRow{}, sql.ErrNoRows
	}
	return rows[0], nil
}

func (s *Store) ProjectUsage(ctx context.Context, project int64, filter Filter) (json.RawMessage, error) {
	actor := core.ActorFrom(ctx)
	if !actor.Operator {
		if filter.org != 0 && filter.org != actor.OrgID {
			return nil, access.ErrDenied
		}
		if (filter.project != 0 && filter.project != project) || filter.status != 0 || filter.source != "" || filter.query != "" || filter.request != "" || filter.cursorID != 0 {
			return nil, core.ErrInvalidInput
		}
	}
	predicate, scopeArgs, err := access.OrgPredicate(actor, "p.OrgID", access.WorkspaceRead)
	if err != nil {
		return nil, err
	}
	var found int
	if err := s.db.QueryRowContext(ctx, "SELECT ProjectID FROM org.Projects p WHERE ProjectID=@project AND "+predicate,
		append([]any{sql.Named("project", project)}, scopeArgs...)...).Scan(&found); err != nil {
		return nil, err
	}
	return s.readJSON(ctx, `SELECT CONVERT(varchar(20), ModelID) AS modelId, ModelCode AS modelCode,
		RequestCount AS requestCount, TotalPromptTokens AS promptTokens, TotalCompletionTokens AS completionTokens,
		CONVERT(varchar(48), TotalCalculatedCost) AS calculatedCost, CONVERT(varchar(48), TotalChargedCost) AS chargedCost,
		AvgLatencyMs AS averageLatencyMs, FailedRequests AS failedRequests
		FROM [read].ProjectUsage(@project, CONVERT(datetime2(3), @from), CONVERT(datetime2(3), @to))
		WHERE EXISTS (SELECT 1 FROM org.Projects p WHERE p.ProjectID=@project AND `+predicate+`)
		ORDER BY TotalChargedCost DESC, ModelID`, append([]any{sql.Named("project", project),
		sql.Named("from", reportStart(filter)), sql.Named("to", filter.to)}, scopeArgs...)...)
}
