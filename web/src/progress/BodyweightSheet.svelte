<script lang="ts">
  import { untrack, type Snippet } from "svelte";
  import { api } from "../lib/api";
  import { BW_FIELD, BW_MAX, suspiciousWeight } from "../lib/bodyweight";
  import { fmtDay, fmtWeight, ymd } from "../lib/format";
  import type { BodyweightEntry } from "../lib/types";
  import Button from "../ui/Button.svelte";
  import Field from "../ui/Field.svelte";
  import Sheet from "../ui/Sheet.svelte";
  import Stepper from "../ui/Stepper.svelte";

  // Log or fix one day's weigh-in: weight and day, Save, and Delete when the
  // day already has one. Opened from Home's bodyweight line (on today) and
  // from Progress's list (on the tapped day). `entries` are the weigh-ins the
  // opener knows, newest first: they prefill the form and feed the typo
  // warning. `list` renders under the form, with a way to pick a day.

  let {
    open = $bindable(false),
    day = $bindable(""),
    entries,
    say,
    onsaved,
    ondeleted,
    list,
  }: {
    open?: boolean;
    day?: string;
    entries: BodyweightEntry[];
    say: (text: string, error?: boolean) => void;
    onsaved: (e: BodyweightEntry) => void;
    ondeleted: (day: string) => void;
    list?: Snippet<[(day: string) => void]>;
  } = $props();

  let kg = $state<number | null>(null);
  let warning = $state<string | null>(null);
  let problem = $state<string | null>(null);
  let busy = $state(false);
  let form = $state<HTMLFormElement>();

  const today = ymd(new Date());
  const existing = $derived(entries.find((e) => e.day === day) ?? null);

  function pick(d: string) {
    day = d;
    kg = entries.find((e) => e.day === d)?.weight_kg ?? entries[0]?.weight_kg ?? null;
    warning = problem = null;
  }

  // Each opening fills the form for the day it was opened on.
  $effect(() => {
    if (open) untrack(() => pick(day || today));
  });

  // Picking a day further down the list scrolls the sheet back to its top,
  // where the form now holds that day.
  function pickFromList(d: string) {
    pick(d);
    let el = form?.parentElement ?? null;
    while (el && el.scrollHeight <= el.clientHeight) el = el.parentElement;
    const reduce = matchMedia("(prefers-reduced-motion: reduce)").matches;
    el?.scrollTo({ top: 0, behavior: reduce ? "auto" : "smooth" });
  }

  async function save(force = false) {
    problem = null;
    if (kg == null || !Number.isFinite(kg) || kg < BW_FIELD.min || kg > BW_MAX) {
      problem = `Enter a weight between ${BW_FIELD.min} and ${BW_MAX} kg.`;
      return;
    }
    if (!day || day > today) {
      problem = "Pick a day up to today.";
      return;
    }
    const value = Math.round(kg * 100) / 100;
    if (!force) {
      warning = suspiciousWeight(value, day, entries);
      if (warning) return;
    }
    warning = null;
    busy = true;
    try {
      const saved = await api<BodyweightEntry>("PUT", `/bodyweight/${day}`, { weight_kg: value });
      onsaved(saved);
      open = false;
      say(`Logged ${fmtWeight(saved.weight_kg)} kg${saved.day === today ? "" : " for " + fmtDay(saved.day + "T00:00")}`);
    } catch (e) {
      problem = e instanceof Error ? e.message : "Couldn't save your weight";
    } finally {
      busy = false;
    }
  }

  async function remove() {
    if (!existing) return;
    const gone = existing;
    busy = true;
    try {
      await api("DELETE", `/bodyweight/${gone.day}`);
      ondeleted(gone.day);
      open = false;
      say(`Deleted the weigh-in for ${fmtDay(gone.day + "T00:00")}`);
    } catch (e) {
      problem = e instanceof Error ? e.message : "Couldn't delete it";
    } finally {
      busy = false;
    }
  }
</script>

<Sheet bind:open title="Bodyweight">
  <form
    bind:this={form}
    onsubmit={(e) => {
      e.preventDefault();
      save();
    }}
  >
    <div class="two">
      <Stepper field={BW_FIELD} bind:value={kg} disabled={busy} />
      <Field label="Day">
        <input type="date" max={today} bind:value={day} oninput={() => pick(day)} disabled={busy} />
      </Field>
    </div>

    {#if warning}
      <p class="warn" role="alert">{warning}</p>
    {/if}
    {#if problem}
      <p class="warn" role="alert">{problem}</p>
    {/if}

    {#if warning}
      <div class="two">
        <Button onclick={() => (warning = null)}>Fix it</Button>
        <Button variant="ink" disabled={busy} onclick={() => save(true)}>Save anyway</Button>
      </div>
    {:else}
      <Button type="submit" variant="ink" size="lg" wide disabled={busy}>
        {busy ? "Saving…" : `${existing ? "Update" : "Save"}${kg != null && Number.isFinite(kg) ? ` ${fmtWeight(kg)} kg` : ""}`}
      </Button>
    {/if}
  </form>

  {#if existing}
    <div class="del">
      <Button variant="danger" disabled={busy} onclick={remove}>
        Delete {existing.day === today ? "today's" : fmtDay(existing.day + "T00:00") + "'s"} weigh-in
      </Button>
    </div>
  {/if}

  {@render list?.(pickFromList)}
</Sheet>

<style>
  form {
    display: grid;
    gap: 12px;
  }
  .two {
    display: grid;
    grid-template-columns: 1fr 1fr;
    gap: 10px;
    align-items: end;
  }
  .two :global(input[type="date"]) {
    min-height: 66px;
  }
  .warn {
    margin: 0;
    font-weight: 700;
  }
  .del {
    display: flex;
    justify-content: center;
    margin-top: 12px;
  }
</style>
