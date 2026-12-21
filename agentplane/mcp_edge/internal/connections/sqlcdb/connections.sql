-- name: ListConnectionsAfter :many
SELECT *
FROM external_connection
WHERE (created_at, id) > (sqlc.arg(after_time)::timestamptz, sqlc.arg(after_id)::uuid)
ORDER BY created_at, id
LIMIT sqlc.arg(page_size)::int;
