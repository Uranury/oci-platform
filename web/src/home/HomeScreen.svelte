<script lang="ts">
  import SideMenu from "../ui/SideMenu.svelte";
  import Bodyweight from "./Bodyweight.svelte";
  import { isInProgress, workoutName as name } from "../progress/WorkoutList.svelte";
  import { onMount } from "svelte";
  import { api } from "../lib/api";
  import { takeFlash } from "../lib/flash";
  import { fmtClock, fmtDay, fmtDaysAgo, fmtNames } from "../lib/format";
  import type { Template, TemplateSummary, Workout, WorkoutSummary } from "../lib/types";
  import BiroRing from "../ui/BiroRing.svelte";
  import Button from "../ui/Button.svelte";
  import TabBar from "../ui/TabBar.svelte";
  import Tally from "../ui/Tally.svelte";
  import Toast, { type ToastMsg } from "../ui/Toast.svelte";

  // How many templates the start sheet lists before linking to the rest.
  const SHOWN_TEMPLATES = 3;
  // The latest workouts Home loads (it lists none; the history is under
  // Progress): enough for the in-progress one and this week's count
  // (nobody trains 20 times a week).
  const RECENT = 20;

  let workouts = $state<WorkoutSummary[] | null>(null);
  let templates = $state<TemplateSummary[]>([]);
  let due = $state<Template | null>(null); // the first template, with its exercises
  let loadError = $state<string | null>(null);
  let starting = $state<string | null>(null); // what's being started: a template id or "empty"
  let toast = $state<ToastMsg | null>(null);
  let toastSeq = 0;

  function say(text: string, error = false) {
    toast = { id: ++toastSeq, text, error };
  }

  async function load() {
    loadError = null;
    try {
      const [w, t] = await Promise.all([
        api<WorkoutSummary[]>("GET", "/workouts?limit=" + RECENT),
        api<TemplateSummary[]>("GET", "/templates"),
      ]);
      workouts = w;
      templates = t;
      // The exercise line under the due template; the screen works without it.
      if (t[0]) due = await api<Template>("GET", `/templates/${t[0].id}`).catch(() => null);
    } catch (e) {
      loadError = e instanceof Error ? e.message : "Couldn't load your workouts";
    }
  }

  onMount(() => {
    const f = takeFlash();
    if (f) say(f);
    load();
  });

  const now = new Date();
  const inProgress = $derived(workouts?.find((w) => isInProgress(w, now)) ?? null);
  const lead = $derived(templates[0] ?? null);
  // The rows under the lead: the next templates, never the one already in
  // progress (Resume covers it), at most SHOWN_TEMPLATES - 1 of them.
  const others = $derived(
    inProgress ? templates.filter((t) => t.id !== inProgress.template_id) : templates.slice(1),
  );
  const rows = $derived(others.slice(0, SHOWN_TEMPLATES - 1));
  const hidden = $derived(others.length - rows.length);

  // Sessions since Monday.
  const thisWeek = $derived.by(() => {
    const monday = new Date(now.getFullYear(), now.getMonth(), now.getDate() - ((now.getDay() + 6) % 7));
    return (workouts ?? []).filter((w) => new Date(w.performed_at) >= monday && w.set_count > 0).length;
  });

  async function start(templateId: string | null) {
    starting = templateId ?? "empty";
    try {
      const w = templateId
        ? await api<Workout>("POST", `/templates/${templateId}/start`)
        : await api<Workout>("POST", "/workouts", {});
      location.hash = `#/workouts/${w.id}`;
    } catch (e) {
      say(e instanceof Error ? e.message : "Couldn't start the workout", true);
      starting = null;
    }
  }

</script>

<div class="screen">
  <header class="top">
    <SideMenu />
  </header>

  <h1>Workouts</h1>
  <p class="meta">
    {#if thisWeek}
      <span class="week">
        <Tally count={thisWeek} label="{thisWeek} {thisWeek === 1 ? 'session' : 'sessions'}" />
        this week
      </span>
    {:else}
      <span>No sessions this week</span>
    {/if}
    <b>{fmtDay(now.toISOString())}</b>
  </p>

  {#if loadError}
    <p class="state" role="alert">{loadError}</p>
    <Button onclick={load}>Try again</Button>
  {:else if !workouts}
    <p class="state" aria-busy="true">Loading…</p>
  {:else}
    <section class="sheet" aria-labelledby="start-h">
      <!-- Named for screen readers; visually the ringed name and the button say it. -->
      <h2 id="start-h" class="sr-only">{inProgress ? "Workout in progress" : "Start a workout"}</h2>

      {#if inProgress}
        <div class="lead">
          <span class="ringed"><span class="big">{name(inProgress)}</span><BiroRing /></span>
          <p class="sub">
            In progress · started {fmtClock(inProgress.performed_at)} ·
            <b>{inProgress.set_count} {inProgress.set_count === 1 ? "set" : "sets"}</b>
          </p>
        </div>
        <Button href="#/workouts/{inProgress.id}" variant="ink" size="lg" wide>Resume {name(inProgress)}</Button>
      {:else if lead}
        <div class="lead">
          <span class="ringed"><span class="big">{lead.name}</span><BiroRing /></span>
          <p class="sub">
            {lead.last_used_at ? `Last done ${fmtDaysAgo(lead.last_used_at)}` : "Never done"}
            {#if due?.id === lead.id && due.exercises.length}
              · <b>{fmtNames(due.exercises.map((e) => e.exercise_name))}</b>
            {:else}
              · {lead.exercise_count} {lead.exercise_count === 1 ? "exercise" : "exercises"}
            {/if}
          </p>
        </div>
        <Button variant="ink" size="lg" wide disabled={starting !== null} onclick={() => start(lead.id)}>
          {starting === lead.id ? "Starting…" : `Start ${lead.name}`}
        </Button>
      {:else}
        <p class="sub none">No templates yet. Start an empty workout, or plan one you can repeat.</p>
        <Button variant="ink" size="lg" wide disabled={starting !== null} onclick={() => start(null)}>
          {starting === "empty" ? "Starting…" : "Start empty workout"}
        </Button>
        <a class="link center" href="#/templates/new">Create a template</a>
      {/if}

      {#if rows.length}
        <ul class="rows">
          {#each rows as t (t.id)}
            <li>
              <div>
                <span class="row-name">{t.name}</span>
                <span class="row-sub">
                  {t.last_used_at ? fmtDaysAgo(t.last_used_at) : "never done"} · {t.exercise_count}
                  {t.exercise_count === 1 ? "exercise" : "exercises"}
                </span>
              </div>
              <Button size="sm" disabled={starting !== null} onclick={() => start(t.id)}>
                {starting === t.id ? "…" : "Start"}
              </Button>
            </li>
          {/each}
        </ul>
      {/if}

      {#if templates.length}
        <div class="links">
          <button type="button" class="link" disabled={starting !== null} onclick={() => start(null)}>
            {starting === "empty" ? "Starting…" : "Empty workout"}
          </button>
          {#if hidden}<a class="link" href="#/templates">All templates ({templates.length})</a>{/if}
        </div>
      {/if}
    </section>

    <Bodyweight {say} />
  {/if}
</div>

<TabBar active="workouts" />
<Toast bind:toast />


<style>
  .screen {
    max-width: 34rem;
    margin: 0 auto;
    padding: 0 12px calc(90px + env(safe-area-inset-bottom));
  }
  .top {
    display: flex;
    align-items: center;
    justify-content: space-between;
    min-height: 56px;
    padding-top: max(8px, env(safe-area-inset-top));
  }
  h1 {
    margin: 2px 0 8px;
    font: 400 clamp(52px, 15vw, 72px) / 0.92 var(--gothic);
    text-transform: uppercase;
  }
  .meta {
    display: flex;
    justify-content: space-between;
    gap: 12px;
    margin: 0 0 14px;
    padding-top: 8px;
    border-top: 2px solid var(--red);
    color: var(--ink-2);
    font-size: 13px;
    letter-spacing: 0.02em;
    text-transform: uppercase;
  }
  .meta b {
    color: var(--ink);
  }
  .week {
    display: flex;
    align-items: center;
    gap: 8px;
  }
  .state {
    margin: 24px 0 16px;
    font-weight: 600;
  }

  .sheet {
    padding: 12px;
    border: 2.5px solid var(--ink);
    border-radius: var(--r);
    background: var(--paper-hi);
  }
  .sr-only {
    position: absolute;
    width: 1px;
    height: 1px;
    overflow: hidden;
    clip-path: inset(50%);
    white-space: nowrap;
  }
  .lead {
    margin: 0 0 12px;
  }
  /* Room inside the biro loop so it circles the name instead of crossing
     it; the loop's tail starts inside its left edge, so more on the left. */
  .ringed {
    position: relative;
    display: inline-block;
    padding: 4px 16px 2px 20px;
    margin-left: -6px;
  }
  .big {
    font: 400 42px/0.95 var(--gothic);
    text-transform: uppercase;
    overflow-wrap: anywhere;
  }
  .sub {
    margin: 6px 0 0;
    color: var(--ink-2);
    font-size: 13px;
    text-transform: uppercase;
    letter-spacing: 0.02em;
  }
  .sub b {
    color: var(--ink);
  }
  .none {
    margin: 10px 0 12px;
    text-transform: none;
    font-size: 14px;
  }
  .rows {
    margin: 12px 0 0;
    padding: 0;
    list-style: none;
  }
  .rows li {
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 12px;
    padding: 8px 0;
    border-top: 1.5px solid var(--rule);
  }
  .rows li > div {
    display: flex;
    flex-direction: column;
    min-width: 0;
  }
  .row-name {
    font: 400 28px/1 var(--gothic);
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
  .links {
    display: flex;
    justify-content: center;
    gap: 24px;
    margin-top: 8px;
  }
  .link {
    min-height: 44px;
    display: inline-flex;
    align-items: center;
    padding: 0 4px;
    border: 0;
    background: none;
    font-size: 12px;
    font-weight: 700;
    letter-spacing: 0.1em;
    text-transform: uppercase;
    text-decoration: underline;
    text-underline-offset: 4px;
    cursor: pointer;
  }
  .link:disabled {
    opacity: 0.55;
  }
  .center {
    display: flex;
    justify-content: center;
    margin-top: 6px;
  }
</style>
