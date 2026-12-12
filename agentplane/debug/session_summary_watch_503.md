# Session summary watch returned 503 at startup

On 2026-11-26, the unfiltered History summary watch returned HTTP 503 on three staging page loads.
No retry was seen within about eight seconds. A later manual request streamed successfully, and
the History logs reviewed at the time did not explain the refusals.

## Reproduced paths

- An unavailable gRPC peer can produce the 503 without a request reaching History. The
  [App facade test](../app/internal/server/streamapi_test.go) stops the peer before opening the
  notification watch and checks for HTTP 503 with top-level gRPC `Unavailable` (`code: 14`).
- A complete 503 already triggers a retry. The [browser reader](../app/frontend/transport/stream_reader.ts)
  reads the error body and schedules the first retry after 500–1000 ms. An incomplete error body
  could previously hold the Thread's watch open indefinitely, as could an accepted response with
  no first frame. The [Thread sync tests](../app/frontend/sessions/electric/sync.test.tsx) cover
  recovery from both a complete 503 and a 503 whose body stalls.
- The Thread now reads its scope directly. It opens the notification watch when it still needs
  a fold, with a 10-second first-frame deadline. History subscribes before sending the initial
  `changed` frame, so that frame prompts another scope read even if the fold already appeared.
  Electric still checks the epoch on every shape request and prompts a fresh scope read when it
  retires. [Thread sync](../app/frontend/sessions/electric/sync.tsx)

## Historical attribution

The November report includes neither the 503 response body nor ingress request metadata. The
current staging App and History Pods postdate the incident, and the diagnostic account lacks
access to retained Loki logs. The original 503 source and the apparent lack of retry remain
unverified.

For a recurrence, capture the failed response body, response headers, timestamp, and the next
request for the same watch. A gRPC status body identifies the App's generated facade. An
App `detail` envelope can identify a failure opening the facade itself. Correlate those with the
ingress response details and App-to-History RPC trace for the specific request. [App facade routing](../app/internal/httpapi/streams/routes.go)
