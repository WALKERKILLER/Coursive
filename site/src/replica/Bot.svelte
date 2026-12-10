<script lang="ts">
  // The assistant's default mascot (app/lib/features/assistant/bot_avatar.dart):
  // a mochi body with cat ears, a recessed face screen and two glowing eyes.
  // Drawn once as SVG; it blinks and its eyes follow [look] (-1…1).
  import { shapeD } from './shapes';
  let { size = 36, look = 0, blink = true }: { size?: number; look?: number; blink?: boolean } = $props();
  const uid = $props.id();
  // In a 100-unit box: the body radius is 35, centred a little low for the ears.
  const r = 35, cx = 50, cy = 54;
  const body = shapeD('mochi', cx - r, cy - r, 2 * r, 2 * r);
  // Face from _faces['mochi']: y -0.04, w 1.4, h 0.88 (body radii).
  const fw = 1.4 * r, fh = 0.88 * r * 0.62, fy = cy - 0.04 * r;
  const ear = (side: number) => {
    const bx = cx + side * 0.5 * r, by = cy - 0.86 * r + 0.16 * r;
    return `M${bx - side * 14} ${by + 6} Q${bx - side * 6} ${by - 22} ${bx + side * 8} ${by - 18} Q${bx + side * 14} ${by - 4} ${bx + side * 12} ${by + 8} Z`;
  };
</script>

<svg width={size} height={size} viewBox="0 0 100 100" class="bot" aria-hidden="true">
  <defs>
    <radialGradient id="b{uid}" cx="32%" cy="22%" r="85%">
      <stop offset="0" style="stop-color:color-mix(in srgb, rgb(var(--fixed-primary-fixed-dim)) 74%, white)" />
      <stop offset=".5" style="stop-color:rgb(var(--fixed-primary-fixed-dim))" />
      <stop offset="1" style="stop-color:color-mix(in srgb, rgb(var(--fixed-primary-fixed-dim)) 90%, black)" />
    </radialGradient>
  </defs>
  <ellipse cx={cx} cy={cy + r * 0.86} rx={r * 0.6} ry="3.5" style="fill:rgb(0 0 0 / .14)" />
  <path d={ear(-1)} style="fill:rgb(var(--fixed-primary-fixed-dim))" />
  <path d={ear(1)} style="fill:rgb(var(--fixed-primary-fixed-dim))" />
  <path d={body} style="fill:url(#b{uid})" />
  <rect x={cx - fw / 2 - 1.8} y={fy - fh / 2 - 1.8} width={fw + 3.6} height={fh + 3.6} rx={fh * 0.42 + 1.8} style="fill:color-mix(in srgb, rgb(var(--fixed-primary-fixed-dim)) 78%, black)" />
  <rect x={cx - fw / 2} y={fy - fh / 2} width={fw} height={fh} rx={fh * 0.42} style="fill:rgb(var(--fixed-on-primary-fixed))" />
  <g class="eyes" class:blink style="--look:{look * 2.2}px">
    {#each [-1, 1] as side}
      <rect x={cx + side * 0.25 * (fw / 1.32) - 3.6} y={fy - 5.2} width="7.2" height="10.4" rx="3.2" style="fill:color-mix(in srgb, rgb(var(--fixed-primary-fixed)) 60%, white)" />
    {/each}
  </g>
</svg>

<style>
  .bot { display: block; overflow: visible; }
  .eyes { transform-box: fill-box; transform-origin: center; translate: var(--look) 0; transition: translate .3s var(--ease-emphasized); }
  .eyes.blink { animation: blink 5.2s infinite; }
  @keyframes blink { 0%, 94%, 100% { scale: 1 1; } 96.5% { scale: 1 .1; } }
  @media (prefers-reduced-motion: reduce) { .eyes.blink { animation: none; } }
</style>
