package models

import (
	"math"
	"sort"

	"github.com/google/uuid"
)

// RecordKind is what an all-time record beat.
type RecordKind string

const (
	// RecordWeight: heavier than anything lifted before, at any reps.
	RecordWeight RecordKind = "weight"
	// RecordReps: more reps at a weight lifted before than the best at
	// that weight or heavier.
	RecordReps RecordKind = "reps"
	// RecordDuration: longer than ever.
	RecordDuration RecordKind = "duration"
	// RecordDistance: further than ever.
	RecordDistance RecordKind = "distance"
)

// RecordEligible is the share of the heaviest weight ever below which a
// set's weight can't set a record on a weight-and-reps exercise (light and
// back-off sets); its reps play no part. To be tuned on real history
// (.roadmap/PLAN.md).
const RecordEligible = 0.8

// Record is an all-time record set in a workout, one per exercise at most.
// Gain is what it beat the best by, in the kind's unit: kg, reps, seconds
// or metres. AtKg, for a rep record, is the weight it was done at.
type Record struct {
	ExerciseID uuid.UUID  `json:"exercise_id"`
	SetID      uuid.UUID  `json:"set_id"`
	Kind       RecordKind `json:"kind"`
	Gain       float64    `json:"gain"`
	AtKg       *float64   `json:"at_kg,omitempty"`
}

// FindRecords returns the workout's records: per exercise, of its sets that
// beat the bests from earlier workouts, the one ranked first (heaviest, then
// most reps; longest or furthest, then heaviest). Sets carry their
// exercise's tracking type. Exercises come in the order first logged. An
// exercise without bests (a first time) never has a record.
func FindRecords(sets []WorkoutSet, bests []ExerciseBests) []Record {
	byID := make(map[uuid.UUID]ExerciseBests, len(bests))
	for _, b := range bests {
		byID[b.ExerciseID] = b
	}
	var order []uuid.UUID
	groups := map[uuid.UUID][]WorkoutSet{}
	for _, s := range sets {
		if _, seen := groups[s.ExerciseID]; !seen {
			order = append(order, s.ExerciseID)
		}
		groups[s.ExerciseID] = append(groups[s.ExerciseID], s)
	}
	out := []Record{}
	for _, id := range order {
		b, ok := byID[id]
		if !ok {
			continue
		}
		ranked := append([]WorkoutSet(nil), groups[id]...)
		sort.SliceStable(ranked, func(i, j int) bool { return better(ranked[i], ranked[j]) })
		for _, s := range ranked {
			if r, ok := beats(b, s); ok {
				out = append(out, r)
				break
			}
		}
	}
	return out
}

// beats is the record a single set sets against the bests, in this order:
//  1. no earlier history: a baseline (FindRecords skips those);
//  2. on weight-and-reps exercises, a set whose weight is below
//     RecordEligible of the heaviest weight ever is not eligible, whatever
//     its reps. Not on bodyweight exercises: there the weight is only the
//     added load, so after one weighted set every bodyweight-only set would
//     fall below it;
//  3. heavier than the heaviest ever, at any reps: a weight record;
//  4. at a weight lifted exactly before, with more reps than the best at that
//     weight or heavier: a rep record (a new weight only sets a baseline);
//  5. anything else: none. Ties never count.
//
// Duration and distance: longer or further than ever.
func beats(b ExerciseBests, s WorkoutSet) (Record, bool) {
	r := Record{ExerciseID: s.ExerciseID, SetID: s.ID}
	switch s.ExerciseTrackingType {
	case WeightReps, BodyweightReps:
		if len(b.ByWeight) == 0 || s.Reps == nil {
			return r, false
		}
		w, reps := val(s.WeightKg), *s.Reps
		heaviest := 0.0
		for _, x := range b.ByWeight {
			heaviest = math.Max(heaviest, x.WeightKg)
		}
		if s.ExerciseTrackingType == WeightReps && w < heaviest*RecordEligible {
			return r, false
		}
		if w > heaviest {
			r.Kind, r.Gain = RecordWeight, round2(w-heaviest)
			return r, true
		}
		lifted, most := false, 0
		for _, x := range b.ByWeight {
			lifted = lifted || x.WeightKg == w
			if x.WeightKg >= w {
				most = max(most, x.Reps)
			}
		}
		if !lifted || reps <= most {
			return r, false
		}
		r.Kind, r.Gain, r.AtKg = RecordReps, float64(reps-most), &w
		return r, true
	case Duration:
		if d := s.DurationSeconds; d != nil && b.DurationSeconds > 0 && *d > b.DurationSeconds {
			r.Kind, r.Gain = RecordDuration, float64(*d-b.DurationSeconds)
			return r, true
		}
	case Distance:
		if d := s.DistanceM; d != nil && b.DistanceM > 0 && *d > b.DistanceM {
			r.Kind, r.Gain = RecordDistance, round2(*d-b.DistanceM)
			return r, true
		}
	}
	return r, false
}

// better ranks sets like the recap's top set: weight then reps for lifts,
// duration or distance then weight for the rest.
func better(a, b WorkoutSet) bool {
	var keys [2][2]float64
	switch a.ExerciseTrackingType {
	case Duration:
		keys = [2][2]float64{{ival(a.DurationSeconds), ival(b.DurationSeconds)}, {val(a.WeightKg), val(b.WeightKg)}}
	case Distance:
		keys = [2][2]float64{{val(a.DistanceM), val(b.DistanceM)}, {val(a.WeightKg), val(b.WeightKg)}}
	default:
		keys = [2][2]float64{{val(a.WeightKg), val(b.WeightKg)}, {ival(a.Reps), ival(b.Reps)}}
	}
	for _, k := range keys {
		if k[0] != k[1] {
			return k[0] > k[1]
		}
	}
	return false
}

func val(p *float64) float64 {
	if p == nil {
		return 0
	}
	return *p
}

func ival(p *int) float64 {
	if p == nil {
		return 0
	}
	return float64(*p)
}

func round2(f float64) float64 { return math.Round(f*100) / 100 }
