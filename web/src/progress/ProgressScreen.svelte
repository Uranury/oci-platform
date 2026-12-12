<script lang="ts">
  import { takeFlash } from "../lib/flash";
  import SideMenu from "../ui/SideMenu.svelte";
  import TabBar from "../ui/TabBar.svelte";
  import Toast, { type ToastMsg } from "../ui/Toast.svelte";
  import BodyweightHistory from "./BodyweightHistory.svelte";
  import WorkoutHistory from "./WorkoutHistory.svelte";

  // The Progress tab: for now the history, every workout and every
  // weigh-in, switched between by address (#/progress, #/progress/bodyweight)
  // so Back and links land on the right one. Analytics joins it later.

  let { view }: { view: "workouts" | "bodyweight" } = $props();

  let toast = $state<ToastMsg | null>(null);
  let toastSeq = 0;
  function say(text: string, error = false) {
    toast = { id: ++toastSeq, text, error };
  }
  const f = takeFlash();
  if (f) say(f);

  const views = [
    { id: "workouts", href: "#/progress", label: "Workouts" },
    { id: "bodyweight", href: "#/progress/bodyweight", label: "Bodyweight" },
  ] as const;
</script>

<div class="screen">
  <header class="top">
    <SideMenu />
  </header>

  <h1>Progress</h1>
  <nav class="views" aria-label="History">
    {#each views as v (v.id)}
      <a href={v.href} aria-current={v.id === view ? "page" : undefined}>{v.label}</a>
    {/each}
  </nav>

  {#if view === "workouts"}
    <WorkoutHistory {say} />
  {:else}
    <BodyweightHistory {say} />
  {/if}
</div>

<TabBar active="progress" />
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
  /* The two views as the system's segment switch (like Exercises' Mine /
     Library), under the screen's red rule; links, since each view has its
     own address. */
  .views {
    display: grid;
    grid-template-columns: 1fr 1fr;
    margin: 0 0 16px;
    padding-top: 12px;
    border-top: 2px solid var(--red);
  }
  .views a {
    display: grid;
    place-items: center;
    min-height: 48px;
    border: var(--line);
    font-size: 13px;
    font-weight: 700;
    letter-spacing: 0.08em;
    text-transform: uppercase;
    text-decoration: none;
    color: var(--ink-2);
  }
  .views a:first-child {
    border-radius: var(--r) 0 0 var(--r);
  }
  .views a + a {
    border-left: 0;
    border-radius: 0 var(--r) var(--r) 0;
  }
  .views a[aria-current="page"] {
    background: var(--paper-hi);
    color: var(--ink);
    text-decoration: underline;
    text-decoration-thickness: 2px;
    text-underline-offset: 6px;
  }
</style>
