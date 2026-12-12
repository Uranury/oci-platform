-- name: CreateWorkoutSet :one
WITH inserted AS (
    INSERT INTO workout_sets (workout_id, exercise_id, reps, weight_kg, duration_seconds, distance_m)
    VALUES (@workout_id, @exercise_id, @reps, @weight_kg, @duration_seconds, @distance_m)
    RETURNING *
)
SELECT i.id, i.workout_id, i.exercise_id, i.reps, i.weight_kg, i.duration_seconds,
    i.distance_m, i.created_at,
    e.name AS exercise_name, e.tracking_type AS exercise_tracking_type
FROM inserted i JOIN exercises e ON e.id = i.exercise_id;

-- The join resolves archived exercises too, so history keeps its names.
-- name: GetWorkoutSet :one
SELECT sqlc.embed(s), e.name AS exercise_name, e.tracking_type AS exercise_tracking_type
FROM workout_sets s JOIN exercises e ON e.id = s.exercise_id
WHERE s.id = @id;

-- name: ListWorkoutSets :many
SELECT sqlc.embed(s), e.name AS exercise_name, e.tracking_type AS exercise_tracking_type
FROM workout_sets s JOIN exercises e ON e.id = s.exercise_id
WHERE s.workout_id = @workout_id
ORDER BY s.created_at;

-- Scoped to the workout so a set ID from another workout never matches.
-- name: UpdateWorkoutSet :one
WITH updated AS (
    UPDATE workout_sets ws SET exercise_id = @exercise_id, reps = @reps, weight_kg = @weight_kg,
        duration_seconds = @duration_seconds, distance_m = @distance_m
    WHERE ws.id = @id AND ws.workout_id = @workout_id
    RETURNING ws.*
)
SELECT u.id, u.workout_id, u.exercise_id, u.reps, u.weight_kg, u.duration_seconds,
    u.distance_m, u.created_at,
    e.name AS exercise_name, e.tracking_type AS exercise_tracking_type
FROM updated u JOIN exercises e ON e.id = u.exercise_id;

-- name: DeleteWorkoutSet :execrows
DELETE FROM workout_sets WHERE id = @id;

-- For each exercise, the sets from the user's most recent workout before
-- @before that included it ("last time"), excluding @exclude_workout_id.
-- Archived exercises are kept so their history still reads right.
-- name: ListPreviousSets :many
WITH latest AS (
    SELECT DISTINCT ON (s.exercise_id) s.exercise_id, w.id AS workout_id
    FROM workout_sets s JOIN workouts w ON w.id = s.workout_id
    WHERE w.user_id = @user_id AND w.id <> @exclude_workout_id AND w.performed_at < @before
    ORDER BY s.exercise_id, w.performed_at DESC, w.id
)
SELECT sqlc.embed(s), e.name AS exercise_name, e.tracking_type AS exercise_tracking_type,
    w.performed_at AS workout_performed_at
FROM latest l
JOIN workout_sets s ON s.exercise_id = l.exercise_id AND s.workout_id = l.workout_id
JOIN exercises e ON e.id = s.exercise_id
JOIN workouts w ON w.id = s.workout_id
ORDER BY s.exercise_id, s.created_at;

-- name: ListExerciseHistory :many
-- The user's most recent workouts that include the exercise (newest first,
-- at most @max_workouts), each with its sets of it in logged order.
WITH recent AS (
    SELECT w.id, w.performed_at
    FROM workouts w
    WHERE w.user_id = @user_id
      AND EXISTS (SELECT 1 FROM workout_sets s WHERE s.workout_id = w.id AND s.exercise_id = @exercise_id)
    ORDER BY w.performed_at DESC, w.id
    LIMIT @max_workouts
)
SELECT sqlc.embed(s), e.name AS exercise_name, e.tracking_type AS exercise_tracking_type,
    r.performed_at AS workout_performed_at
FROM recent r
JOIN workout_sets s ON s.workout_id = r.id AND s.exercise_id = @exercise_id
JOIN exercises e ON e.id = s.exercise_id
ORDER BY r.performed_at DESC, r.id, s.created_at;

-- name: ListExportSets :many
-- Every set the user logged in workouts performed in [@from_at, @to_at), for
-- the CSV export: workouts oldest first, each in its own exercise order,
-- sets in logged order and numbered per exercise. Archived exercises keep
-- their names here as in the history.
SELECT w.id AS workout_id, w.performed_at, w.name AS workout_name, w.notes AS workout_notes,
    e.name AS exercise_name, e.tracking_type AS exercise_tracking_type,
    (row_number() OVER (PARTITION BY s.workout_id, s.exercise_id ORDER BY s.created_at, s.id))::int AS set_number,
    s.reps, s.weight_kg, s.duration_seconds, s.distance_m
FROM workout_sets s
JOIN workouts w ON w.id = s.workout_id
JOIN exercises e ON e.id = s.exercise_id
LEFT JOIN workout_exercises we ON we.workout_id = s.workout_id AND we.exercise_id = s.exercise_id
WHERE w.user_id = @user_id AND w.performed_at >= @from_at AND w.performed_at < @to_at
ORDER BY w.performed_at, w.id, we.position, we.id, s.created_at, s.id;

-- name: ListBests :many
-- The user's bests before a workout, for the exercises on its list: one row
-- per exercise and weight (a bodyweight set without added weight is 0 kg)
-- with the most reps done at it, and the longest duration and furthest
-- distance among its sets. A weight record is heavier than every weight
-- here; a rep record is at a weight that is here, with more reps than any
-- row at that weight or heavier. Sets from this workout and from workouts
-- dated after it don't count, so reopening an old workout compares it with
-- what came before it. 0 means none: the table's CHECKs keep real reps,
-- durations and distances above 0.
SELECT s.exercise_id,
    coalesce(s.weight_kg, 0)::numeric AS weight_kg,
    coalesce(max(s.reps), 0)::int AS best_reps,
    coalesce(max(s.duration_seconds), 0)::int AS best_duration_seconds,
    coalesce(max(s.distance_m), 0)::numeric AS best_distance_m
FROM workout_sets s
JOIN workouts w ON w.id = s.workout_id
WHERE w.user_id = @user_id
    AND w.id <> @workout_id
    AND w.performed_at < @before
    AND s.exercise_id IN (SELECT we.exercise_id FROM workout_exercises we WHERE we.workout_id = @workout_id)
GROUP BY s.exercise_id, coalesce(s.weight_kg, 0)
ORDER BY s.exercise_id, weight_kg;
