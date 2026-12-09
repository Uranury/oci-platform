package db_test

import (
	"context"
	"testing"

	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/Uranury/oci-platform/internal/db"
	"github.com/Uranury/oci-platform/internal/testdb"
)

func TestMain(m *testing.M) { testdb.Main(m) }

// setVersion stands in for a newer release's migration: the database is at
// a version this binary has no migration for.
func setVersion(t *testing.T, pool *pgxpool.Pool, version int, dirty bool) {
	t.Helper()
	if _, err := pool.Exec(context.Background(),
		"UPDATE schema_migrations SET version = $1, dirty = $2", version, dirty); err != nil {
		t.Fatalf("set schema version: %v", err)
	}
}

func readVersion(t *testing.T, pool *pgxpool.Pool) (version int, dirty bool) {
	t.Helper()
	if err := pool.QueryRow(context.Background(),
		"SELECT version, dirty FROM schema_migrations").Scan(&version, &dirty); err != nil {
		t.Fatalf("read schema version: %v", err)
	}
	return version, dirty
}

func TestMigrateUpToDate(t *testing.T) {
	t.Parallel()
	pool := testdb.New(t)
	before, _ := readVersion(t, pool)

	if err := db.Migrate(pool.Config().ConnString()); err != nil {
		t.Fatalf("Migrate on an up-to-date database: %v", err)
	}
	if after, dirty := readVersion(t, pool); after != before || dirty {
		t.Fatalf("version %d (dirty %v), want %d", after, dirty, before)
	}
}

// A rollback: an older release starts on a database a newer one migrated.
// Expand-then-contract makes that safe, so it must start, and leave the
// schema alone.
func TestMigrateNewerSchema(t *testing.T) {
	t.Parallel()
	pool := testdb.New(t)
	setVersion(t, pool, 999, false)

	if err := db.Migrate(pool.Config().ConnString()); err != nil {
		t.Fatalf("Migrate on a newer schema: %v", err)
	}
	if v, dirty := readVersion(t, pool); v != 999 || dirty {
		t.Fatalf("version %d (dirty %v), want 999 untouched", v, dirty)
	}
}

// A newer migration that failed halfway needs a person, whichever release
// starts.
func TestMigrateNewerSchemaDirty(t *testing.T) {
	t.Parallel()
	pool := testdb.New(t)
	setVersion(t, pool, 999, true)

	if err := db.Migrate(pool.Config().ConnString()); err == nil {
		t.Fatal("Migrate on a dirty newer schema succeeded, want an error")
	}
}
