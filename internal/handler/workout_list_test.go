package handler_test

import (
	"net/http"
	"net/url"
	"testing"
	"time"
)

// GET /workouts pages by cursor: ?limit=N, then the last row's performed_at
// and id as before_at/before_id.
func TestWorkoutListPages(t *testing.T) {
	t.Parallel()
	h := newServer(t)
	alice, bob := signUp(t, h), signUp(t, h)

	for _, at := range []string{"2026-03-01T10:00:00Z", "2026-03-02T10:00:00.123456Z", "2026-03-03T10:00:00Z"} {
		alice.must(http.StatusCreated, "POST", "/workouts", map[string]any{"performed_at": at})
	}
	bob.must(http.StatusCreated, "POST", "/workouts", map[string]any{"performed_at": "2026-03-02T12:00:00Z"})

	type row struct {
		ID          string    `json:"id"`
		PerformedAt time.Time `json:"performed_at"`
	}
	at := func(s string) time.Time { v, _ := time.Parse(time.RFC3339Nano, s); return v }
	var page []row
	alice.must(http.StatusOK, "GET", "/workouts?limit=2", nil, &page)
	if len(page) != 2 || !page[0].PerformedAt.Equal(at("2026-03-03T10:00:00Z")) {
		t.Fatalf("first page: %+v", page)
	}
	last := page[1]
	next := "/workouts?limit=2&before_at=" + url.QueryEscape(last.PerformedAt.Format(time.RFC3339Nano)) + "&before_id=" + last.ID
	alice.must(http.StatusOK, "GET", next, nil, &page)
	if len(page) != 1 || !page[0].PerformedAt.Equal(at("2026-03-01T10:00:00Z")) {
		t.Fatalf("second page (after %s, microseconds kept): %+v", last.PerformedAt, page)
	}
	alice.must(http.StatusOK, "GET", "/workouts", nil, &page)
	if len(page) != 3 {
		t.Fatalf("default page: %d workouts, want all 3", len(page))
	}

	for _, q := range []string{
		"limit=x", "limit=-1", "limit=101",
		"before_at=2026-03-02T10:00:00Z",                            // no id
		"before_id=" + last.ID,                                      // no time
		"before_at=yesterday&before_id=" + last.ID,                  // not RFC 3339
		"before_at=2026-03-02T10:00:00Z&before_id=not-a-workout-id", // not a UUID
	} {
		if code, body := alice.do("GET", "/workouts?"+q, nil); code != http.StatusBadRequest {
			t.Errorf("GET ?%s: got %d %s, want 400", q, code, body)
		}
	}
}
