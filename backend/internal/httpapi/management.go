package httpapi

import (
	"errors"
	"net/http"
	"strconv"
	"strings"
	"time"

	"taraz/demo/internal/core"
	"taraz/demo/internal/funds"
	"taraz/demo/internal/iam"
	"taraz/demo/internal/org"
	"taraz/demo/internal/price"
	"taraz/demo/internal/read"
)

type pageResponse struct {
	Items      any     `json:"items"`
	NextCursor *string `json:"nextCursor"`
}

func (a *api) snapshot(w http.ResponseWriter, r *http.Request) {
	data, err := a.Read.Snapshot(r.Context())
	if err != nil {
		fail(w, err, "")
		return
	}
	writeJSON(w, http.StatusOK, data)
}

func (a *api) list(collection read.Collection) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		items, err := a.Read.List(r.Context(), collection)
		if err != nil {
			fail(w, err, "")
			return
		}
		writeJSON(w, http.StatusOK, pageResponse{Items: items})
	}
}

func (a *api) related(collection read.Collection, pathKey string) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		id, err := core.Identifier(r.PathValue(pathKey), 32)
		if err != nil {
			fail(w, err, "")
			return
		}
		items, err := a.Read.Related(r.Context(), collection, id)
		if err != nil {
			fail(w, err, "")
			return
		}
		writeJSON(w, http.StatusOK, pageResponse{Items: items})
	}
}

func (a *api) item(collection read.Collection, pathKey string) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		id, err := core.Identifier(r.PathValue(pathKey), 32)
		if err != nil {
			fail(w, err, "")
			return
		}
		item, err := a.Read.Item(r.Context(), collection, id)
		if err != nil {
			fail(w, err, "")
			return
		}
		writeJSON(w, http.StatusOK, item)
	}
}

func writeID(w http.ResponseWriter, status int, id int64) {
	writeJSON(w, status, map[string]string{"id": strconv.FormatInt(id, 10)})
}

func (a *api) saveOrganization(w http.ResponseWriter, r *http.Request) {
	var input org.OrganizationDraft
	if err := decode(w, r, &input); err != nil {
		fail(w, err, "")
		return
	}
	status := http.StatusCreated
	var orgID *int64
	if pathID := r.PathValue("orgId"); pathID != "" {
		id, err := core.Identifier(pathID, 32)
		if err != nil {
			fail(w, err, "")
			return
		}
		orgID = &id
		status = http.StatusOK
	}
	id, err := a.Organizations.SaveOrganization(r.Context(), orgID, input)
	if err != nil {
		fail(w, err, "")
		return
	}
	writeID(w, status, id)
}

func (a *api) saveProject(w http.ResponseWriter, r *http.Request) {
	var input org.ProjectDraft
	if err := decode(w, r, &input); err != nil {
		fail(w, err, "")
		return
	}
	if pathID := r.PathValue("projectId"); pathID != "" {
		id, err := core.Identifier(pathID, 32)
		if err == nil {
			err = a.Organizations.UpdateProject(r.Context(), id, input)
		}
		if err != nil {
			fail(w, err, "")
			return
		}
		writeID(w, http.StatusOK, id)
		return
	}
	orgID, err := core.Identifier(r.PathValue("orgId"), 32)
	if err != nil {
		fail(w, err, "")
		return
	}
	id, err := a.Organizations.CreateProject(r.Context(), orgID, input)
	if err != nil {
		fail(w, err, "")
		return
	}
	writeID(w, http.StatusCreated, id)
}

func (a *api) topUp(w http.ResponseWriter, r *http.Request) {
	orgID, err := core.Identifier(r.PathValue("orgId"), 32)
	if err != nil {
		fail(w, err, "")
		return
	}
	operation := strings.ToLower(r.Header.Get("Idempotency-Key"))
	var input funds.TopUpInput
	if err := decode(w, r, &input); err != nil {
		fail(w, err, operation)
		return
	}
	result, err := a.Funds.TopUp(r.Context(), orgID, operation, input)
	if err != nil {
		if errors.Is(err, core.ErrInvalidInput) {
			operation = ""
		}
		fail(w, err, operation)
		return
	}
	writeJSON(w, http.StatusCreated, result)
}

func writeKey(w http.ResponseWriter, status int, id int64, secret string) {
	writeJSON(w, status, map[string]string{"id": strconv.FormatInt(id, 10), "secret": secret})
}

func (a *api) issueKey(w http.ResponseWriter, r *http.Request) {
	project, err := core.Identifier(r.PathValue("projectId"), 32)
	if err != nil {
		fail(w, err, "")
		return
	}
	var input iam.KeyDraft
	if err := decode(w, r, &input); err != nil {
		fail(w, err, "")
		return
	}
	id, secret, err := a.Keys.Issue(r.Context(), project, input, time.Now())
	if err != nil {
		fail(w, err, "")
		return
	}
	writeKey(w, http.StatusCreated, id, secret)
}

func (a *api) rotateKey(w http.ResponseWriter, r *http.Request) {
	id, err := core.Identifier(r.PathValue("keyId"), 32)
	if err != nil {
		fail(w, err, "")
		return
	}
	id, secret, err := a.Keys.Rotate(r.Context(), id)
	if err != nil {
		fail(w, err, "")
		return
	}
	writeKey(w, http.StatusOK, id, secret)
}

func (a *api) revokeKey(w http.ResponseWriter, r *http.Request) {
	id, err := core.Identifier(r.PathValue("keyId"), 32)
	if err == nil {
		err = a.Keys.Revoke(r.Context(), id)
	}
	if err != nil {
		fail(w, err, "")
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func (a *api) updateModel(w http.ResponseWriter, r *http.Request) {
	id, err := core.Identifier(r.PathValue("modelId"), 32)
	if err != nil {
		fail(w, err, "")
		return
	}
	var input price.ModelDraft
	if err := decode(w, r, &input); err != nil {
		fail(w, err, "")
		return
	}
	if err := a.UpdateModel(r.Context(), id, input); err != nil {
		fail(w, err, "")
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func (a *api) markAlertRead(w http.ResponseWriter, r *http.Request) {
	id, err := core.Identifier(r.PathValue("alertId"), 64)
	if err == nil {
		err = a.MarkAlertRead(r.Context(), id)
	}
	if err != nil {
		fail(w, err, "")
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func (a *api) archive(w http.ResponseWriter, r *http.Request) {
	total, err := a.Read.Archive(r.Context())
	if err != nil {
		fail(w, err, "")
		return
	}
	writeJSON(w, http.StatusOK, map[string]int{"moved": total})
}
