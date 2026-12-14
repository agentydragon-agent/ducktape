package storage

import (
	"bytes"
	"context"
	"crypto/sha256"
	"database/sql"
	"errors"
	"fmt"
	"log/slog"
	"math"
	"strconv"
	"time"

	eventpb "github.com/agentydragon/ducktape/agentplane/proto/event"
	eventlogpb "github.com/agentydragon/ducktape/agentplane/proto/event_log"
	"github.com/google/uuid"
	"github.com/lib/pq"
	"google.golang.org/protobuf/proto"
)

// HTTPBodyRetentionPolicy controls only optional provider_wire/received body copies. A zero
// ExpiresAfter retains a requested body indefinitely; Retain=false drops its bytes after preserving
// the hash-only journal reference.
type HTTPBodyRetentionPolicy struct {
	Retain       bool
	ExpiresAfter time.Duration
}

// ParseHTTPBodyRetention parses none, indefinite, or a positive integer duration in seconds,
// minutes, hours or days.
func ParseHTTPBodyRetention(value string) (HTTPBodyRetentionPolicy, error) {
	switch value {
	case "none":
		return HTTPBodyRetentionPolicy{}, nil
	case "indefinite":
		return HTTPBodyRetentionPolicy{Retain: true}, nil
	}
	duration, err := parseHTTPBodyDuration(value)
	if err != nil || duration <= 0 {
		return HTTPBodyRetentionPolicy{}, fmt.Errorf("http_body_retention must be none, indefinite, or a positive duration")
	}
	return HTTPBodyRetentionPolicy{Retain: true, ExpiresAfter: duration}, nil
}

func parseHTTPBodyDuration(value string) (time.Duration, error) {
	if len(value) < 2 {
		return 0, errors.New("duration needs a positive integer and unit")
	}
	amount, err := strconv.ParseUint(value[:len(value)-1], 10, 64)
	if err != nil || amount == 0 {
		return 0, errors.New("duration needs a positive integer and unit")
	}
	var unit time.Duration
	switch value[len(value)-1:] {
	case "s":
		unit = time.Second
	case "m":
		unit = time.Minute
	case "h":
		unit = time.Hour
	case "d":
		unit = 24 * time.Hour
	default:
		return 0, errors.New("duration unit must be s, m, h or d")
	}
	if amount > uint64(math.MaxInt64)/uint64(unit) {
		return 0, errors.New("duration is too large")
	}
	return time.Duration(amount * uint64(unit)), nil
}

func isHTTPReceivedBoundary(entry *eventlogpb.EventEntry) *eventpb.BoundaryRecord {
	boundary := entry.GetEvent().GetBoundaryRecord()
	if boundary == nil || boundary.GetBoundary() != "provider_wire" || boundary.GetDirection() != "received" {
		return nil
	}
	return boundary
}

func (s *Store) isSamplerWriter(writer Writer) bool {
	service, ok := writer.(ServiceWriter)
	return ok && s.options.HTTPBodySamplerActor != "" && service.SPIFFEID == s.options.HTTPBodySamplerActor
}

// prepareHTTPBody creates the immutable journal representation without mutating the caller's entry.
// When policy is omitted, only digest-bearing Sampler events opt into the new representation; old
// inline events remain byte-for-byte unchanged. A configured policy also upgrades inline events.
func (s *Store) prepareHTTPBody(writer Writer, entry *eventlogpb.EventEntry) (*eventlogpb.EventEntry, []byte, error) {
	boundary := isHTTPReceivedBoundary(entry)
	if boundary == nil || !s.isSamplerWriter(writer) {
		return entry, nil, nil
	}
	policyConfigured := s.options.HTTPBodyRetention != nil
	if !policyConfigured && len(boundary.GetHttpBodySha256()) == 0 {
		return entry, nil, nil
	}

	payload := boundary.GetPayload()
	digest := boundary.GetHttpBodySha256()
	if len(digest) != 0 && len(digest) != sha256.Size {
		return nil, nil, conflict("invalid HTTP body SHA-256 at %d", entry.GetCursor())
	}
	var storedBody []byte
	if len(payload) > 0 {
		computed := sha256.Sum256(payload)
		if len(digest) > 0 && !bytes.Equal(digest, computed[:]) {
			return nil, nil, conflict("HTTP body SHA-256 mismatch at %d", entry.GetCursor())
		}
		digest = computed[:]
		storedBody = bytes.Clone(payload)
	} else if len(digest) == 0 {
		// Empty legacy payloads have no signal distinguishing an absent body from an empty JSON
		// fragment. Keep them in their old representation unless the sender supplied a digest.
		return entry, nil, nil
	}

	reference := proto.CloneOf(entry)
	record := reference.GetEvent().GetBoundaryRecord()
	record.Payload = nil
	record.HttpBodySha256 = bytes.Clone(digest)
	return reference, storedBody, nil
}

// sameHTTPBodyReplay accepts an old inline event and its equivalent hash-only reference while
// keeping every other protobuf field, including unknown fields, part of the comparison.
func sameHTTPBodyReplay(stored, incoming *eventlogpb.EventEntry) bool {
	storedRef, storedOK := canonicalHTTPBodyEntry(stored)
	incomingRef, incomingOK := canonicalHTTPBodyEntry(incoming)
	return storedOK && incomingOK && proto.Equal(storedRef, incomingRef)
}

func canonicalHTTPBodyEntry(entry *eventlogpb.EventEntry) (*eventlogpb.EventEntry, bool) {
	boundary := isHTTPReceivedBoundary(entry)
	if boundary == nil {
		return entry, false
	}
	digest := boundary.GetHttpBodySha256()
	if len(digest) > 0 && len(digest) != sha256.Size {
		return nil, false
	}
	if len(boundary.GetPayload()) > 0 {
		computed := sha256.Sum256(boundary.GetPayload())
		if len(digest) > 0 && !bytes.Equal(digest, computed[:]) {
			return nil, false
		}
		digest = computed[:]
	} else if len(digest) == 0 {
		return nil, false
	}
	reference := proto.CloneOf(entry)
	record := reference.GetEvent().GetBoundaryRecord()
	record.Payload = nil
	record.HttpBodySha256 = bytes.Clone(digest)
	return reference, true
}

func (s *Store) storeHTTPBody(ctx context.Context, tx *sql.Tx, sessionID uuid.UUID, cursor uint64, captureTime time.Time, payload []byte) error {
	policy := HTTPBodyRetentionPolicy{Retain: true}
	if s.options.HTTPBodyRetention != nil {
		policy = *s.options.HTTPBodyRetention
	}
	if !policy.Retain || len(payload) == 0 {
		return nil
	}
	var expiresAt any
	if policy.ExpiresAfter > 0 {
		expiresAt = captureTime.Add(policy.ExpiresAfter)
	}
	result, err := tx.ExecContext(ctx, `INSERT INTO session_http_body
		(session_id, cursor, payload, captured_at, expires_at)
		SELECT $1, $2, $3, $4::timestamptz, $5::timestamptz
		WHERE $5::timestamptz IS NULL OR $5::timestamptz > statement_timestamp()`,
		sessionID, cursor, payload, captureTime, expiresAt)
	if err != nil {
		return err
	}
	// A replay may first arrive after its capture-time retention deadline. Keep the immutable hash
	// reference but do not resurrect a body whose deadline has already passed.
	if _, err := result.RowsAffected(); err != nil {
		return err
	}
	return nil
}

// bodySize adds conservative protobuf framing overhead to a retained body when bounding Follow
// frames. It never undercounts a hydrated entry.
func bodySize(payloadBytes int) int { return payloadBytes + 16 }

func activeHTTPBodySizes(ctx context.Context, tx *sql.Tx, sessionID uuid.UUID, references []eventReference) (map[uint64]int, error) {
	cursors := make([]int64, 0, len(references))
	for _, reference := range references {
		cursors = append(cursors, int64(reference.cursor))
	}
	if len(cursors) == 0 {
		return nil, nil
	}
	rows, err := tx.QueryContext(ctx, `SELECT cursor, octet_length(payload) FROM session_http_body
		WHERE session_id=$1 AND cursor=ANY($2) AND (expires_at IS NULL OR expires_at > statement_timestamp())`,
		sessionID, pq.Array(cursors))
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	sizes := make(map[uint64]int)
	for rows.Next() {
		var cursor uint64
		var size int
		if err := rows.Scan(&cursor, &size); err != nil {
			return nil, err
		}
		sizes[cursor] = size
	}
	return sizes, rows.Err()
}

// rehydrateHTTPBodies is called only after the History read has checked its caller's Session scope.
// Expiry is evaluated in the database query, so an expired body stays absent even before cleanup.
func rehydrateHTTPBodies(ctx context.Context, tx *sql.Tx, sessionID uuid.UUID, entries []*eventlogpb.EventEntry) error {
	var cursors []int64
	byCursor := make(map[uint64]*eventpb.BoundaryRecord)
	for _, entry := range entries {
		boundary := isHTTPReceivedBoundary(entry)
		if boundary == nil || len(boundary.GetHttpBodySha256()) != sha256.Size {
			continue
		}
		cursors = append(cursors, int64(entry.GetCursor()))
		byCursor[entry.GetCursor()] = boundary
	}
	if len(cursors) == 0 {
		return nil
	}
	rows, err := tx.QueryContext(ctx, `SELECT cursor, payload FROM session_http_body
		WHERE session_id=$1 AND cursor=ANY($2) AND (expires_at IS NULL OR expires_at > statement_timestamp())`,
		sessionID, pq.Array(cursors))
	if err != nil {
		return err
	}
	defer rows.Close()
	for rows.Next() {
		var cursor uint64
		var payload []byte
		if err := rows.Scan(&cursor, &payload); err != nil {
			return err
		}
		boundary := byCursor[cursor]
		if boundary == nil {
			return fmt.Errorf("retained HTTP body has no journal reference at cursor %d", cursor)
		}
		computed := sha256.Sum256(payload)
		if !bytes.Equal(computed[:], boundary.GetHttpBodySha256()) {
			return fmt.Errorf("retained HTTP body content disagrees at cursor %d", cursor)
		}
		boundary.Payload = bytes.Clone(payload)
	}
	return rows.Err()
}

// DeleteExpiredHTTPBodies deletes at most limit expired bodies and never edits journal entries.
func (s *Store) DeleteExpiredHTTPBodies(ctx context.Context, limit int) (int64, error) {
	if limit < 1 {
		return 0, fmt.Errorf("HTTP body cleanup limit must be positive")
	}
	result, err := s.db.ExecContext(ctx, `WITH expired AS (
		SELECT session_id, cursor FROM session_http_body
		WHERE expires_at IS NOT NULL AND expires_at <= clock_timestamp()
		ORDER BY expires_at, session_id, cursor
		LIMIT $1 FOR UPDATE SKIP LOCKED
	)
	DELETE FROM session_http_body body USING expired
	WHERE body.session_id=expired.session_id AND body.cursor=expired.cursor`, limit)
	if err != nil {
		return 0, err
	}
	return result.RowsAffected()
}

// RunHTTPBodyExpiry removes expired optional copies in bounded batches. The retained journal and
// its hash references are never touched by this worker.
func (s *Store) RunHTTPBodyExpiry(ctx context.Context, interval time.Duration, batchSize int) {
	if interval <= 0 || batchSize < 1 {
		panic("History HTTP body cleanup interval and batch size must be positive")
	}
	for {
		deleted, err := s.DeleteExpiredHTTPBodies(ctx, batchSize)
		if err != nil {
			if ctx.Err() != nil {
				return
			}
			slog.WarnContext(ctx, "History HTTP body expiry cleanup failed", "error", err)
			// Retry after the configured interval; do not spin on an unavailable database.
			timer := time.NewTimer(interval)
			select {
			case <-ctx.Done():
				timer.Stop()
				return
			case <-timer.C:
			}
			continue
		}
		if deleted == int64(batchSize) {
			continue
		}
		timer := time.NewTimer(interval)
		select {
		case <-ctx.Done():
			timer.Stop()
			return
		case <-timer.C:
		}
	}
}
