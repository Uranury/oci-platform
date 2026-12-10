<script lang="ts">
  import { onMount } from "svelte";
  import { cueFinish, setSound, soundOn } from "../lib/sound";
  import type { WorkoutSet } from "../lib/types";
  import Button from "../ui/Button.svelte";

  // The end of the session as the front page of the lifter's own paper: the
  // workout's name as the masthead, a dateline, the box score, then every
  // exercise done, joined by the red route. A normal day is the daily
  // edition and a black DONE stamp lands on the page. A day with an all-time
  // record is an extra edition: each record gets a red OVERLIFT tag stamped
  // on as the route reaches it, and the DONE stamp lands in red.
  // Shown once, right after finishing.
  let {
    title,
    started,
    finished,
    route,
    sets,
    ondone,
  }: {
    title: string;
    started: string;
    finished: string;
    // top: the session's top set on it ("82.5 kg × 8"). record: the record
    // set, when it set one, and gain: by how much it beats the previous best
    // ("+2.5 kg", "+2 reps"). Always there: a first time is never a record,
    // so every record has an earlier best it beat.
    route: { code: string; name: string; top: string; record?: { set: string; gain: string } }[];
    sets: WorkoutSet[];
    ondone: () => void;
  } = $props();

  let dialog: HTMLDialogElement;
  let sound = $state(soundOn());

  // The route draws one stop after another, in at most ~0.45 s however long
  // the session; the stamp lands once it reaches the end.
  const LEAD = 260;
  const step = $derived(Math.min(140, 520 / Math.max(1, route.length)));
  // A record's tag is wiped on over this long, starting as the route reaches
  // its stop; its gain follows once the tag is mostly down. The stamp waits
  // for the last of them.
  const TAG = 600;
  const lastRecord = $derived(route.reduce((last, r, i) => (r.record ? i : last), -1));
  const stampAt = $derived(
    Math.max(LEAD + route.length * step + 260, lastRecord < 0 ? 0 : LEAD + (lastRecord + 0.6) * step + TAG + 420),
  );
  // The stamp's fall takes this long before it hits the paper.
  const FALL = 170;

  const records = $derived(route.filter((r) => r.record).length);

  const start = $derived(new Date(started));
  const end = $derived(new Date(finished));
  const minutes = $derived(Math.max(1, Math.round((end.getTime() - start.getTime()) / 60000)));
  const volume = $derived(
    Math.round(
      sets.reduce(
        (sum, s) => (s.exercise_tracking_type === "weight_reps" ? sum + (s.weight_kg ?? 0) * (s.reps ?? 0) : sum),
        0,
      ),
    ),
  );
  // The box score: what the session was, in the lifter's own figures.
  const score = $derived(
    [
      minutes < 60
        ? { n: String(minutes), unit: "min", label: "Time" }
        : { n: `${Math.floor(minutes / 60)}:${String(minutes % 60).padStart(2, "0")}`, unit: "h", label: "Time" },
      { n: String(sets.length), unit: "", label: sets.length === 1 ? "Set" : "Sets" },
      volume > 0 ? { n: volume.toLocaleString("en-GB").replace(/,/g, " "), unit: "kg", label: "Volume" } : null,
    ].filter((f) => f !== null),
  );

  // The dateline: ISO week and day on the left, when the session started and
  // ended on the right (In / Out). Real facts only.
  function isoWeek(d: Date): number {
    const t = new Date(Date.UTC(d.getFullYear(), d.getMonth(), d.getDate()));
    t.setUTCDate(t.getUTCDate() + 4 - (t.getUTCDay() || 7));
    return Math.ceil(((t.getTime() - Date.UTC(t.getUTCFullYear(), 0, 1)) / 86400000 + 1) / 7);
  }
  const clock = (d: Date) => d.toLocaleTimeString("en-GB", { hour: "2-digit", minute: "2-digit" });
  const weekday = $derived(end.toLocaleDateString("en-GB", { weekday: "short" }));
  const date = $derived(end.toLocaleDateString("en-GB", { day: "numeric", month: "short", year: "numeric" }));

  onMount(() => {
    dialog.showModal();
    // Focus on Back to workouts, as autofocus would, but without scrolling
    // to it: a long session's page opens at its masthead.
    dialog.querySelector<HTMLButtonElement>(".go button")?.focus({ preventScroll: true });
    dialog.scrollTop = 0;
    const still = matchMedia("(prefers-reduced-motion: reduce)").matches;
    const impact = still ? 200 : stampAt + FALL;
    cueFinish(impact);
    const t = setTimeout(() => {
      if (sound && "vibrate" in navigator) navigator.vibrate(records ? [18, 60, 28] : 18);
    }, impact);
    return () => clearTimeout(t);
  });

  function toggleSound() {
    sound = !sound;
    setSound(sound);
  }
</script>

<dialog
  bind:this={dialog}
  aria-labelledby="finish-title"
  aria-describedby="finish-edition"
  onclose={ondone}
  class:extra={records > 0}
  style:--step="{step}ms"
  style:--lead="{LEAD}ms"
  style:--stamp="{stampAt}ms"
  style:--tag="{TAG}ms"
  style:--fall="{FALL}ms"
>
  <!-- The roughened edge of a rubber stamp, for the red tags. -->
  <svg class="defs" aria-hidden="true" focusable="false">
    <filter id="stamp-edge" x="-5%" y="-10%" width="110%" height="120%">
      <feTurbulence type="fractalNoise" baseFrequency="0.9" numOctaves="2" seed="7" />
      <feDisplacementMap in="SourceGraphic" scale="1.6" />
    </filter>
  </svg>

  <div class="page">
    <header class="top">
      <button
        type="button"
        class="sound"
        aria-pressed={sound}
        aria-label="Sounds"
        title={sound ? "Sounds on" : "Sounds off"}
        onclick={toggleSound}
      >
        <svg viewBox="0 0 24 24" aria-hidden="true">
          <path class="body" d="M4 9.5h3.5L12 5.5v13l-4.5-4H4z" />
          {#if sound}
            <path d="M15.5 9a4.2 4.2 0 0 1 0 6M18 6.5a7.6 7.6 0 0 1 0 11" />
          {:else}
            <path d="M16 9.5l5 5M21 9.5l-5 5" />
          {/if}
        </svg>
      </button>
    </header>

    <h2 id="finish-title">{title}</h2>

    <p class="dateline" id="finish-edition">
      <span class="ear">Wk {isoWeek(end)}<br />{weekday}</span>
      <span class="edition">
        {#if records}
          Extra edition<span class="sr-only">: {records === 1 ? "an all-time record" : `${records} all-time records`}</span>
        {:else}
          Daily edition<span class="sr-only">: workout finished</span>
        {/if}
      </span>
      <span class="ear right"><span class="io">In</span> {clock(start)}<br /><span class="io">Out</span> {clock(end)}</span>
    </p>

    <dl class="score">
      {#each score as f (f.label)}
        <div>
          <dt>{f.label}</dt>
          <dd><b>{f.n}</b>{#if f.unit}<small>{f.unit}</small>{/if}</dd>
        </div>
      {/each}
    </dl>

    <ol class="route" class:single={route.length === 1}>
      {#each route as r, i (r.code)}
        <li style:--i={i}>
          <i class="seg" aria-hidden="true"></i>
          <i class="stop" aria-hidden="true"></i>
          <span class="code">{r.code}</span>
          <span class="name">{r.name}</span>
          <i class="leader" aria-hidden="true"></i>
          <span class="topset"><span class="sr-only">Top set: </span>{r.top}</span>
          {#if r.record}
            <p class="meta">
              <span class="tag">Overlift</span>
              <span class="sr-only">All-time best{r.record.set !== r.top ? `: ${r.record.set}` : ""}</span>
              {#if r.record.set !== r.top}<b class="what" aria-hidden="true">{r.record.set}</b>{/if}
              <span class="gain">{r.record.gain} on best</span>
            </p>
          {/if}
        </li>
      {/each}
      <li class="end" style:--i={route.length} aria-hidden="true">
        <i class="bar"></i>
      </li>
    </ol>

    <div class="stamp" aria-hidden="true">
      <b>Done</b>
      <small>{date}</small>
    </div>

    <div class="go">
      <Button variant="ink" size="lg" wide onclick={() => dialog.close()}>Back to workouts</Button>
    </div>
  </div>
</dialog>

<style>
  dialog {
    width: 100%;
    max-width: none;
    height: 100%;
    max-height: none;
    margin: 0;
    padding: 0;
    border: 0;
    background: var(--paper);
    color: var(--ink);
    overscroll-behavior: contain;
  }
  dialog::backdrop {
    background: var(--paper);
  }
  .defs {
    position: absolute;
    width: 0;
    height: 0;
  }
  .page {
    box-sizing: border-box;
    display: flex;
    flex-direction: column;
    max-width: 34rem;
    min-height: 100%;
    margin: 0 auto;
    padding: max(4px, env(safe-area-inset-top)) 12px calc(var(--go-h) + env(safe-area-inset-bottom));
    overflow-x: clip; /* the stamp starts large, partly off the page */
    --tag-tilt: 0deg;
    --go-h: 92px; /* the button strip: 16px + the 56px button + 20px */
    --stamp-tilt: -8deg;
  }

  .top {
    display: flex;
    justify-content: flex-end;
    min-height: 48px;
  }
  .sound {
    display: grid;
    place-items: center;
    width: 44px;
    height: 44px;
    margin-right: -8px;
    border: 0;
    border-radius: var(--r);
    background: none;
    color: var(--ink);
    cursor: pointer;
  }
  .sound svg {
    width: 24px;
    height: 24px;
  }
  .sound path {
    fill: none;
    stroke: currentColor;
    stroke-width: 1.8;
    stroke-linecap: round;
    stroke-linejoin: round;
  }

  /* The masthead: the workout's name across the page, over a double rule,
     the red route rule on top of a thin ink one. */
  h2 {
    margin: 0 0 10px;
    font: 400 clamp(64px, 21vw, 96px) / 0.86 var(--gothic);
    text-transform: uppercase;
    letter-spacing: 0.005em;
    overflow-wrap: anywhere;
    text-wrap: balance;
  }

  /* The dateline under the masthead: ears either side, the edition between. */
  .dateline {
    display: grid;
    /* equal side columns, so the edition sits on the page's centre whatever
       the ears' widths */
    grid-template-columns: 1fr auto 1fr;
    align-items: center;
    margin: 0;
    padding: 10px 0 6px;
    border-top: 3px solid var(--red);
    border-bottom: var(--line);
    /* the thin ink rule under the red one: a masthead's double rule */
    background: linear-gradient(var(--ink), var(--ink)) 0 3px / 100% 1.5px no-repeat;
  }
  .ear {
    font-size: 11px;
    font-weight: 700;
    line-height: 1.25;
    letter-spacing: 0.08em;
    text-transform: uppercase;
    color: var(--ink-2);
    font-variant-numeric: tabular-nums;
  }
  .ear.right {
    text-align: right;
    color: var(--ink);
  }
  /* In / Out: what the two clock times are, quieter than the times. */
  .io {
    color: var(--ink-2);
    font-weight: 400;
  }
  .edition {
    padding: 0 10px;
    text-align: center;
    font: 400 24px / 1 var(--gothic);
    letter-spacing: 0.06em;
    text-transform: uppercase;
  }
  .extra .edition {
    color: var(--red);
  }

  /* The box score: one ruled box, columns split by ink rules. */
  .score {
    display: grid;
    grid-auto-flow: column;
    grid-auto-columns: 1fr;
    margin: 14px 0 22px;
    border: var(--line);
    border-radius: var(--r);
  }
  .score div {
    display: flex;
    flex-direction: column-reverse;
    align-items: center;
    padding: 8px 4px 7px;
  }
  .score div + div {
    border-left: var(--line);
  }
  .score dt {
    font-size: 11px;
    font-weight: 700;
    letter-spacing: 0.1em;
    text-transform: uppercase;
    color: var(--ink-2);
  }
  .score dd {
    margin: 0;
    white-space: nowrap;
  }
  .score b {
    font: 400 44px / 1 var(--gothic);
    letter-spacing: 0.01em;
  }
  .score small {
    margin-left: 3px;
    font-size: 12px;
    font-weight: 700;
    text-transform: uppercase;
    color: var(--ink-2);
  }

  /* Every exercise done, joined by the red route; it ends in a bar. Name and
     count are joined by a hairline leader, like a results column. */
  .route {
    margin: 0;
    padding: 0;
    list-style: none;
  }
  .route li {
    position: relative;
    display: grid;
    grid-template-columns: 22px auto 1fr auto;
    align-items: baseline;
    column-gap: 8px;
    padding-bottom: 14px;
    padding-left: 26px;
  }
  .seg {
    position: absolute;
    left: 8px;
    top: 0;
    width: 2px;
    height: calc(100% + 1px); /* overlaps the next row's: no hairline gap */
    background: var(--red);
    transform-origin: top;
  }
  .route li:first-child .seg {
    top: 11px;
    height: calc(100% - 10px);
  }
  .stop {
    position: absolute;
    left: 3px;
    top: 4.7px; /* level with the top of the name's capitals (26px gothic) */
    width: 12px;
    height: 12px;
    border-radius: 50%;
    background: var(--red);
  }
  /* The exercise's code boxed as on the workout screen, centred on the
     name's capitals (they run 4.7px to 23.8px down the row). */
  .code {
    align-self: start;
    display: grid;
    place-items: center;
    box-sizing: border-box;
    width: 22px;
    height: 22px;
    margin-top: 3.3px;
    border: var(--line);
    border-radius: 3px;
    font: 700 13px / 1 var(--mono);
  }
  .name {
    font: 400 26px / 1.1 var(--gothic);
    text-transform: uppercase;
    overflow-wrap: anywhere;
  }
  .leader {
    align-self: baseline;
    height: 0;
    border-bottom: 1px solid var(--rule);
    transform: translateY(-7px); /* to the middle of the capitals */
  }
  .topset {
    font: 400 26px / 1.1 var(--gothic);
    text-transform: uppercase;
    white-space: nowrap;
  }
  /* Under a record's name: the tag first, then what it beat. */
  .meta {
    grid-column: 2 / -1;
    display: flex;
    align-items: center;
    flex-wrap: wrap;
    gap: 4px 10px;
    margin: 4px 0 0;
  }
  /* A record: a red rubber-stamp tag, level with the type. */
  .tag {
    display: inline-block;
    padding: 3px 9px 2px;
    border-radius: var(--r);
    background: var(--red);
    color: var(--paper);
    font: 400 24px / 1 var(--gothic);
    letter-spacing: 0.05em;
    text-transform: uppercase;
    filter: url(#stamp-edge);
    transform: rotate(var(--tag-tilt));
  }
  .what {
    font: 400 22px / 1 var(--gothic);
    text-transform: uppercase;
  }
  .gain {
    font-size: 12px;
    font-weight: 700;
    letter-spacing: 0.06em;
    text-transform: uppercase;
  }
  .sr-only {
    position: absolute;
    width: 1px;
    height: 1px;
    overflow: hidden;
    clip-path: inset(50%);
    white-space: nowrap;
  }
  /* One exercise: just its stop, no line to join it to anything. */
  .single .seg,
  .single .end {
    display: none;
  }
  .route .end {
    min-height: 0;
    height: 4px;
    padding-bottom: 0;
  }
  .bar {
    position: absolute;
    left: 0;
    top: 0;
    width: 18px;
    height: 4px;
    background: var(--red);
    transform-origin: center;
  }

  /* A normal day: a dated rubber stamp, struck at an angle in the one ink. */
  .stamp {
    align-self: flex-end;
    display: grid;
    justify-items: center;
    margin: 26px 10px 28px 0; /* room for its tilted corners above the button */
    padding: 6px 18px 8px;
    border: 3.5px solid var(--ink);
    border-radius: var(--r);
    outline: 1.5px solid var(--ink);
    outline-offset: 3px;
    transform: rotate(var(--stamp-tilt));
  }
  .stamp b {
    font: 400 72px / 0.9 var(--gothic);
    text-transform: uppercase;
    letter-spacing: 0.04em;
  }
  .stamp small {
    font-size: 12px;
    font-weight: 700;
    letter-spacing: 0.12em;
    text-transform: uppercase;
  }

  /* A record day: the same stamp in red (red is progress). */
  .extra .stamp {
    border-color: var(--red);
    outline-color: var(--red);
    color: var(--red);
  }

  /* Fixed to the foot of the screen, so leaving never takes a scroll after
     a long session. The page reserves its height (--go-h plus the home bar's
     inset) at its end, so scrolling all the way down always brings the
     stamp fully into view above it. */
  .go {
    position: fixed;
    left: 0;
    right: 0;
    bottom: 0;
    z-index: 1;
    box-sizing: border-box;
    height: calc(var(--go-h) + env(safe-area-inset-bottom));
    padding: 16px max(12px, calc((100vw - 34rem) / 2 + 12px)) calc(20px + env(safe-area-inset-bottom));
    background: var(--paper);
  }

  @media (prefers-reduced-motion: no-preference) {
    .page {
      animation: settle 240ms var(--ease) both;
    }
    .seg {
      animation: draw var(--step) linear calc(var(--lead) + var(--i) * var(--step)) both;
    }
    .route li:first-child .seg {
      animation-duration: calc(var(--step) * 0.6);
    }
    .stop {
      animation: dot 200ms var(--ease) calc(var(--lead) + var(--i) * var(--step)) both;
    }
    .bar {
      animation: rule 200ms var(--ease) calc(var(--lead) + var(--i) * var(--step)) both;
    }
    /* Each record's tag is stamped on as the route reaches its stop, and
       its set inked in beside it. */
    /* Inked onto the page left to right, like a stamp rolled on. */
    .tag {
      animation: tag-wipe var(--tag) cubic-bezier(0.33, 0, 0.2, 1) calc(var(--lead) + (var(--i) + 0.6) * var(--step))
        both;
    }
    .what,
    .gain {
      animation: ink-in 420ms var(--ease) calc(var(--lead) + (var(--i) + 0.6) * var(--step) + var(--tag) * 0.7) both;
    }
    /* Raised and tilted off the page, then pressed down hard. */
    .stamp {
      animation:
        stamp var(--fall) cubic-bezier(0.55, 0, 1, 0.45) var(--stamp) both,
        press 260ms var(--ease) calc(var(--stamp) + var(--fall)) forwards;
    }
    .page > :not(.stamp, .go) {
      animation: jolt 220ms var(--ease) calc(var(--stamp) + var(--fall)) both;
    }
    .extra .page > :not(.stamp, .go) {
      animation: jolt-hard 280ms var(--ease) calc(var(--stamp) + var(--fall)) both;
    }
    .go {
      animation: settle 260ms var(--ease) calc(var(--stamp) + var(--fall) + 160ms) both;
    }
  }
  @media (prefers-reduced-motion: reduce) {
    .stamp {
      animation: ink 200ms ease-out both;
    }
  }

  @keyframes settle {
    from {
      opacity: 0;
    }
  }
  @keyframes draw {
    from {
      transform: scaleY(0);
    }
  }
  @keyframes dot {
    from {
      transform: scale(0.2);
      opacity: 0;
    }
  }
  @keyframes rule {
    from {
      transform: scaleX(0);
    }
  }
  @keyframes tag-wipe {
    from {
      clip-path: inset(-4px 100% -4px -4px);
    }
    to {
      clip-path: inset(-4px -4px -4px -4px);
    }
  }
  @keyframes ink-in {
    from {
      clip-path: inset(0 100% 0 0);
    }
    to {
      clip-path: inset(-6px -6px -6px 0);
    }
  }
  @keyframes stamp {
    from {
      opacity: 0;
      transform: translate(-18px, -26px) rotate(calc(var(--stamp-tilt) - 8deg)) scale(1.9);
    }
    to {
      opacity: 1;
      transform: rotate(var(--stamp-tilt)) scale(0.96);
    }
  }
  @keyframes press {
    from {
      transform: rotate(var(--stamp-tilt)) scale(0.96);
    }
    to {
      transform: rotate(var(--stamp-tilt)) scale(1);
    }
  }
  @keyframes jolt {
    30% {
      transform: translateY(3px);
    }
  }
  @keyframes jolt-hard {
    25% {
      transform: translateY(6px);
    }
    55% {
      transform: translateY(-2px);
    }
  }
  @keyframes ink {
    from {
      opacity: 0;
    }
  }
</style>
