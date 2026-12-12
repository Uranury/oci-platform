<script lang="ts">
  let { active }: { active: "workouts" | "progress" | "templates" | "exercises" } = $props();

  // Each tab: a drawn icon over its label. Icons are paths in the house
  // stroke (1.6, round caps and joins, no fill), like the delete icon.
  const tabs = [
    {
      id: "workouts",
      href: "#/",
      label: "Workouts",
      // A loaded barbell.
      d: "M1.2 12h2.6M9.1 12h5.8M20.2 12h2.6M3.8 7.6h2.5v8.8H3.8zM6.3 4.4h2.8v15.2H6.3zM14.9 4.4h2.8v15.2h-2.8zM17.7 7.6h2.5v8.8h-2.5z",
    },
    {
      id: "progress",
      href: "#/progress",
      label: "Progress",
      // A line rising across a ruled corner.
      d: "M4 3.5v16.5h16.5M7.5 15.5l3.8-4.3 3 2.6 5.2-6.3",
    },
    {
      id: "templates",
      href: "#/templates",
      label: "Templates",
      // A clipboard with a short plan on it.
      d: "M6.5 4.8H5.2v16h13.6v-16h-1.3M9 3.5h6v2.6H9zM8.5 10.5h7M8.5 14h7M8.5 17.5h4",
    },
    {
      id: "exercises",
      href: "#/exercises",
      label: "Exercises",
      // An open book: the exercise library.
      d: "M12 6.6C9.8 5 6.8 4.6 3.5 5.2v13.4c3.3-.6 6.3-.2 8.5 1.4 2.2-1.6 5.2-2 8.5-1.4V5.2C17.2 4.6 14.2 5 12 6.6zM12 6.6V20",
    },
  ] as const;
</script>

<nav aria-label="Main">
  {#each tabs as t (t.id)}
    <a href={t.href} aria-current={t.id === active ? "page" : undefined}>
      <svg viewBox="0 0 24 24" aria-hidden="true"><path d={t.d} /></svg>
      <span>{t.label}</span>
    </a>
  {/each}
</nav>

<style>
  nav {
    position: fixed;
    left: 0;
    right: 0;
    bottom: 0;
    z-index: 20;
    display: grid;
    grid-template-columns: repeat(4, minmax(0, 8.5rem));
    justify-content: center;
    background: var(--paper);
    border-top: 2px solid var(--ink);
    padding-bottom: env(safe-area-inset-bottom);
  }
  a {
    display: flex;
    flex-direction: column;
    align-items: center;
    justify-content: center;
    gap: 3px;
    height: 62px;
    font-size: 10.5px;
    font-weight: 700;
    letter-spacing: 0.05em;
    text-transform: uppercase;
    text-decoration: none;
    color: var(--ink-2);
  }
  svg {
    width: 24px;
    height: 24px;
  }
  path {
    fill: none;
    stroke: currentColor;
    stroke-width: 1.6;
    stroke-linecap: round;
    stroke-linejoin: round;
  }
  a[aria-current="page"] {
    color: var(--ink);
  }
  a[aria-current="page"] span {
    text-decoration: underline;
    text-decoration-thickness: 2px;
    text-underline-offset: 4px;
  }
  a[aria-current="page"] path {
    stroke-width: 2;
  }
</style>
