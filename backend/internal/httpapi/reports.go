package httpapi

import (
	"encoding/base64"
	"fmt"
	"net/http"
	"strconv"
	"time"

	"taraz/demo/internal/core"
	"taraz/demo/internal/read"
)

func (a *api) parseFilter(r *http.Request) (read.Filter, error) {
	return read.ParseFilter(r.URL.Query(), time.Now(), a.Zone)
}

func (a *api) usage(w http.ResponseWriter, r *http.Request) {
	filter, err := a.parseFilter(r)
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
	rows, err := a.Read.Usage(r.Context(), filter, limit+1)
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

func (a *api) projectUsage(w http.ResponseWriter, r *http.Request) {
	project, err := core.Identifier(r.PathValue("projectId"), 32)
	if err != nil {
		fail(w, err, "")
		return
	}
	filter, err := a.parseFilter(r)
	if err != nil {
		fail(w, err, "")
		return
	}
	items, err := a.Read.ProjectUsage(r.Context(), project, filter)
	if err != nil {
		fail(w, err, "")
		return
	}
	writeJSON(w, http.StatusOK, pageResponse{Items: items})
}

func (a *api) dashboardReport(w http.ResponseWriter, r *http.Request) {
	section := r.PathValue("section")
	if !core.ActorFrom(r.Context()).Operator && section != "overview" {
		fail(w, forbidden, "")
		return
	}
	if section == "overview" {
		a.overview(w, r)
		return
	}
	filter, err := a.parseFilter(r)
	if err != nil {
		fail(w, err, "")
		return
	}
	items, err := a.Read.Dashboard(r.Context(), section, filter)
	if err != nil {
		fail(w, err, "")
		return
	}
	writeJSON(w, http.StatusOK, pageResponse{Items: items})
}

func (a *api) overview(w http.ResponseWriter, r *http.Request) {
	id, err := core.Identifier(r.URL.Query().Get("organizationId"), 32)
	days := 7
	if value := r.URL.Query().Get("days"); value == "30" {
		days = 30
	} else if value != "" && value != "7" {
		err = core.ErrInvalidInput
	}
	if err != nil {
		fail(w, err, "")
		return
	}
	result, err := a.Read.Overview(r.Context(), id, days, time.Now().UTC())
	if err != nil {
		fail(w, err, "")
		return
	}
	writeJSON(w, http.StatusOK, result)
}

func (a *api) exportUsage(w http.ResponseWriter, r *http.Request) {
	format := r.PathValue("format")
	if !read.SupportsExport(format) {
		fail(w, notFound, "")
		return
	}
	filter, err := a.parseFilter(r)
	if err != nil {
		fail(w, invalidInput, "")
		return
	}
	file, err := a.Read.Export(r.Context(), format, filter)
	if err != nil {
		fail(w, err, "")
		return
	}
	w.Header().Set("Content-Disposition", fmt.Sprintf("attachment; filename=%q", file.Name))
	w.Header().Set("Content-Type", file.ContentType)
	w.Header().Set("Content-Length", strconv.Itoa(len(file.Content)))
	_, _ = w.Write(file.Content)
}
