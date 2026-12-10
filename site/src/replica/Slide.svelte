<script lang="ts">
  // The lecture "video": four slides drawn in SVG, so the demo carries no media.
  let { index, title, note }: { index: number; title: string; note: string } = $props();
  // Gradient histograms for the 4 × 4 SIFT cells: 8 directions, fixed pseudo-random lengths.
  const cells = Array.from({ length: 16 }, (_, c) => Array.from({ length: 8 }, (_, k) => 4 + ((c * 7 + k * 13 + c * k) % 9) * 1.6));
  const corners = [[262, 128], [398, 128], [262, 236], [398, 236], [330, 182]];
</script>

<svg viewBox="0 0 640 360" class="slide" role="img" aria-label={title}>
  <rect width="640" height="360" fill="#fbfbfd" />
  <rect x="0" y="0" width="640" height="6" fill="#c8d6ef" />
  <text x="40" y="56" class="t">{title}</text>
  {#if index === 0}
    <g>
      <rect x="250" y="116" width="160" height="132" rx="6" fill="#e9edf6" />
      {#each Array.from({ length: 4 }, (_, i) => i) as i}
        {#each Array.from({ length: 4 }, (_, j) => j) as j}
          {#if (i + j) % 2 === 0}<rect x={250 + i * 40} y={116 + j * 33} width="40" height="33" fill="#5a6b8c" />{/if}
        {/each}
      {/each}
      {#each corners as [x, y]}<circle cx={x} cy={y} r="9" fill="none" stroke="#d4573d" stroke-width="3" />{/each}
    </g>
  {:else if index === 1}
    <g transform="translate(232 92)">
      {#each cells as bins, c}
        {@const cx = (c % 4) * 44 + 22}
        {@const cy = Math.floor(c / 4) * 44 + 22}
        <rect x={cx - 22} y={cy - 22} width="44" height="44" fill="none" stroke="#c4cad6" />
        {#each bins as len, k}
          {@const a = (k * Math.PI) / 4}
          <line x1={cx} y1={cy} x2={cx + Math.cos(a) * len} y2={cy + Math.sin(a) * len} stroke="#3f6cb4" stroke-width="2" stroke-linecap="round" />
        {/each}
      {/each}
    </g>
    <text x="440" y="190" class="n">→ 128</text>
  {:else if index === 2}
    <g transform="translate(320 186)">
      <g transform="rotate(-24)">
        <rect x="-70" y="-70" width="140" height="140" rx="6" fill="#e9edf6" stroke="#9aa7bf" />
        <path d="M-50 20 L0 -30 L50 20" fill="none" stroke="#5a6b8c" stroke-width="10" stroke-linejoin="round" />
        <line x1="0" y1="0" x2="0" y2="-96" stroke="#d4573d" stroke-width="5" stroke-linecap="round" />
        <path d="M-10 -84 L0 -102 L10 -84 Z" fill="#d4573d" />
      </g>
      <path d="M96 -60 A110 110 0 0 1 112 10" fill="none" stroke="#9aa7bf" stroke-width="3" stroke-dasharray="6 6" />
    </g>
  {:else}
    <g>
      {#each ['✓', '✓', '✓'] as mark, i}
        <text x="64" y={130 + i * 52} class="m">{mark}</text>
        <rect x="100" y={112 + i * 52} width={360 - i * 70} height="14" rx="7" fill="#d9e1f0" />
      {/each}
    </g>
  {/if}
  <text x="40" y="86" class="s">{note}</text>
</svg>

<style>
  .slide { display: block; width: 100%; height: auto; border-radius: 4px; }
  .t { font: 600 26px var(--font-sans); fill: #1b2436; }
  .s { font: 400 15px var(--font-sans); fill: #5b6475; }
  .n { font: 600 22px var(--font-sans); fill: #3f6cb4; }
  .m { font: 600 24px var(--font-sans); fill: #3f8a5a; }
</style>
