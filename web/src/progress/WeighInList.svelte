<script lang="ts">
  import { fmtDay, fmtWeight, fromYmd, ymd } from "../lib/format";
  import type { BodyweightEntry } from "../lib/types";

  // Weigh-ins under month headings, newest first; tapping a day picks it
  // (the sheet fills its form with it; Progress opens the sheet on it).

  let {
    entries,
    selected = "",
    onpick,
  }: {
    entries: BodyweightEntry[];
    selected?: string;
    onpick: (day: string) => void;
  } = $props();

  const today = ymd(new Date());
  const months = $derived.by(() => {
    const out: { label: string; days: BodyweightEntry[] }[] = [];
    for (const e of entries) {
      const label = fromYmd(e.day).toLocaleDateString("en-GB", { month: "long", year: "numeric" });
      const last = out[out.length - 1];
      if (last?.label === label) last.days.push(e);
      else out.push({ label, days: [e] });
    }
    return out;
  });
</script>

{#each months as m (m.label)}
  <section class="month" aria-label={m.label}>
    <h3 class="cap">{m.label}</h3>
    <ol>
      {#each m.days as e (e.day)}
        <li>
          <button
            type="button"
            class:on={e.day === selected}
            aria-pressed={selected ? e.day === selected : undefined}
            onclick={() => onpick(e.day)}
          >
            <span>{e.day === today ? "Today" : fmtDay(e.day + "T00:00")}</span>
            <b>{fmtWeight(e.weight_kg)} kg</b>
          </button>
        </li>
      {/each}
    </ol>
  </section>
{/each}

<style>
  h3.cap {
    margin: 18px 0 4px;
  }
  .month:first-child h3.cap {
    margin-top: 4px;
  }
  ol {
    margin: 0;
    padding: 0;
    list-style: none;
  }
  li {
    border-top: 1.5px solid var(--rule);
  }
  button {
    display: flex;
    justify-content: space-between;
    align-items: center;
    width: 100%;
    min-height: 44px;
    padding: 0 4px;
    border: 0;
    border-radius: var(--r);
    background: none;
    font-size: 13px;
    text-transform: uppercase;
    letter-spacing: 0.02em;
    color: var(--ink-2);
    cursor: pointer;
  }
  button b {
    color: var(--ink);
    font: 400 22px/1 var(--gothic);
    letter-spacing: 0.01em;
  }
  button:active,
  button.on {
    background: var(--paper-hi);
    color: var(--ink);
  }
</style>
