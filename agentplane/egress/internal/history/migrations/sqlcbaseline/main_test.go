package main

import (
	"strings"
	"testing"
)

func TestSchema(t *testing.T) {
	const script = "IF version = 0 THEN\nCREATE TABLE egress_decision (id int);\n ELSIF version <> 4 OR to_regclass('egress_decision_identity_recent') IS NULL THEN\nRAISE EXCEPTION 'upgrade';\nEND IF;\n-- +goose StatementEnd\nALTER TABLE egress_decision ADD COLUMN subject_identity_uid text;"
	got, err := schema(script)
	if err != nil || got != "CREATE TABLE egress_decision (id int);\nALTER TABLE egress_decision ADD COLUMN subject_identity_uid text;" {
		t.Fatalf("schema: %q, %v", got, err)
	}
	for _, bad := range []string{script + script, strings.Replace(script, "subject_identity_uid", "missing", 1), strings.Replace(script, "ELSIF", "ELSE", 1), strings.Replace(script, "-- +goose StatementEnd", "", 1)} {
		if _, err := schema(bad); err == nil {
			t.Errorf("accepted unexpected baseline: %q", bad)
		}
	}
}
