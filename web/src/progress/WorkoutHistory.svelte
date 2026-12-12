<script lang="ts">
  import { api } from "../lib/api";
  import type { WorkoutSummary } from "../lib/types";
  import Button from "../ui/Button.svelte";
  import WorkoutList from "./WorkoutList.svelte";

  // Every workout, newest first under month headings, a page at a time:
  // each "Show older" continues after the last row shown (the API's cursor),
  // so deleting one meanwhile never skips or repeats another.

  const PAGE = 30;

  let { say }: { say: (text: string, error?: boolean) => void } = $props();

  let workouts = $state<WorkoutSummary[] | null>(null);
  let more = $state(false);
  let loading = $state(false);
  let loadError = $state<string | null>(null);

  async function page() {
    const last = workouts?.[workouts.length - 1];
    let q = "/workouts?limit=" + (PAGE + 1); // one extra: are there more?
    if (last) q += `&before_at=${encodeURIComponent(last.performed_at)}&before_id=${last.id}`;
    loading = true;
    loadError = null;
    try {
      const list = await api<WorkoutSummary[]>("GET", q);
      more = list.length > PAGE;
      workouts = [...(workouts ?? []), ...list.slice(0, PAGE)];
    } catch (e) {
      loadError = e instanceof Error ? e.message : "Couldn't load your workouts";
    } finally {
      loading = false;
    }
  }
  page();
</script>

{#if workouts?.length}
  <WorkoutList
    {workouts}
    months
    {say}
    ondeleted={(id) => (workouts = workouts?.filter((w) => w.id !== id) ?? null)}
  />
{:else if workouts}
  <p class="state">No workouts yet. Finished sessions show up here.</p>
{/if}

{#if loadError}
  <p class="state" role="alert">{loadError}</p>
  <div class="center"><Button onclick={page}>Try again</Button></div>
{:else if !workouts}
  <p class="state" aria-busy="true">Loading…</p>
{:else if more}
  <div class="center">
    <Button size="sm" disabled={loading} onclick={page}>{loading ? "Loading…" : "Show older"}</Button>
  </div>
{/if}

<style>
  .state {
    margin: 24px 0 16px;
    font-weight: 600;
  }
  .center {
    display: flex;
    justify-content: center;
    margin-top: 16px;
  }
</style>
