package main

import (
	"crypto/rand"
	"crypto/sha256"
	"database/sql"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"net/http"
	"net/mail"
	"strconv"
	"strings"
	"time"
	"unicode/utf16"

	mssql "github.com/microsoft/go-mssqldb"
)

func (a *api) snapshot(w http.ResponseWriter, r *http.Request) {
	data, err := a.snapshotData(r.Context())
	if err != nil {
		fail(w, err, "")
		return
	}
	writeJSON(w, 200, data)
}

func (a *api) list(collectionName string) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		items, err := a.readCollection(r.Context(), collectionName, "")
		if err != nil {
			fail(w, err, "")
			return
		}
		writeJSON(w, 200, pageResponse{Items: items})
	}
}

func (a *api) related(collectionName, pathKey, parentCollection string) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		parent, err := identifier(r.PathValue(pathKey), 32)
		if err != nil {
			fail(w, err, "")
			return
		}
		parentTable := collections[parentCollection]
		exists, err := a.readCollection(r.Context(), parentCollection, " WHERE "+parentTable.id+" = @id", sql.Named("id", parent))
		if err != nil || string(exists) == "[]" {
			if err == nil {
				err = sql.ErrNoRows
			}
			fail(w, err, "")
			return
		}
		column := collections[collectionName].parent
		items, err := a.readCollection(r.Context(), collectionName, " WHERE "+column+" = @id", sql.Named("id", parent))
		if err != nil {
			fail(w, err, "")
			return
		}
		writeJSON(w, 200, pageResponse{Items: items})
	}
}

func (a *api) item(collectionName, pathKey string) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		id, err := identifier(r.PathValue(pathKey), 32)
		if err != nil {
			fail(w, err, "")
			return
		}
		items, err := a.readCollection(r.Context(), collectionName, " WHERE "+collections[collectionName].id+" = @id", sql.Named("id", id))
		var rows []json.RawMessage
		if err == nil {
			err = json.Unmarshal(items, &rows)
		}
		if err == nil && len(rows) == 0 {
			err = sql.ErrNoRows
		}
		if err != nil {
			fail(w, err, "")
			return
		}
		writeJSON(w, 200, rows[0])
	}
}

func within(value string, length int) bool {
	return len(utf16.Encode([]rune(value))) <= length
}

func writeID(w http.ResponseWriter, status int, id int64) {
	writeJSON(w, status, map[string]string{"id": strconv.FormatInt(id, 10)})
}

func (a *api) saveOrganization(w http.ResponseWriter, r *http.Request) {
	var input struct {
		Name, Email, Phone, Status string
		ParentID, Budget           *string
	}
	if err := decode(w, r, &input); err != nil {
		fail(w, err, "")
		return
	}
	name := strings.TrimSpace(input.Name)
	email := strings.ToLower(strings.TrimSpace(input.Email))
	phone := strings.TrimSpace(input.Phone)
	status, validStatus := map[string]string{"active": "Active", "closed": "Closed", "suspended": "Suspended"}[input.Status]
	parsed, mailErr := mail.ParseAddress(email)
	if name == "" || !within(name, 160) || !within(email, 254) || !within(phone, 32) ||
		!validStatus || mailErr != nil || parsed.Address != email {
		fail(w, invalidInput, "")
		return
	}
	var orgID, parentID, budget any
	if pathID := r.PathValue("orgId"); pathID != "" {
		value, err := identifier(pathID, 32)
		if err != nil {
			fail(w, err, "")
			return
		}
		orgID = value
	}
	if input.ParentID != nil {
		value, err := identifier(*input.ParentID, 32)
		if err != nil {
			fail(w, err, "")
			return
		}
		parentID = value
	}
	if input.Budget != nil {
		value, err := decimal(*input.Budget, 2, 16)
		if err != nil {
			fail(w, err, "")
			return
		}
		budget = value
	}
	var id int64
	err := a.db.QueryRowContext(r.Context(), `EXEC dbo.sp_SaveTarazOrganization
		@OrgID=@org, @Name=@name, @Email=@email, @Phone=@phone, @ParentID=@parent, @Budget=@budget, @Status=@status`,
		sql.Named("org", orgID), sql.Named("name", name), sql.Named("email", email), sql.Named("phone", phone),
		sql.Named("parent", parentID), sql.Named("budget", budget), sql.Named("status", status)).Scan(&id)
	if err != nil {
		fail(w, err, "")
		return
	}
	code := http.StatusOK
	if orgID == nil {
		code = http.StatusCreated
	}
	writeID(w, code, id)
}

func (a *api) saveProject(w http.ResponseWriter, r *http.Request) {
	var input struct {
		Name, Budget string
		Active       *bool
	}
	if err := decode(w, r, &input); err != nil {
		fail(w, err, "")
		return
	}
	name := strings.TrimSpace(input.Name)
	budget, err := decimal(input.Budget, 2, 16)
	if name == "" || !within(name, 160) || input.Active == nil || err != nil || strings.Trim(budget, "0.") == "" {
		fail(w, invalidInput, "")
		return
	}
	var id int64
	status := http.StatusCreated
	args := []any{sql.Named("name", name), sql.Named("budget", budget), sql.Named("active", *input.Active)}
	if pathID := r.PathValue("projectId"); pathID != "" {
		id, err = identifier(pathID, 32)
		if err == nil {
			err = affected(a.db.ExecContext(r.Context(),
				`UPDATE dbo.Projects SET ProjectName=@name, ProjectBudgetCap=@budget, IsActive=@active WHERE ProjectID=@id`,
				append(args, sql.Named("id", id))...))
		}
		status = http.StatusOK
	} else {
		var orgID int64
		orgID, err = identifier(r.PathValue("orgId"), 32)
		if err == nil {
			err = a.db.QueryRowContext(r.Context(), `INSERT dbo.Projects (OrgID, ProjectName, ProjectBudgetCap, IsActive)
				OUTPUT inserted.ProjectID SELECT OrgID, @name, @budget, @active FROM dbo.Organizations WHERE OrgID=@org`,
				append(args, sql.Named("org", orgID))...).Scan(&id)
		}
	}
	if err != nil {
		var conflict mssql.Error
		if errors.As(err, &conflict) && (conflict.Number == 2601 || conflict.Number == 2627) {
			err = failure(409, "DUPLICATE_PROJECT_NAME", "این نام برای پروژه‌ای در همین سازمان ثبت شده است.")
		}
		fail(w, err, "")
		return
	}
	writeID(w, status, id)
}

func (a *api) topUp(w http.ResponseWriter, r *http.Request) {
	orgID, err := identifier(r.PathValue("orgId"), 32)
	if err != nil {
		fail(w, err, "")
		return
	}
	operation := strings.ToLower(r.Header.Get("Idempotency-Key"))
	var input struct{ Amount, Description string }
	if err := decode(w, r, &input); err != nil {
		fail(w, err, operation)
		return
	}
	amount, err := decimal(input.Amount, 2, 16)
	note := strings.TrimSpace(input.Description)
	if !uuid.MatchString(operation) || err != nil || strings.Trim(amount, "0.") == "" || !within(note, 320) {
		fail(w, invalidInput, "")
		return
	}
	var txID int64
	var balance, status string
	var recorded time.Time
	var replayed bool
	err = a.db.QueryRowContext(r.Context(),
		`EXEC dbo.sp_TopUpOrganizationCredit @OrgID=@org, @Amount=@amount, @Description=@note, @OperationID=@operation`,
		sql.Named("org", orgID), sql.Named("amount", amount), sql.Named("note", note), sql.Named("operation", operation),
	).Scan(new(any), new(any), &txID, &balance, &status, &recorded, &replayed)
	if err != nil {
		fail(w, err, operation)
		return
	}
	writeJSON(w, http.StatusCreated, map[string]any{
		"id": strconv.FormatInt(txID, 10), "walletBalance": balance, "status": strings.ToLower(status),
		"recordedAt": recorded.UTC(), "replayed": replayed,
	})
}

func keyHash(secret string) string {
	// API keys are generated with 256 random bits. SQL Server uses this digest for indexed lookup.
	hash := sha256.Sum256([]byte(secret))
	return hex.EncodeToString(hash[:])
}

func createKey() (string, string, error) {
	var random [32]byte
	if _, err := rand.Read(random[:]); err != nil {
		return "", "", err
	}
	secret := "tz_key_" + base64.RawURLEncoding.EncodeToString(random[:])
	return secret, secret[:17], nil
}

func (a *api) issueKey(w http.ResponseWriter, r *http.Request) {
	project, err := identifier(r.PathValue("projectId"), 32)
	if err != nil {
		fail(w, err, "")
		return
	}
	var input struct {
		Name      string
		RPM       int32
		ExpiresAt *time.Time
	}
	if err := decode(w, r, &input); err != nil {
		fail(w, err, "")
		return
	}
	name := strings.TrimSpace(input.Name)
	if name == "" || !within(name, 160) || input.RPM < 1 || (input.ExpiresAt != nil && !input.ExpiresAt.After(time.Now())) {
		fail(w, invalidInput, "")
		return
	}
	var expiry any
	if input.ExpiresAt != nil {
		expiry = input.ExpiresAt.UTC()
	}
	secret, prefix, err := createKey()
	if err != nil {
		fail(w, err, "")
		return
	}
	var id int64
	err = a.db.QueryRowContext(r.Context(),
		`EXEC dbo.sp_IssueAPIKey @ProjectID=@project, @KeyPrefix=@prefix, @KeyHash=@hash,
			@RateLimitPerMin=@rpm, @ExpiresAt=@expiry, @DisplayName=@name`,
		sql.Named("project", project), sql.Named("prefix", prefix), sql.Named("hash", keyHash(secret)),
		sql.Named("rpm", input.RPM), sql.Named("expiry", expiry), sql.Named("name", name),
	).Scan(&id, new(any), new(any), new(any), new(any), new(any))
	if err != nil {
		fail(w, err, "")
		return
	}
	writeJSON(w, http.StatusCreated, map[string]string{"id": strconv.FormatInt(id, 10), "secret": secret})
}

func (a *api) rotateKey(w http.ResponseWriter, r *http.Request) {
	id, err := identifier(r.PathValue("keyId"), 32)
	if err != nil {
		fail(w, err, "")
		return
	}
	var rpm int
	var expiresAt sql.NullTime
	err = a.db.QueryRowContext(r.Context(), `SELECT RateLimitPerMin, ExpiresAt FROM dbo.APIKeys WHERE KeyID=@id`,
		sql.Named("id", id)).Scan(&rpm, &expiresAt)
	if err != nil {
		fail(w, err, "")
		return
	}
	var expiry any
	if expiresAt.Valid {
		expiry = expiresAt.Time.UTC()
	}
	secret, prefix, err := createKey()
	if err != nil {
		fail(w, err, "")
		return
	}
	var replacement int64
	err = a.db.QueryRowContext(r.Context(),
		`EXEC dbo.sp_RotateAPIKey @OldKeyID=@id, @NewKeyPrefix=@prefix, @NewKeyHash=@hash,
			@NewRateLimitPerMin=@rpm, @NewExpiresAt=@expiry`, sql.Named("id", id),
		sql.Named("prefix", prefix), sql.Named("hash", keyHash(secret)), sql.Named("rpm", rpm), sql.Named("expiry", expiry),
	).Scan(new(any), &replacement, new(any), new(any), new(any), new(any), new(any))
	if err != nil {
		fail(w, err, "")
		return
	}
	writeJSON(w, 200, map[string]string{"id": strconv.FormatInt(replacement, 10), "secret": secret})
}

func (a *api) revokeKey(w http.ResponseWriter, r *http.Request) {
	id, err := identifier(r.PathValue("keyId"), 32)
	if err == nil {
		_, err = a.db.ExecContext(r.Context(), "EXEC dbo.sp_RevokeAPIKey @KeyID=@id", sql.Named("id", id))
	}
	if err != nil {
		fail(w, err, "")
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func (a *api) updateModel(w http.ResponseWriter, r *http.Request) {
	id, err := identifier(r.PathValue("modelId"), 32)
	if err != nil {
		fail(w, err, "")
		return
	}
	var input struct {
		InputCostPer1K, OutputCostPer1K string
		Deprecated                      *bool
	}
	if err := decode(w, r, &input); err != nil {
		fail(w, err, "")
		return
	}
	in, inputErr := decimal(input.InputCostPer1K, 4, 8)
	out, outputErr := decimal(input.OutputCostPer1K, 4, 8)
	if inputErr != nil || outputErr != nil || input.Deprecated == nil {
		fail(w, invalidInput, "")
		return
	}
	err = affected(a.db.ExecContext(r.Context(), `UPDATE dbo.AIModels
		SET InputCostPer1K=@input, OutputCostPer1K=@output, IsDeprecated=@deprecated WHERE ModelID=@id`,
		sql.Named("input", in), sql.Named("output", out), sql.Named("deprecated", *input.Deprecated), sql.Named("id", id)))
	if err != nil {
		fail(w, err, "")
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func (a *api) markAlertRead(w http.ResponseWriter, r *http.Request) {
	id, err := identifier(r.PathValue("alertId"), 64)
	if err == nil {
		err = affected(a.db.ExecContext(r.Context(), "UPDATE dbo.QuotaAlerts SET IsRead=1 WHERE AlertID=@id", sql.Named("id", id)))
	}
	if err != nil {
		fail(w, err, "")
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func (a *api) archive(w http.ResponseWriter, r *http.Request) {
	const batch = 500
	total := 0
	for {
		var moved int
		err := a.db.QueryRowContext(r.Context(), "EXEC dbo.sp_ArchiveOldUsageLogs @BatchSize=@batch",
			sql.Named("batch", batch)).Scan(new(any), new(any), new(any), &moved)
		if err != nil {
			fail(w, err, "")
			return
		}
		total += moved
		if moved < batch {
			break
		}
	}
	writeJSON(w, 200, map[string]int{"moved": total})
}
