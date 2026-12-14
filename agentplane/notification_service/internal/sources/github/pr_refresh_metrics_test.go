package github

import (
	"database/sql"
	"testing"
	"time"
)

func TestRefreshNeedsWorkUsesRefreshFreshnessAndAccessValidity(t *testing.T) {
	at := time.Date(2026, 12, 14, 12, 0, 0, 0, time.UTC)
	freshness := 5 * time.Minute
	lastSuccess := at.Add(-time.Minute)
	validUntil := at.Add(time.Minute)
	generation := int64(4)

	for _, test := range []struct {
		name     string
		resource string
		state    prRefreshState
		exists   bool
		want     bool
	}{
		{name: "missing row", resource: "check_run", want: true},
		{
			name: "fresh success", resource: "check_run", exists: true,
			state: prRefreshState{lastSuccessAt: sql.NullTime{Time: lastSuccess, Valid: true}}, want: false,
		},
		{
			name: "stale success while waiting for budget", resource: "check_run", exists: true,
			state: prRefreshState{lastSuccessAt: sql.NullTime{Time: at.Add(-time.Hour), Valid: true}}, want: true,
		},
		{
			name: "failure after recent success", resource: "check_run", exists: true,
			state: prRefreshState{lastSuccessAt: sql.NullTime{Time: lastSuccess, Valid: true}, error: true}, want: true,
		},
		{
			name: "live claim", resource: "check_run", exists: true,
			state: prRefreshState{lastSuccessAt: sql.NullTime{Time: lastSuccess, Valid: true}, claimUntil: sql.NullTime{Time: at.Add(time.Minute), Valid: true}}, want: true,
		},
		{
			name: "valid access", resource: "access", exists: true,
			state: prRefreshState{
				validUntil:                      sql.NullTime{Time: validUntil, Valid: true},
				validatedInstallationGeneration: sql.NullInt64{Int64: generation, Valid: true},
				installationGeneration:          sql.NullInt64{Int64: generation, Valid: true},
			}, want: false,
		},
		{
			name: "invalidated access", resource: "access", exists: true,
			state: prRefreshState{
				validUntil:                      sql.NullTime{Time: validUntil, Valid: true},
				validatedInstallationGeneration: sql.NullInt64{Int64: generation - 1, Valid: true},
				installationGeneration:          sql.NullInt64{Int64: generation, Valid: true},
			}, want: true,
		},
	} {
		t.Run(test.name, func(t *testing.T) {
			if got := refreshNeedsWork(test.resource, test.state, test.exists, at, freshness); got != test.want {
				t.Fatalf("refreshNeedsWork() = %t, want %t", got, test.want)
			}
		})
	}
}
