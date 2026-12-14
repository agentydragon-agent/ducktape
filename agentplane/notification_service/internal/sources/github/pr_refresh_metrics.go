package github

import (
	"context"
	"database/sql"
	"fmt"
	"log/slog"
	"time"

	"github.com/agentydragon/ducktape/agentplane/notification_service/internal/sourceadapter"
	githubmodel "github.com/agentydragon/ducktape/agentplane/notification_service/internal/sources/github/model" // Distinguishes GitHub-owned types from common notification model types.
	"github.com/google/uuid"
	"go.opentelemetry.io/otel/attribute"
	"go.opentelemetry.io/otel/metric"
)

const (
	prRefreshOutstandingMetric    = "agentplane_notifications_github_pr_refresh_outstanding"
	prRefreshOldestSuccessMetric  = "agentplane_notifications_github_pr_refresh_oldest_success_seconds"
	prRefreshWithoutSuccessMetric = "agentplane_notifications_github_pr_refresh_without_success"
)

var prRefreshResources = [...]string{
	"access",
	"pull_request",
	"check_run",
	"status",
	"pull_request_review",
	"issue_comment",
	"pull_request_review_comment",
}

type prRefreshMetrics struct {
	db        *sql.DB
	freshness time.Duration
}

// RegisterPRRefreshMetrics reports selected shared refresh rows from the durable database snapshot. Every replica
// samples the same state; the registration is owned by the serving process lifecycle.
func RegisterPRRefreshMetrics(meter metric.Meter, db *sql.DB, freshness time.Duration) (metric.Registration, error) {
	outstanding, err := meter.Int64ObservableGauge(prRefreshOutstandingMetric,
		metric.WithDescription("Selected active PR resources that need a successful refresh."),
		metric.WithUnit("{resource}"),
	)
	if err != nil {
		return nil, err
	}
	oldestSuccess, err := meter.Float64ObservableGauge(prRefreshOldestSuccessMetric,
		metric.WithDescription("Age of the oldest retained successful refresh among selected active PR resources."),
		metric.WithUnit("s"),
	)
	if err != nil {
		return nil, err
	}
	withoutSuccess, err := meter.Int64ObservableGauge(prRefreshWithoutSuccessMetric,
		metric.WithDescription("Selected active PR resources with no retained successful refresh."),
		metric.WithUnit("{resource}"),
	)
	if err != nil {
		return nil, err
	}
	metrics := prRefreshMetrics{db: db, freshness: freshness}
	return meter.RegisterCallback(func(ctx context.Context, observer metric.Observer) error {
		sample, err := metrics.sample(ctx)
		if err != nil {
			// A partial scrape would mix snapshots or preserve stale series. Omit this callback's observations instead.
			slog.WarnContext(ctx, "cannot sample GitHub PR refresh health", "error", err)
			return nil
		}
		for _, resource := range prRefreshResources {
			attributes := metric.WithAttributes(attribute.String("resource", resource))
			observer.ObserveInt64(outstanding, sample.outstanding[resource], attributes)
			observer.ObserveInt64(withoutSuccess, sample.withoutSuccess[resource], attributes)
			if oldestSeconds, ok := sample.oldestSuccessSeconds[resource]; ok {
				observer.ObserveFloat64(oldestSuccess, oldestSeconds, attributes)
			}
		}
		return nil
	}, outstanding, oldestSuccess, withoutSuccess)
}

type prRefreshKey struct {
	resource       string
	appID          int64
	installationID int64
	repositoryID   int64
	subjectKind    string
	subjectKey     string
	event          string
}

type prRefreshState struct {
	lastSuccessAt                   sql.NullTime
	error                           bool
	nextAttempt                     sql.NullTime
	claimUntil                      sql.NullTime
	validUntil                      sql.NullTime
	validatedInstallationGeneration sql.NullInt64
	installationGeneration          sql.NullInt64
}

type prRefreshSample struct {
	outstanding          map[string]int64
	withoutSuccess       map[string]int64
	oldestSuccessSeconds map[string]float64
}

func newPRRefreshSample() prRefreshSample {
	sample := prRefreshSample{
		outstanding:          make(map[string]int64, len(prRefreshResources)),
		withoutSuccess:       make(map[string]int64, len(prRefreshResources)),
		oldestSuccessSeconds: make(map[string]float64, len(prRefreshResources)),
	}
	for _, resource := range prRefreshResources {
		sample.outstanding[resource] = 0
		sample.withoutSuccess[resource] = 0
	}
	return sample
}

func (m prRefreshMetrics) sample(ctx context.Context) (prRefreshSample, error) {
	rows, err := m.db.QueryContext(ctx, prRefreshSnapshotQuery)
	if err != nil {
		return prRefreshSample{}, fmt.Errorf("query GitHub PR refresh snapshot: %w", err)
	}
	defer rows.Close()

	var sampledAt time.Time
	subscriptions := make([]prRefreshSubscription, 0)
	refreshStates := make(map[prRefreshKey]prRefreshState)
	for rows.Next() {
		var row prRefreshSnapshotRow
		if err := row.scan(rows); err != nil {
			return prRefreshSample{}, fmt.Errorf("scan GitHub PR refresh snapshot: %w", err)
		}
		if sampledAt.IsZero() {
			sampledAt = row.sampledAt
		} else if !sampledAt.Equal(row.sampledAt) {
			return prRefreshSample{}, fmt.Errorf("GitHub PR refresh snapshot has inconsistent sample times")
		}
		if !row.kind.Valid {
			continue
		}
		switch row.kind.String {
		case "subscription":
			subscriptions = append(subscriptions, prRefreshSubscription{
				id: row.subscriptionID.String, idempotencyKey: row.idempotencyKey.String,
				creationProto: row.creationProto, appID: row.appID.Int64, installationID: row.installationID.Int64,
				repositoryID: row.repositoryID.Int64, subjectKind: row.subjectKind.String, subjectKey: row.subjectKey.String,
			})
		case "refresh":
			key := prRefreshKey{
				resource: row.resource.String, appID: row.appID.Int64, installationID: row.installationID.Int64,
				repositoryID: row.repositoryID.Int64, subjectKind: row.subjectKind.String,
				subjectKey: row.subjectKey.String, event: row.event.String,
			}
			if _, exists := refreshStates[key]; exists {
				return prRefreshSample{}, fmt.Errorf("duplicate GitHub PR refresh row for resource %q", key.resource)
			}
			refreshStates[key] = prRefreshState{
				lastSuccessAt: row.lastSuccessAt, error: row.error,
				nextAttempt: row.nextAttempt, claimUntil: row.claimUntil,
				validUntil: row.validUntil, validatedInstallationGeneration: row.validatedInstallationGeneration,
				installationGeneration: row.installationGeneration,
			}
		default:
			return prRefreshSample{}, fmt.Errorf("unexpected GitHub PR refresh snapshot row kind %q", row.kind.String)
		}
	}
	if err := rows.Err(); err != nil {
		return prRefreshSample{}, fmt.Errorf("read GitHub PR refresh snapshot: %w", err)
	}
	if sampledAt.IsZero() {
		return prRefreshSample{}, fmt.Errorf("GitHub PR refresh snapshot has no database timestamp")
	}
	if err := rows.Close(); err != nil {
		return prRefreshSample{}, fmt.Errorf("close GitHub PR refresh snapshot: %w", err)
	}

	selected := make(map[prRefreshKey]struct{})
	for _, subscription := range subscriptions {
		creationID, err := uuid.Parse(subscription.id)
		if err != nil {
			return prRefreshSample{}, fmt.Errorf("parse GitHub subscription id %q: %w", subscription.id, err)
		}
		creation, err := sourceadapter.DecodeStoredSubscriptionCreation(creationID, subscription.creationProto, "github", subscription.idempotencyKey)
		if err != nil {
			return prRefreshSample{}, err
		}
		storedSource, ok := creation.Source.(sourceadapter.GitHubSource)
		if !ok {
			return prRefreshSample{}, fmt.Errorf("subscription %s has no GitHub source", creationID)
		}
		kind, subjectKey, err := githubmodel.SubjectIdentity(storedSource.Subject)
		if err != nil {
			return prRefreshSample{}, fmt.Errorf("subscription %s subject: %w", creationID, err)
		}
		if kind != "pull_request" || kind != subscription.subjectKind || subjectKey != subscription.subjectKey {
			return prRefreshSample{}, fmt.Errorf("subscription %s PR binding does not match its typed source", creationID)
		}

		access := prRefreshKey{
			resource: "access", appID: subscription.appID, installationID: subscription.installationID,
			repositoryID: subscription.repositoryID,
		}
		selected[access] = struct{}{}
		selected[prRefreshKey{
			resource: "pull_request", repositoryID: subscription.repositoryID,
			subjectKind: kind, subjectKey: subjectKey,
		}] = struct{}{}

		observations := storedSource.CommitObservationSelection()
		if observations.CheckRuns {
			selected[prRefreshKey{
				resource: "check_run", appID: subscription.appID, installationID: subscription.installationID,
				repositoryID: subscription.repositoryID, subjectKind: kind, subjectKey: subjectKey, event: string(githubmodel.EventCheckRun),
			}] = struct{}{}
		}
		if observations.CommitStatuses {
			selected[prRefreshKey{
				resource: "status", appID: subscription.appID, installationID: subscription.installationID,
				repositoryID: subscription.repositoryID, subjectKind: kind, subjectKey: subjectKey, event: string(githubmodel.EventStatus),
			}] = struct{}{}
		}
		if reviewsSelected(storedSource.Source) {
			selected[prRefreshKey{
				resource: "pull_request_review", appID: subscription.appID, installationID: subscription.installationID,
				repositoryID: subscription.repositoryID, subjectKind: kind, subjectKey: subjectKey,
			}] = struct{}{}
		}
		for _, event := range storedSource.CommentEvents() {
			selected[prRefreshKey{
				resource: string(event), appID: subscription.appID, installationID: subscription.installationID,
				repositoryID: subscription.repositoryID, subjectKind: kind, subjectKey: subjectKey, event: string(event),
			}] = struct{}{}
		}
	}

	sample := newPRRefreshSample()
	for key := range selected {
		if _, known := sample.outstanding[key.resource]; !known {
			return prRefreshSample{}, fmt.Errorf("unknown GitHub PR refresh resource %q", key.resource)
		}
		state, exists := refreshStates[key]
		if !exists || !state.lastSuccessAt.Valid {
			sample.withoutSuccess[key.resource]++
		}
		if refreshNeedsWork(key.resource, state, exists, sampledAt, m.freshness) {
			sample.outstanding[key.resource]++
		}
		if exists && state.lastSuccessAt.Valid {
			age := sampledAt.Sub(state.lastSuccessAt.Time).Seconds()
			if age < 0 {
				age = 0
			}
			if previous, ok := sample.oldestSuccessSeconds[key.resource]; !ok || age > previous {
				sample.oldestSuccessSeconds[key.resource] = age
			}
		}
	}
	return sample, nil
}

func refreshNeedsWork(resource string, state prRefreshState, exists bool, sampledAt time.Time, freshness time.Duration) bool {
	if !exists {
		return true
	}
	if state.claimUntil.Valid && state.claimUntil.Time.After(sampledAt) {
		return true
	}
	if resource == "access" {
		return state.error || !state.validUntil.Valid || !state.validUntil.Time.After(sampledAt) ||
			!state.validatedInstallationGeneration.Valid || !state.installationGeneration.Valid ||
			state.validatedInstallationGeneration.Int64 != state.installationGeneration.Int64
	}
	return state.error || !state.lastSuccessAt.Valid || !state.lastSuccessAt.Time.Add(freshness).After(sampledAt) ||
		(state.nextAttempt.Valid && !state.nextAttempt.Time.After(sampledAt))
}

type prRefreshSubscription struct {
	id             string
	idempotencyKey string
	creationProto  []byte
	appID          int64
	installationID int64
	repositoryID   int64
	subjectKind    string
	subjectKey     string
}

type prRefreshSnapshotRow struct {
	sampledAt                       time.Time
	kind                            sql.NullString
	subscriptionID                  sql.NullString
	idempotencyKey                  sql.NullString
	creationProto                   []byte
	appID                           sql.NullInt64
	installationID                  sql.NullInt64
	repositoryID                    sql.NullInt64
	subjectKind                     sql.NullString
	subjectKey                      sql.NullString
	resource                        sql.NullString
	event                           sql.NullString
	lastSuccessAt                   sql.NullTime
	error                           bool
	nextAttempt                     sql.NullTime
	claimUntil                      sql.NullTime
	validUntil                      sql.NullTime
	validatedInstallationGeneration sql.NullInt64
	installationGeneration          sql.NullInt64
}

func (r *prRefreshSnapshotRow) scan(rows *sql.Rows) error {
	return rows.Scan(
		&r.sampledAt, &r.kind, &r.subscriptionID, &r.idempotencyKey, &r.creationProto,
		&r.appID, &r.installationID, &r.repositoryID, &r.subjectKind, &r.subjectKey,
		&r.resource, &r.event, &r.lastSuccessAt, &r.error, &r.nextAttempt, &r.claimUntil,
		&r.validUntil, &r.validatedInstallationGeneration, &r.installationGeneration,
	)
}

const prRefreshSnapshotQuery = `
WITH sample AS MATERIALIZED (
	SELECT statement_timestamp() AS sampled_at
), active_subscriptions AS MATERIALIZED (
	SELECT id, idempotency_key, creation_proto, github_app_id, github_installation_id,
		github_repository_id, github_subject_kind, github_subject_key
	FROM subscription
	WHERE source_provider = 'github' AND github_subject_kind = 'pull_request'
		AND NOT cancelled AND expires_at > (SELECT sampled_at FROM sample)
), snapshot_rows AS (
	SELECT 'subscription'::text AS kind, s.id::text AS subscription_id, s.idempotency_key::text AS idempotency_key,
		s.creation_proto, s.github_app_id AS app_id, s.github_installation_id AS installation_id,
		s.github_repository_id AS repository_id, s.github_subject_kind::text AS subject_kind,
		s.github_subject_key::text AS subject_key, NULL::text AS resource, NULL::text AS event,
		NULL::timestamptz AS last_success_at, false AS error, NULL::timestamptz AS next_attempt,
		NULL::timestamptz AS claim_until, NULL::timestamptz AS valid_until,
		NULL::bigint AS validated_installation_generation, NULL::bigint AS installation_generation
	FROM active_subscriptions s
	UNION ALL
	SELECT 'refresh', NULL::text, NULL::text, NULL::bytea, r.app_id, r.installation_id, r.repository_id,
		NULL::text, NULL::text, 'access', NULL::text, r.last_success_at, r.error IS NOT NULL, r.next_attempt,
		r.claim_until, r.valid_until, r.validated_installation_generation, i.generation
	FROM github_repository_access r
	LEFT JOIN github_installation i ON i.app_id = r.app_id AND i.installation_id = r.installation_id
	WHERE EXISTS (SELECT 1 FROM active_subscriptions s WHERE s.github_app_id = r.app_id
		AND s.github_installation_id = r.installation_id AND s.github_repository_id = r.repository_id)
	UNION ALL
	SELECT 'refresh', NULL::text, NULL::text, NULL::bytea, 0::bigint, 0::bigint, r.repository_id,
		r.kind::text, r.subject_key::text, 'pull_request', NULL::text, r.last_success_at,
		r.error IS NOT NULL, r.next_attempt, r.claim_until, NULL::timestamptz, NULL::bigint, NULL::bigint
	FROM github_subject r
	WHERE r.kind = 'pull_request' AND EXISTS (SELECT 1 FROM active_subscriptions s
		WHERE s.github_repository_id = r.repository_id AND s.github_subject_kind = r.kind AND s.github_subject_key = r.subject_key)
	UNION ALL
	SELECT 'refresh', NULL::text, NULL::text, NULL::bytea, r.app_id, r.installation_id, r.repository_id,
		r.subject_kind::text, r.subject_key::text, r.event::text, r.event::text, r.last_success_at,
		r.error IS NOT NULL, r.next_attempt, r.claim_until, NULL::timestamptz, NULL::bigint, NULL::bigint
	FROM github_commit_refresh r
	WHERE EXISTS (SELECT 1 FROM active_subscriptions s WHERE s.github_app_id = r.app_id
		AND s.github_installation_id = r.installation_id AND s.github_repository_id = r.repository_id
		AND s.github_subject_kind = r.subject_kind AND s.github_subject_key = r.subject_key)
	UNION ALL
	SELECT 'refresh', NULL::text, NULL::text, NULL::bytea, r.app_id, r.installation_id, r.repository_id,
		r.subject_kind::text, r.subject_key::text, 'pull_request_review', NULL::text, r.last_success_at,
		r.error IS NOT NULL, r.next_attempt, r.claim_until, NULL::timestamptz, NULL::bigint, NULL::bigint
	FROM github_review_refresh r
	WHERE EXISTS (SELECT 1 FROM active_subscriptions s WHERE s.github_app_id = r.app_id
		AND s.github_installation_id = r.installation_id AND s.github_repository_id = r.repository_id
		AND s.github_subject_kind = r.subject_kind AND s.github_subject_key = r.subject_key)
	UNION ALL
	SELECT 'refresh', NULL::text, NULL::text, NULL::bytea, r.app_id, r.installation_id, r.repository_id,
		r.subject_kind::text, r.subject_key::text, r.event::text, r.event::text, r.last_success_at,
		r.error IS NOT NULL, r.next_attempt, r.claim_until, NULL::timestamptz, NULL::bigint, NULL::bigint
	FROM github_comment_refresh r
	WHERE EXISTS (SELECT 1 FROM active_subscriptions s WHERE s.github_app_id = r.app_id
		AND s.github_installation_id = r.installation_id AND s.github_repository_id = r.repository_id
		AND s.github_subject_kind = r.subject_kind AND s.github_subject_key = r.subject_key)
)
SELECT sample.sampled_at, snapshot_rows.kind, snapshot_rows.subscription_id, snapshot_rows.idempotency_key,
	snapshot_rows.creation_proto, snapshot_rows.app_id, snapshot_rows.installation_id, snapshot_rows.repository_id,
	snapshot_rows.subject_kind, snapshot_rows.subject_key, snapshot_rows.resource, snapshot_rows.event,
	snapshot_rows.last_success_at, coalesce(snapshot_rows.error, false), snapshot_rows.next_attempt,
	snapshot_rows.claim_until, snapshot_rows.valid_until, snapshot_rows.validated_installation_generation,
	snapshot_rows.installation_generation
FROM sample LEFT JOIN snapshot_rows ON true`
