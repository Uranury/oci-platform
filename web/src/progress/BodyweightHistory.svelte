<script lang="ts">
  import { api } from "../lib/api";
  import type { BodyweightEntry } from "../lib/types";
  import Button from "../ui/Button.svelte";
  import BodyweightSheet from "./BodyweightSheet.svelte";
  import WeighInList from "./WeighInList.svelte";

  // Every weigh-in, newest first under month headings, a page at a time
  // ("Show older" continues before the last day shown). Tapping a day opens
  // the bodyweight sheet on it, to fix or delete it.

  const PAGE = 30;

  let { say }: { say: (text: string, error?: boolean) => void } = $props();

  let entries = $state<BodyweightEntry[] | null>(null);
  let more = $state(false);
  let loading = $state(false);
  let loadError = $state<string | null>(null);
  let open = $state(false);
  let day = $state("");

  async function page() {
    const last = entries?.[entries.length - 1];
    let q = "/bodyweight?limit=" + (PAGE + 1); // one extra: are there more?
    if (last) q += "&before=" + last.day;
    loading = true;
    loadError = null;
    try {
      const list = await api<BodyweightEntry[]>("GET", q);
      more = list.length > PAGE;
      entries = [...(entries ?? []), ...list.slice(0, PAGE)];
    } catch (e) {
      loadError = e instanceof Error ? e.message : "Couldn't load your weigh-ins";
    } finally {
      loading = false;
    }
  }
  page();

  function edit(d: string) {
    day = d;
    open = true;
  }

  function saved(e: BodyweightEntry) {
    const list = entries ?? [];
    const last = list[list.length - 1];
    // A day older than everything loaded comes with a later page instead.
    if (more && last && e.day < last.day) return;
    entries = [e, ...list.filter((x) => x.day !== e.day)].sort((a, b) => b.day.localeCompare(a.day));
  }
</script>

{#if entries?.length}
  <WeighInList {entries} onpick={edit} />
{:else if entries}
  <p class="state">No weigh-ins yet. Log one from the bodyweight line on Workouts.</p>
{/if}

{#if loadError}
  <p class="state" role="alert">{loadError}</p>
  <div class="center"><Button onclick={page}>Try again</Button></div>
{:else if !entries}
  <p class="state" aria-busy="true">Loading…</p>
{:else if more}
  <div class="center">
    <Button size="sm" disabled={loading} onclick={page}>{loading ? "Loading…" : "Show older"}</Button>
  </div>
{/if}

<BodyweightSheet
  bind:open
  bind:day
  entries={entries ?? []}
  {say}
  onsaved={saved}
  ondeleted={(d) => (entries = entries?.filter((e) => e.day !== d) ?? null)}
/>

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
