// Package db wires up the database connection pool and applies schema
// migrations. The migration SQL files are embedded into the binary at
// compile time (see migrations.FS) rather than read from disk, so
// deployment doesn't need to ship the migrations/ directory.
package db

import (
	"errors"
	"fmt"
	"io/fs"
	"log/slog"
	"strings"

	"github.com/golang-migrate/migrate/v4"
	_ "github.com/golang-migrate/migrate/v4/database/pgx/v5"
	"github.com/golang-migrate/migrate/v4/source"
	"github.com/golang-migrate/migrate/v4/source/iofs"

	"github.com/Uranury/oci-platform/migrations"
)

// Migrate applies all pending "up" migrations against databaseURL. It is a
// no-op (not an error) if the schema is already at the latest version.
func Migrate(databaseURL string) (err error) {
	src, err := iofs.New(migrations.FS, ".")
	if err != nil {
		return fmt.Errorf("db: init migration source: %w", err)
	}

	m, err := migrate.NewWithSourceInstance("iofs", src, toMigrateDSN(databaseURL))
	if err != nil {
		return fmt.Errorf("db: init migrator: %w", err)
	}
	defer func() {
		// Close returns the source and database driver's close errors
		// separately; only surface them if Up itself didn't already fail.
		if srcErr, dbErr := m.Close(); err == nil {
			err = errors.Join(srcErr, dbErr)
		}
	}()

	// A schema newer than this release's newest migration: a newer release
	// migrated it and this one is a rollback. golang-migrate's Up would
	// refuse (it can't find the database's version among ours), so the
	// rollback could never start. Migrations are expand-then-contract
	// (CONTRIBUTING.md), so the older code works on the newer schema: run on
	// it and leave it alone. A dirty version still goes to Up, which fails:
	// a half-applied migration needs a person.
	latest, err := latestVersion(src)
	if err != nil {
		return err
	}
	current, dirty, verErr := m.Version()
	switch {
	case errors.Is(verErr, migrate.ErrNilVersion):
		// A new database: nothing applied yet.
	case verErr != nil:
		return fmt.Errorf("db: read schema version: %w", verErr)
	case current > latest && !dirty:
		slog.Warn("database schema is newer than this release: running on it unmigrated (a rollback?)",
			"schema_version", current, "release_version", latest)
		return nil
	}

	if upErr := m.Up(); upErr != nil && !errors.Is(upErr, migrate.ErrNoChange) {
		return fmt.Errorf("db: apply migrations: %w", upErr)
	}
	return nil
}

// toMigrateDSN rewrites a standard postgres:// / postgresql:// connection
// string to the pgx5:// scheme golang-migrate's pgx driver expects.
// latestVersion is the newest migration embedded in this binary.
func latestVersion(src source.Driver) (uint, error) {
	v, err := src.First()
	if err != nil {
		return 0, fmt.Errorf("db: read first migration: %w", err)
	}
	for {
		next, err := src.Next(v)
		if errors.Is(err, fs.ErrNotExist) {
			return v, nil
		}
		if err != nil {
			return 0, fmt.Errorf("db: read migration after %d: %w", v, err)
		}
		v = next
	}
}

func toMigrateDSN(databaseURL string) string {
	for _, prefix := range []string{"postgres://", "postgresql://"} {
		if strings.HasPrefix(databaseURL, prefix) {
			return "pgx5://" + strings.TrimPrefix(databaseURL, prefix)
		}
	}
	return databaseURL
}
