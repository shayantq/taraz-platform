package main

import (
	"database/sql"
	"net/http"
	"strconv"
	"time"
)

type reportSection struct {
	query   string
	orderBy string
	period  bool
	clock   bool
}

var reportSections = map[string]reportSection{
	"model-health": {
		query: `SELECT CONVERT(varchar(20), ModelID) AS modelId, ModelCode AS modelCode, ProviderName AS provider,
			IsDeprecated AS deprecated, RequestCount AS requestCount, FailedRequests AS failedRequests, AvgLatencyMs AS averageLatencyMs,
			ErrorRate AS errorRate, HealthLabel AS health, IsSmallSample AS smallSample FROM dbo.vw_ModelHealthSummary`,
		orderBy: "ModelID",
	},
	"hierarchy": {
		query: `SELECT CONVERT(varchar(20), OrgID) AS orgId, OrgName AS name, CONVERT(varchar(20), ParentOrgID) AS parentOrgId,
			ParentOrgName AS parentName, CONVERT(char(7),PeriodStart,126) AS month,
			CONVERT(varchar(48),DirectSpend) AS directSpend, CONVERT(varchar(48),SubtreeSpend) AS subtreeSpend
			FROM dbo.vw_OrgHierarchySpend`,
		orderBy: "OrgID",
	},
	"credit-flow": {
		query: `SELECT CONVERT(varchar(20), OrgID) AS orgId, CONVERT(char(7),PeriodStart,126) AS month,
			CONVERT(varchar(48),TopUpTotal) AS topUpTotal, CONVERT(varchar(48),UsageTotal) AS usageTotal
			FROM dbo.vw_MonthlyCreditFlow`,
		orderBy: "PeriodStart DESC, OrgID",
	},
	"idle-keys": {
		query: `SELECT CONVERT(varchar(20), OrgID) AS orgId, CONVERT(varchar(20), ProjectID) AS projectId, ProjectName AS project,
			CONVERT(varchar(20), KeyID) AS keyId, KeyPrefix AS prefix, CONVERT(varchar(23),CreatedAt,126)+'Z' AS createdAt,
			CONVERT(varchar(23),ExpiresAt,126)+'Z' AS expiresAt, ReadyForRevocationReview AS review
			FROM dbo.fn_FindIdleKeys(CONVERT(datetime2(3), @to))`,
		orderBy: "CreatedAt, KeyID", clock: true,
	},
	"spikes": {
		query: `SELECT CONVERT(varchar(20), OrgID) AS orgId, OrgName AS name, CONVERT(char(10),SpendDate,126) AS spendDate,
			CONVERT(varchar(48),TodaySpend) AS todaySpend, CONVERT(varchar(48),PreviousPeak) AS previousPeak, ObservedDays AS observedDays
			FROM dbo.fn_FindSpendSpikes(CONVERT(datetime2(3), @to))`,
		orderBy: "TodaySpend DESC, OrgID", clock: true,
	},
	"project-ranks": {
		query: `SELECT CONVERT(varchar(20), OrgID) AS orgId, CONVERT(varchar(20), ProjectID) AS projectId, ProjectName AS projectName,
			CONVERT(varchar(48),TotalChargedCost) AS chargedCost, SpendRank AS rank
			FROM dbo.fn_GetProjectSpendRanks(CONVERT(datetime2(3),@from), CONVERT(datetime2(3),@to))`,
		orderBy: "OrgID, SpendRank, ProjectID", period: true,
	},
}

func (a *api) dashboardReport(w http.ResponseWriter, r *http.Request) {
	section := r.PathValue("section")
	if section == "overview" {
		a.overview(w, r)
		return
	}
	filter, err := a.readFilter(r)
	if err != nil {
		fail(w, err, "")
		return
	}
	if section == "alerts" {
		constraint := ""
		var args []any
		if filter.org != 0 {
			constraint = " WHERE OrgID=@org"
			args = append(args, sql.Named("org", filter.org))
		}
		items, err := a.readCollection(r.Context(), "alerts", constraint, args...)
		if err != nil {
			fail(w, err, "")
			return
		}
		writeJSON(w, 200, pageResponse{Items: items})
		return
	}
	spec, ok := reportSections[section]
	var args []any
	if section == "model-shares" {
		spec = reportSection{
			query: `SELECT CONVERT(varchar(20),ModelID) AS modelId, ModelCode AS modelCode, RequestCount AS requestCount,
				CONVERT(varchar(48),TotalChargedCost) AS chargedCost, CONVERT(varchar(48),ScopeTotalChargedCost) AS total,
				RevenueRank AS rank, CostShare AS share
				FROM dbo.fn_GetModelCostShares(@org, CONVERT(datetime2(3),@from), CONVERT(datetime2(3),@to))`,
			orderBy: "RevenueRank, ModelID", period: true,
		}
		var scope any
		if filter.org != 0 {
			scope = filter.org
		}
		args = append(args, sql.Named("org", scope))
		ok = true
	} else if filter.org != 0 && section != "model-health" && ok {
		spec.query += " WHERE OrgID=@org"
		args = append(args, sql.Named("org", filter.org))
	}
	if !ok {
		fail(w, notFound, "")
		return
	}
	if spec.period {
		args = append(args, sql.Named("from", reportStart(filter)))
	}
	if spec.period || spec.clock {
		args = append(args, sql.Named("to", filter.to))
	}
	items, err := a.readJSON(r.Context(), spec.query+" ORDER BY "+spec.orderBy, args...)
	if err != nil {
		fail(w, err, "")
		return
	}
	writeJSON(w, 200, pageResponse{Items: items})
}

func (a *api) overview(w http.ResponseWriter, r *http.Request) {
	id, err := identifier(r.URL.Query().Get("organizationId"), 32)
	days := 7
	if value := r.URL.Query().Get("days"); value == "30" {
		days = 30
	} else if value != "" && value != "7" {
		err = invalidInput
	}
	if err != nil {
		fail(w, err, "")
		return
	}
	now := time.Now().UTC()
	local := now.In(a.zone)
	month := time.Date(local.Year(), local.Month(), 1, 0, 0, 0, 0, a.zone).UTC()
	start := time.Date(local.Year(), local.Month(), local.Day(), 0, 0, 0, 0, a.zone).AddDate(0, 0, 1-days).UTC()
	var name, wallet, spent string
	var cap sql.NullString
	err = a.db.QueryRowContext(r.Context(), `SELECT o.OrgName, CONVERT(varchar(32),o.WalletBalance),
		CONVERT(varchar(32),o.MonthlyBudgetCap), CONVERT(varchar(48),COALESCE((SELECT SUM(h.ChargedCost)
			FROM dbo.vw_UsageHistory h INNER JOIN dbo.APIKeys k ON k.KeyID=h.KeyID
			INNER JOIN dbo.Projects p ON p.ProjectID=k.ProjectID
			WHERE p.OrgID=o.OrgID AND h.RequestedAt>=CONVERT(datetime2(3),@month) AND h.RequestedAt<CONVERT(datetime2(3),@now)),0))
		FROM dbo.Organizations o WHERE o.OrgID=@org`, sql.Named("month", month), sql.Named("now", now),
		sql.Named("org", id)).Scan(&name, &wallet, &cap, &spent)
	if err != nil {
		fail(w, err, "")
		return
	}
	type dayPoint struct {
		Day     string `json:"day"`
		Charged string `json:"chargedCost"`
		Count   int64  `json:"requestCount"`
	}
	series := make([]dayPoint, days)
	indexByDay := make(map[string]int, days)
	for i := range series {
		day := start.In(a.zone).AddDate(0, 0, i).Format("2006-01-02")
		indexByDay[day], series[i] = i, dayPoint{Day: day, Charged: "0.00"}
	}
	buckets, err := a.db.QueryContext(r.Context(), `SELECT CONVERT(char(10),CONVERT(date,h.RequestedAt
		AT TIME ZONE 'UTC' AT TIME ZONE 'Iran Standard Time'),126), CONVERT(varchar(48),SUM(h.ChargedCost)), COUNT_BIG(*)
		FROM dbo.vw_UsageHistory h INNER JOIN dbo.APIKeys k ON k.KeyID=h.KeyID
		INNER JOIN dbo.Projects p ON p.ProjectID=k.ProjectID
		WHERE p.OrgID=@org AND h.RequestedAt>=CONVERT(datetime2(3),@start) AND h.RequestedAt<CONVERT(datetime2(3),@now)
		GROUP BY CONVERT(date,h.RequestedAt AT TIME ZONE 'UTC' AT TIME ZONE 'Iran Standard Time')`,
		sql.Named("org", id), sql.Named("start", start), sql.Named("now", now))
	if err != nil {
		fail(w, err, "")
		return
	}
	defer buckets.Close()
	total, count := "0.00", int64(0)
	for buckets.Next() {
		var point dayPoint
		if err := buckets.Scan(&point.Day, &point.Charged, &point.Count); err != nil {
			fail(w, err, "")
			return
		}
		if index, ok := indexByDay[point.Day]; ok {
			series[index] = point
			total = addAmounts(total, point.Charged)
			count += point.Count
		}
	}
	if err := buckets.Err(); err != nil {
		fail(w, err, "")
		return
	}
	recent, err := a.readUsage(r.Context(), usageFilter{from: start, to: now, org: id}, 6)
	if err != nil {
		fail(w, err, "")
		return
	}
	var capValue, remaining any
	if cap.Valid {
		capValue, remaining = cap.String, positiveDifference(cap.String, spent)
	}
	writeJSON(w, 200, map[string]any{
		"organization": map[string]string{"id": strconv.FormatInt(id, 10), "name": name},
		"currency":     "TOMAN", "asOf": now, "month": local.Format("2006-01"), "days": days, "walletBalance": wallet,
		"monthlySpend": spent, "budgetCap": capValue, "remainingBudget": remaining,
		"periodChargedCost": total, "requestCount": count, "spendTrend": series, "recentRequests": recent,
	})
}
