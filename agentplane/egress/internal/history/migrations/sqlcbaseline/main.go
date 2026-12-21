// Command sqlcbaseline exposes the fresh-install branch of egress v5 to sqlc.
// Goose runs the original file, including the upgrade guard.
package main

import (
	"fmt"
	"log"
	"os"
	"strings"
)

func main() {
	if len(os.Args) != 3 {
		log.Fatal("usage: sqlcbaseline INPUT OUTPUT")
	}
	in, err := os.ReadFile(os.Args[1])
	if err != nil {
		log.Fatal(err)
	}
	out, err := schema(string(in))
	if err != nil {
		log.Fatalf("%s: %v", os.Args[1], err)
	}
	if err := os.WriteFile(os.Args[2], []byte(out), 0o644); err != nil {
		log.Fatal(err)
	}
}

// Match the control flow of this particular baseline. Refuse unexpected branches
// rather than silently feeding sqlc part of the schema.
func schema(script string) (string, error) {
	// The squashed v5 has a standalone guard followed by ordinary DDL.
	if strings.Contains(script, "\n-- +goose StatementEnd\n\nCREATE TABLE egress_decision (") {
		return script, nil
	}
	const (
		before = iota
		fresh
		upgrade
		after
	)
	state := before
	var out strings.Builder
	var table, uid bool
	for line := range strings.Lines(script) {
		statement := strings.Join(strings.Fields(line), " ")
		switch statement {
		case "IF version = 0 THEN":
			if state != before {
				return "", fmt.Errorf("unexpected fresh-install branch")
			}
			state = fresh
		case "ELSIF version <> 4 OR to_regclass('egress_decision_identity_recent') IS NULL THEN":
			if state != fresh || out.Len() == 0 {
				return "", fmt.Errorf("missing fresh-install DDL")
			}
			state = upgrade
		case "-- +goose StatementEnd":
			if state != upgrade {
				return "", fmt.Errorf("missing upgrade guard")
			}
			state = after
		default:
			if state == fresh && strings.HasPrefix(statement, "CREATE TABLE egress_decision (") {
				table = true
			}
			if state == after && strings.HasPrefix(statement, "ALTER TABLE egress_decision ADD COLUMN subject_identity_uid ") {
				uid = true
			}
			if state == fresh || state == after {
				out.WriteString(line)
			}
		}
	}
	if state != after || !table || !uid {
		return "", fmt.Errorf("expected the egress v5 conditional baseline")
	}
	return out.String(), nil
}
