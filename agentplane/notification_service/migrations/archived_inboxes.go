package migrations

import (
	"context"
	"database/sql"

	"github.com/lib/pq"
)

// ArchivedInboxReport describes the archived Session snapshot and its Notification rows.
type ArchivedInboxReport struct {
	SessionCount int
	InboxCount   int
	DeletedCount int
}

// DeleteArchivedInboxes snapshots App-archived Session IDs for this invocation and, when apply is
// true, permanently deletes their Notification Service inboxes. Re-running the command takes a
// fresh snapshot and is safe when the archived inboxes have already been deleted.
func DeleteArchivedInboxes(ctx context.Context, appDB, notificationDB *sql.DB, apply bool) (ArchivedInboxReport, error) {
	rows, err := appDB.QueryContext(ctx, `SELECT id::text FROM thread WHERE archived = true ORDER BY id`)
	if err != nil {
		return ArchivedInboxReport{}, err
	}
	defer rows.Close()
	var sessions []string
	for rows.Next() {
		var id string
		if err := rows.Scan(&id); err != nil {
			return ArchivedInboxReport{}, err
		}
		sessions = append(sessions, id)
	}
	if err := rows.Err(); err != nil {
		return ArchivedInboxReport{}, err
	}
	if len(sessions) == 0 {
		return ArchivedInboxReport{}, nil
	}
	tx, err := notificationDB.BeginTx(ctx, nil)
	if err != nil {
		return ArchivedInboxReport{}, err
	}
	defer tx.Rollback()
	var inboxCount int
	if err := tx.QueryRowContext(ctx, `SELECT count(*) FROM inbox WHERE session_id = ANY($1)`, pq.Array(sessions)).Scan(&inboxCount); err != nil {
		return ArchivedInboxReport{}, err
	}
	report := ArchivedInboxReport{SessionCount: len(sessions), InboxCount: inboxCount}
	if apply {
		if _, err := tx.ExecContext(ctx, `DELETE FROM inbox WHERE session_id = ANY($1)`, pq.Array(sessions)); err != nil {
			return ArchivedInboxReport{}, err
		}
		report.DeletedCount = inboxCount
	}
	if err := tx.Commit(); err != nil {
		return ArchivedInboxReport{}, err
	}
	return report, nil
}
