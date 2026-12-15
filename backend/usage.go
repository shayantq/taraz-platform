package main

import (
	"context"
	"database/sql"
	"encoding/base64"
	"encoding/json"
	"net/http"
	"strconv"
	"strings"
	"time"
)

type usageRow struct {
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
	FROM dbo.vw_UsageHistory AS h
	INNER JOIN dbo.APIKeys AS k ON k.KeyID=h.KeyID
	INNER JOIN dbo.Projects AS p ON p.ProjectID=k.ProjectID
	INNER JOIN dbo.Organizations AS o ON o.OrgID=p.OrgID
	INNER JOIN dbo.AIModels AS m ON m.ModelID=h.ModelID`

type usageFilter struct {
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

func (a *api) readFilter(r *http.Request) (usageFilter, error) {
	q := r.URL.Query()
	filter := usageFilter{
		to: time.Now().UTC(), period: q.Get("period"), source: q.Get("source"),
		query: strings.TrimSpace(q.Get("q")), request: strings.ToLower(q.Get("request")),
	}
	var err error
	if value := q.Get("org"); value != "" {
		filter.org, err = identifier(value, 32)
		if err != nil {
			return filter, err
		}
	}
	if value := q.Get("project"); value != "" {
		filter.project, err = identifier(value, 32)
		if err != nil {
			return filter, err
		}
	}
	if value := q.Get("status"); value != "" {
		filter.status, err = strconv.Atoi(value)
		if err != nil || filter.status < 100 || filter.status > 599 {
			return filter, invalidInput
		}
	}
	if !within(filter.query, 160) || (filter.request != "" && !uuid.MatchString(filter.request)) ||
		(filter.source != "" && filter.source != "active" && filter.source != "archive") {
		return filter, invalidInput
	}
	local := filter.to.In(a.zone)
	today := time.Date(local.Year(), local.Month(), local.Day(), 0, 0, 0, 0, a.zone)
	switch filter.period {
	case "", "all":
	case "month":
		filter.from = time.Date(local.Year(), local.Month(), 1, 0, 0, 0, 0, a.zone).UTC()
	case "week":
		filter.from = today.AddDate(0, 0, -6).UTC()
	case "30-days":
		filter.from = today.AddDate(0, 0, -29).UTC()
	default:
		return filter, invalidInput
	}
	if value := q.Get("from"); value != "" {
		filter.from, err = time.Parse(time.RFC3339Nano, value)
		if err != nil || filter.from.Year() < 1 || filter.from.Year() > 9999 {
			return filter, invalidInput
		}
		filter.from = filter.from.UTC()
	}
	if value := q.Get("to"); value != "" {
		filter.to, err = time.Parse(time.RFC3339Nano, value)
		if err != nil || filter.to.Year() < 1 || filter.to.Year() > 9999 {
			return filter, invalidInput
		}
		filter.to = filter.to.UTC()
	}
	if !filter.from.Before(filter.to) {
		return filter, invalidInput
	}
	if cursor := q.Get("cursor"); cursor != "" {
		decoded, decodeErr := base64.RawURLEncoding.DecodeString(cursor)
		date, id, found := strings.Cut(string(decoded), "|")
		if decodeErr != nil || !found || len(cursor) > 100 {
			return filter, invalidInput
		}
		filter.cursorAt, err = time.Parse(time.RFC3339Nano, date)
		if err != nil {
			return filter, invalidInput
		}
		filter.cursorID, err = identifier(id, 64)
		if err != nil {
			return filter, invalidInput
		}
	}
	return filter, nil
}

func (a *api) readUsage(ctx context.Context, filter usageFilter, take int) ([]usageRow, error) {
	conditions := []string{"h.RequestedAt < CONVERT(datetime2(3), @to)"}
	args := []any{sql.Named("to", filter.to), sql.Named("take", take)}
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
	return a.loadUsage(ctx, " WHERE "+strings.Join(conditions, " AND ")+" ORDER BY h.RequestedAt DESC, h.UsageLogID DESC", args...)
}

func (a *api) loadUsage(ctx context.Context, constraint string, args ...any) ([]usageRow, error) {
	data, err := a.readJSON(ctx, usageSelect+constraint, args...)
	if err != nil {
		return nil, err
	}
	var rows []usageRow
	err = json.Unmarshal(data, &rows)
	return rows, err
}

func (a *api) usage(w http.ResponseWriter, r *http.Request) {
	filter, err := a.readFilter(r)
	if err != nil {
		fail(w, err, "")
		return
	}
	limit := 200
	if value := r.URL.Query().Get("limit"); value != "" {
		limit, err = strconv.Atoi(value)
		if err != nil || limit < 1 || limit > 500 {
			fail(w, invalidInput, "")
			return
		}
	}
	rows, err := a.readUsage(r.Context(), filter, limit+1)
	if err != nil {
		fail(w, err, "")
		return
	}
	var next *string
	if len(rows) > limit {
		rows = rows[:limit]
		last := rows[limit-1]
		cursor := base64.RawURLEncoding.EncodeToString([]byte(last.RequestedAt + "|" + last.ID))
		next = &cursor
	}
	writeJSON(w, 200, pageResponse{Items: rows, NextCursor: next})
}

func reportStart(filter usageFilter) time.Time {
	if filter.from.IsZero() {
		return time.Date(1, time.January, 1, 0, 0, 0, 0, time.UTC)
	}
	return filter.from
}

func (a *api) projectUsage(w http.ResponseWriter, r *http.Request) {
	project, err := identifier(r.PathValue("projectId"), 32)
	if err != nil {
		fail(w, err, "")
		return
	}
	filter, err := a.readFilter(r)
	if err != nil {
		fail(w, err, "")
		return
	}
	var found int
	if err := a.db.QueryRowContext(r.Context(), "SELECT ProjectID FROM dbo.Projects WHERE ProjectID=@project",
		sql.Named("project", project)).Scan(&found); err != nil {
		fail(w, err, "")
		return
	}
	items, err := a.readJSON(r.Context(), `SELECT CONVERT(varchar(20), ModelID) AS modelId, ModelCode AS modelCode,
		RequestCount AS requestCount, TotalPromptTokens AS promptTokens, TotalCompletionTokens AS completionTokens,
		CONVERT(varchar(48), TotalCalculatedCost) AS calculatedCost, CONVERT(varchar(48), TotalChargedCost) AS chargedCost,
		AvgLatencyMs AS averageLatencyMs, FailedRequests AS failedRequests
		FROM dbo.fn_GetProjectUsageReport(@project, CONVERT(datetime2(3), @from), CONVERT(datetime2(3), @to))
		ORDER BY TotalChargedCost DESC, ModelID`, sql.Named("project", project),
		sql.Named("from", reportStart(filter)), sql.Named("to", filter.to))
	if err != nil {
		fail(w, err, "")
		return
	}
	writeJSON(w, 200, pageResponse{Items: items})
}
