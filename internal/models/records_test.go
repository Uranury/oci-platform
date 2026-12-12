package models_test

import (
	"fmt"
	"sort"
	"testing"

	"github.com/Uranury/oci-platform/internal/models"
	"github.com/google/uuid"
)

var exercise = uuid.MustParse("00000000-0000-0000-0000-0000000000e1")

func lift(tt models.TrackingType, kg float64, reps int) models.WorkoutSet {
	return models.WorkoutSet{ID: uuid.New(), ExerciseID: exercise, ExerciseTrackingType: tt, WeightKg: &kg, Reps: &reps}
}

// bestsOf builds the bests the way ListBests does: per weight, the most reps.
func bestsOf(history []models.WorkoutSet) []models.ExerciseBests {
	if len(history) == 0 {
		return nil
	}
	most := map[float64]int{}
	for _, s := range history {
		most[*s.WeightKg] = max(most[*s.WeightKg], *s.Reps)
	}
	b := models.ExerciseBests{ExerciseID: exercise}
	for w, r := range most {
		b.ByWeight = append(b.ByWeight, models.WeightBest{WeightKg: w, Reps: r})
	}
	sort.Slice(b.ByWeight, func(i, j int) bool { return b.ByWeight[i].WeightKg < b.ByWeight[j].WeightKg })
	return []models.ExerciseBests{b}
}

func describe(r []models.Record) string {
	if len(r) == 0 {
		return "none"
	}
	if r[0].AtKg != nil {
		return fmt.Sprintf("%s +%g at %g", r[0].Kind, r[0].Gain, *r[0].AtKg)
	}
	return fmt.Sprintf("%s +%g", r[0].Kind, r[0].Gain)
}

// Each row is one workout with one set, judged against the rows before it.
func TestRecordsReplay(t *testing.T) {
	type row struct {
		kg   float64
		reps int
		want string
	}
	for _, tc := range []struct {
		name string
		tt   models.TrackingType
		rows []row
	}{
		{"the owner's table", models.WeightReps, []row{
			{100, 5, "none"},             // first ever: baseline
			{90, 8, "none"},              // first time at 90: baseline
			{97.5, 8, "none"},            // first time at 97.5: baseline
			{100, 8, "reps +3 at 100"},   // lifted 100 before, 8 beats the best of 5
			{97.5, 9, "reps +1 at 97.5"}, // 9 beats the best of 8 at 97.5 or heavier
		}},
		{"weight records, ties, the 80% floor", models.WeightReps, []row{
			{100, 5, "none"},
			{102.5, 5, "weight +2.5"},      // heavier than ever
			{102.5, 5, "none"},             // a tie
			{102.5, 6, "reps +1 at 102.5"}, //
			{60, 12, "none"},               // below 80% of 102.5 (82)
			{60, 13, "none"},               // still below it
			{82.5, 10, "none"},             // eligible, but a new weight
			{82.5, 11, "reps +1 at 82.5"},  //
			{80, 12, "none"},               // below 82
			{100, 7, "reps +1 at 100"},     // at 100 or heavier the most was 6
			{110, 1, "weight +7.5"},        // heavier at any reps, even a single
		}},
		{"pull-ups: no floor, added weight", models.BodyweightReps, []row{
			{0, 10, "none"},
			{0, 12, "reps +2 at 0"},
			{10, 6, "weight +10"},
			{10, 6, "none"},
			{5, 9, "none"}, // a new weight
			{10, 7, "reps +1 at 10"},
			{20, 3, "weight +10"},
			{0, 13, "reps +1 at 0"}, // the 80% floor would have blocked this
		}},
	} {
		t.Run(tc.name, func(t *testing.T) {
			var history []models.WorkoutSet
			for _, r := range tc.rows {
				s := lift(tc.tt, r.kg, r.reps)
				if got := describe(models.FindRecords([]models.WorkoutSet{s}, bestsOf(history))); got != r.want {
					t.Errorf("%g × %d: got %s, want %s", r.kg, r.reps, got, r.want)
				}
				history = append(history, s)
			}
		})
	}
}

func TestRecordsDurationDistance(t *testing.T) {
	sec, m := func(v int) *int { return &v }, func(v float64) *float64 { return &v }
	plank := models.ExerciseBests{ExerciseID: exercise, ByWeight: []models.WeightBest{}, DurationSeconds: 90}
	for _, tc := range []struct {
		set  models.WorkoutSet
		best models.ExerciseBests
		want string
	}{
		{models.WorkoutSet{ExerciseTrackingType: models.Duration, DurationSeconds: sec(105)}, plank, "duration +15"},
		{models.WorkoutSet{ExerciseTrackingType: models.Duration, DurationSeconds: sec(90)}, plank, "none"},
		{models.WorkoutSet{ExerciseTrackingType: models.Distance, DistanceM: m(60), WeightKg: m(32)},
			models.ExerciseBests{ExerciseID: exercise, DistanceM: 40}, "distance +20"},
		{models.WorkoutSet{ExerciseTrackingType: models.Distance, DistanceM: m(40)},
			models.ExerciseBests{ExerciseID: exercise, DistanceM: 40}, "none"},
	} {
		tc.set.ExerciseID = exercise
		if got := describe(models.FindRecords([]models.WorkoutSet{tc.set}, []models.ExerciseBests{tc.best})); got != tc.want {
			t.Errorf("%+v: got %s, want %s", tc.set, got, tc.want)
		}
	}
}

// A workout: one record per exercise at most, the top-ranked record set;
// a first-time exercise has none; exercises in the order first logged.
func TestRecordsWorkout(t *testing.T) {
	squat := uuid.New()
	history := bestsOf([]models.WorkoutSet{lift(models.WeightReps, 100, 5), lift(models.WeightReps, 97.5, 8)})
	sets := []models.WorkoutSet{
		lift(models.WeightReps, 97.5, 9),  // a rep record
		lift(models.WeightReps, 102.5, 3), // a weight record, ranked higher
		lift(models.WeightReps, 60, 5),    // a warm-up
	}
	sq := lift(models.WeightReps, 140, 5) // a first time: no record
	sq.ExerciseID = squat
	got := models.FindRecords(append([]models.WorkoutSet{sq}, sets...), history)
	if len(got) != 1 || got[0].SetID != sets[1].ID || describe(got) != "weight +2.5" {
		t.Fatalf("got %+v, want only bench's 102.5 × 3 (weight +2.5)", got)
	}
	if got := models.FindRecords(nil, history); got == nil || len(got) != 0 {
		t.Errorf("no sets: got %#v, want an empty list", got)
	}
}
