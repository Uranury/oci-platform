<script module lang="ts">
  export type Stop = "done" | "active" | "todo";
  export type Line = "red" | "plan" | null;
</script>

<script lang="ts">
  // One exercise's piece of the route in the left gutter: its stop and the
  // segments arriving and leaving, spanning its card and the gap below.
  // Drawn by each card, and by the landing slot while a card is dragged.
  let { stop, lineIn, lineOut }: { stop: Stop; lineIn: Line; lineOut: Line } = $props();
</script>

<span class="route" aria-hidden="true">
  {#if lineIn}<i class="seg in {lineIn}"></i>{/if}
  {#if lineOut}<i class="seg out {lineOut}"></i>{/if}
  <i class="stop {stop}"></i>
</span>

<style>
  .route {
    position: absolute;
    left: 0;
    top: 0;
    bottom: -10px;
    width: 18px;
  }
  .seg {
    position: absolute;
    left: 8px;
    width: 2px;
  }
  .seg.in {
    top: 0;
    height: 25px;
  }
  .seg.out {
    top: 25px;
    bottom: 0;
  }
  .seg.red {
    background: var(--red);
  }
  .seg.plan {
    width: 0;
    border-left: 1.5px dashed var(--ink-2);
  }
  .stop {
    position: absolute;
    left: 3px;
    top: 19px;
    width: 12px;
    height: 12px;
    border-radius: 50%;
    box-sizing: border-box;
  }
  .stop.done {
    background: var(--red);
  }
  .stop.active {
    background: var(--paper);
    border: 3px solid var(--red);
  }
  .stop.todo {
    background: var(--paper);
    border: 1.5px solid var(--ink-2);
  }
</style>
