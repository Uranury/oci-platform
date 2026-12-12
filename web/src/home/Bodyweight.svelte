<script lang="ts">
  import { api } from "../lib/api";
  import { fmtChange } from "../lib/bodyweight";
  import { fmtDaysAgo, fmtWeight, fromYmd, ymd } from "../lib/format";
  import type { BodyweightEntry } from "../lib/types";
  import BodyweightSheet from "../progress/BodyweightSheet.svelte";
  import WeighInList from "../progress/WeighInList.svelte";
  import Button from "../ui/Button.svelte";

  // Home's bodyweight line: the latest weigh-in and its change, and a sheet
  // to log today's (prefilled with the last one, so usually a tap or two on
  // the stepper and Save) or fix one of the last few days. Every weigh-in is
  // under Progress → Bodyweight.

  // How many recent weigh-ins the sheet lists.
  const SHOWN = 7;

  let { say }: { say: (text: string, error?: boolean) => void } = $props();

  let entries = $state<BodyweightEntry[] | null>(null); // newest first; null until loaded
  let more = $state(false); // older ones exist past SHOWN
  let open = $state(false);
  let day = $state("");

  const today = ymd(new Date());
  const latest = $derived(entries?.[0] ?? null);
  const change = $derived(entries ? fmtChange(entries) : null);

  async function load() {
    try {
      const list = await api<BodyweightEntry[]>("GET", "/bodyweight?limit=" + (SHOWN + 1));
      more = list.length > SHOWN;
      entries = list.slice(0, SHOWN);
    } catch {
      entries = null; // the line just stays away; workouts matter more here
    }
  }
  load();

  function show() {
    day = today;
    open = true;
  }

  function saved(e: BodyweightEntry) {
    const merged = [e, ...(entries ?? []).filter((x) => x.day !== e.day)].sort((a, b) => b.day.localeCompare(a.day));
    more ||= merged.length > SHOWN;
    entries = merged.slice(0, SHOWN);
  }

  function deleted(d: string) {
    entries = (entries ?? []).filter((e) => e.day !== d);
    load(); // an older entry may now fit in the list
  }

  const ago = (d: string) => fmtDaysAgo(fromYmd(d).toISOString());
</script>

{#if entries}
  <section class="bw" aria-labelledby="bw-h">
    <div class="what">
      <h2 id="bw-h" class="cap">Bodyweight</h2>
      {#if latest}
        <p class="now">
          <span class="fig">{fmtWeight(latest.weight_kg)}</span><span class="unit">kg</span>
          <span class="sub">{ago(latest.day)}{change ? ` · ${change}` : ""}</span>
        </p>
      {:else}
        <p class="sub none">Not logged yet</p>
      {/if}
    </div>
    <Button size="sm" onclick={show} aria-label={latest?.day === today ? "Update today's bodyweight" : "Log bodyweight"}>
      {latest?.day === today ? "Update" : "Log"}
    </Button>
  </section>

  <BodyweightSheet bind:open bind:day entries={entries} {say} onsaved={saved} ondeleted={deleted}>
    {#snippet list(pick)}
      {#if entries?.length}
        <WeighInList {entries} selected={day} onpick={pick} />
      {/if}
      {#if more}
        <p class="all"><a href="#/progress/bodyweight" onclick={() => (open = false)}>All weigh-ins</a></p>
      {/if}
    {/snippet}
  </BodyweightSheet>
{/if}

<style>
  .bw {
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 12px;
    margin-top: 12px;
    padding: 8px 0;
    border-top: 1.5px solid var(--ink);
    border-bottom: 1.5px solid var(--ink);
  }
  .what {
    min-width: 0;
  }
  h2.cap {
    margin: 0;
  }
  .now {
    display: flex;
    align-items: baseline;
    flex-wrap: wrap;
    gap: 0 6px;
    margin: 2px 0 0;
  }
  .fig {
    font: 400 32px/1 var(--gothic);
  }
  .unit {
    margin-left: -3px;
    font-size: 11px;
    font-weight: 700;
  }
  .sub {
    color: var(--ink-2);
    font-size: 12px;
    text-transform: uppercase;
    letter-spacing: 0.02em;
  }
  .none {
    margin: 4px 0 0;
  }
  .all {
    display: flex;
    justify-content: center;
    margin-top: 10px;
  }
  .all a {
    min-height: 44px;
    display: inline-flex;
    align-items: center;
    padding: 0 4px;
    font-size: 12px;
    font-weight: 700;
    letter-spacing: 0.1em;
    text-transform: uppercase;
    text-decoration: underline;
    text-underline-offset: 4px;
  }
</style>
