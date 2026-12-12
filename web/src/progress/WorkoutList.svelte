<script module lang="ts">
  import type { WorkoutSummary } from "../lib/types";

  // A workout without an end time counts as in progress for this long.
  const IN_PROGRESS_HOURS = 12;

  export function isInProgress(w: WorkoutSummary, now = new Date()): boolean {
    return !w.finished_at && now.getTime() - new Date(w.performed_at).getTime() < IN_PROGRESS_HOURS * 3600_000;
  }

  export const workoutName = (w: { name?: string | null }) => w.name?.trim() || "Workout";
</script>

<script lang="ts">
  import { api } from "../lib/api";
  import { fmtDay, fmtNames, fmtSession } from "../lib/format";
  import Button from "../ui/Button.svelte";
  import Sheet from "../ui/Sheet.svelte";

  // Past workouts as rows (day, name, exercises, duration) that open the
  // workout, each with a delete asked for in a sheet. Home shows the latest
  // few; Progress shows them all under month headings.

  let {
    workouts,
    months = false,
    say,
    ondeleted,
  }: {
    workouts: WorkoutSummary[];
    months?: boolean;
    say: (text: string, error?: boolean) => void;
    ondeleted: (id: string) => void;
  } = $props();

  let deleting = $state<WorkoutSummary | null>(null); // asked before deleting
  let busy = $state(false);

  const now = new Date();
  const monthOf = (iso: string) => new Date(iso).toLocaleDateString("en-GB", { month: "long", year: "numeric" });
  const groups = $derived.by(() => {
    if (!months) return [{ label: "", rows: workouts }];
    const out: { label: string; rows: WorkoutSummary[] }[] = [];
    for (const w of workouts) {
      const label = monthOf(w.performed_at);
      const last = out[out.length - 1];
      if (last?.label === label) last.rows.push(w);
      else out.push({ label, rows: [w] });
    }
    return out;
  });

  async function remove(w: WorkoutSummary) {
    busy = true;
    try {
      await api("DELETE", `/workouts/${w.id}`);
      deleting = null;
      ondeleted(w.id);
      say(`Deleted “${workoutName(w)}”`);
    } catch (e) {
      say(e instanceof Error ? e.message : "Couldn't delete the workout", true);
    } finally {
      busy = false;
    }
  }
</script>

{#each groups as g (g.label)}
  {#if g.label}<h3 class="cap month">{g.label}</h3>{/if}
  <ol class="history" aria-label={g.label || undefined}>
    {#each g.rows as w (w.id)}
      <li>
        <a href="#/workouts/{w.id}">
          <span class="date">
            {new Date(w.performed_at).toLocaleDateString("en-GB", { weekday: "short" })}
            <span>{new Date(w.performed_at).getDate()}</span>
          </span>
          <span class="what">
            <span class="row-name">{workoutName(w)}</span>
            <span class="row-sub">
              {#if w.set_count}
                {fmtNames(w.exercises, 2)} · {w.set_count} {w.set_count === 1 ? "set" : "sets"}
              {:else}
                No sets logged
              {/if}
            </span>
          </span>
          <span class="took">
            {w.finished_at ? fmtSession(w.performed_at, w.finished_at) : isInProgress(w, now) ? "now" : ""}
          </span>
        </a>
        <button
          type="button"
          class="del"
          aria-label="Delete {workoutName(w)}, {fmtDay(w.performed_at)}"
          onclick={() => (deleting = w)}
        >
          <svg viewBox="0 0 20 20" aria-hidden="true">
            <path d="M3.5 5.5h13M8 5.5V3.5h4v2M5.5 5.5l.8 11h7.4l.8-11M8.5 8.5v5.5M11.5 8.5v5.5" />
          </svg>
        </button>
      </li>
    {/each}
  </ol>
{/each}

<Sheet bind:open={() => deleting !== null, (v) => !v && (deleting = null)} title="Delete workout?">
  {#if deleting}
    {@const n = deleting.set_count}
    <p class="ask">
      This deletes “{workoutName(deleting)}” from {fmtDay(deleting.performed_at)}{n
        ? ` and all ${n} of its ${n === 1 ? "set" : "sets"}`
        : ""}. It can't be undone.
    </p>
    <div class="two">
      <Button onclick={() => (deleting = null)}>Keep it</Button>
      <Button variant="ink" disabled={busy} onclick={() => deleting && remove(deleting)}>Delete</Button>
    </div>
  {/if}
</Sheet>

<style>
  h3.month {
    margin: 22px 0 6px;
  }
  h3.month:first-child {
    margin-top: 4px;
  }
  .history {
    margin: 0;
    padding: 0;
    list-style: none;
  }
  .history li {
    display: flex;
    align-items: stretch;
    border-top: 1.5px solid var(--ink);
  }
  .history a {
    flex: 1;
    min-width: 0;
    display: grid;
    grid-template-columns: 48px minmax(0, 1fr) auto;
    gap: 10px;
    align-items: start;
    min-height: 56px;
    padding: 8px 0;
    text-decoration: none;
  }
  .history a:active {
    background: var(--paper-hi);
  }
  .date {
    font-size: 12px;
    font-weight: 700;
    text-transform: uppercase;
    line-height: 1.2;
  }
  .date span {
    display: block;
    font: 400 26px/1 var(--gothic);
  }
  .what {
    display: flex;
    flex-direction: column;
    min-width: 0;
  }
  .row-name {
    font: 400 24px/1 var(--gothic);
    text-transform: uppercase;
    overflow-wrap: anywhere;
  }
  .row-sub {
    margin-top: 3px;
    color: var(--ink-2);
    font-size: 12px;
    text-transform: uppercase;
    letter-spacing: 0.02em;
  }
  .took {
    font-size: 12px;
    font-weight: 700;
    text-transform: uppercase;
    white-space: nowrap;
  }
  .del {
    flex: none;
    display: grid;
    place-items: center;
    width: 44px;
    margin-right: -10px;
    border: 0;
    border-radius: var(--r);
    background: none;
    color: var(--ink-2);
    cursor: pointer;
  }
  .del:active {
    background: var(--paper-hi);
    color: var(--ink);
  }
  .del svg {
    width: 20px;
    height: 20px;
  }
  .del path {
    fill: none;
    stroke: currentColor;
    stroke-width: 1.6;
    stroke-linecap: round;
    stroke-linejoin: round;
  }
  .ask {
    margin: 0 0 16px;
    font-weight: 600;
  }
  .two {
    display: grid;
    grid-template-columns: 1fr 1fr;
    gap: 10px;
  }
</style>
