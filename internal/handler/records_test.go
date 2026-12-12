package handler_test

import (
	"net/http"
	"testing"
	"time"
)

// POST /workouts/{id}/finish answers with the records the workout set,
// against the user's earlier workouts; finishing again has none to show.
func TestFinishRecords(t *testing.T) {
	t.Parallel()
	h := newServer(t)
	alice := signUp(t, h)

	var ex, before, today, record idOnly
	alice.must(http.StatusCreated, "POST", "/exercises", exerciseBody("Alice press"), &ex)
	alice.must(http.StatusCreated, "POST", "/workouts",
		map[string]any{"performed_at": time.Now().Add(-72 * time.Hour).Format(time.RFC3339)}, &before)
	for _, s := range []map[string]any{{"reps": 5, "weight_kg": 100}, {"reps": 8, "weight_kg": 97.5}} {
		s["exercise_id"] = ex.ID
		alice.must(http.StatusCreated, "POST", "/workouts/"+before.ID+"/sets", s)
	}

	alice.must(http.StatusCreated, "POST", "/workouts", map[string]any{}, &today)
	alice.must(http.StatusCreated, "POST", "/workouts/"+today.ID+"/sets",
		map[string]any{"exercise_id": ex.ID, "reps": 9, "weight_kg": 97.5}, &record)
	alice.must(http.StatusCreated, "POST", "/workouts/"+today.ID+"/sets",
		map[string]any{"exercise_id": ex.ID, "reps": 5, "weight_kg": 60}) // a warm-up

	type finished struct {
		ID         string     `json:"id"`
		FinishedAt *time.Time `json:"finished_at"`
		Records    []struct {
			ExerciseID string   `json:"exercise_id"`
			SetID      string   `json:"set_id"`
			Kind       string   `json:"kind"`
			Gain       float64  `json:"gain"`
			AtKg       *float64 `json:"at_kg"`
		} `json:"records"`
	}
	var got finished
	alice.must(http.StatusOK, "POST", "/workouts/"+today.ID+"/finish", nil, &got)
	if got.ID != today.ID || got.FinishedAt == nil {
		t.Fatalf("finish answered %+v, want the finished workout", got)
	}
	if len(got.Records) != 1 {
		t.Fatalf("records = %+v, want one", got.Records)
	}
	r := got.Records[0]
	if r.ExerciseID != ex.ID || r.SetID != record.ID || r.Kind != "reps" || r.Gain != 1 || r.AtKg == nil || *r.AtKg != 97.5 {
		t.Fatalf("record = %+v, want 97.5 × 9 as +1 rep at 97.5", r)
	}

	// Finishing the first workout had nothing before it; finishing today's
	// again is "Done" on a finished workout: no recap, no records.
	alice.must(http.StatusOK, "POST", "/workouts/"+today.ID+"/finish", nil, &got)
	if got.Records == nil || len(got.Records) != 0 {
		t.Fatalf("finishing again: records = %+v, want []", got.Records)
	}
}
