<script lang="ts">
  // The app's generative course cover (CourseArtPainter in app/lib/widgets/course_visuals.dart),
  // drawn as SVG in the course's palette (.k-<id> custom properties).
  import { morph, radii, sqD } from './shapes';
  import { courseById } from './courses';

  let { id, w = 300, h = 150, t = 0, layout }: { id: string; w?: number; h?: number; t?: number; layout?: number } = $props();

  const spec = $derived(courseById(id).art);
  const L = $derived(layout ?? spec.layout);
  const tones = ['primary', 'tertiary', 'secondary'];
  const bg = $derived(`var(--k-${tones[spec.tone]}-container)`);
  const fill = $derived(`var(--k-${tones[spec.tone]})`);
  const alt = $derived(`var(--k-${['tertiary', 'primary', 'primary'][spec.tone]})`);
  const on = $derived(`var(--k-on-${tones[spec.tone]}-container)`);
  const main = $derived(morph(spec.main, spec.partner, t));
  const uid = $props.id();

  // Diagonal hatching across a box, as the painter's _lines.
  function lines(bw: number, bh: number, gap: number) {
    let d = '';
    for (let x = -bh; x < bw; x += gap) d += `M${x.toFixed(1)} ${bh.toFixed(1)}L${(x + bh).toFixed(1)} 0`;
    return d;
  }
</script>

<svg viewBox="0 0 {w} {h}" preserveAspectRatio="xMidYMid slice" class="art k-{id}" aria-hidden="true">
  <rect width={w} height={h} style:fill={bg} />
  {#if L === 0}
    <defs>
      <pattern id="d{uid}" width={h / 14} height={h / 14} patternUnits="userSpaceOnUse" x={w * 0.04} y={h * 0.5}>
        <circle cx="0" cy="0" r={(h / 14) * 0.13} style:fill={on} opacity="0.16" />
      </pattern>
    </defs>
    <rect x={w * 0.04} y={h * 0.5} width={w * 0.36} height={h * 0.46} fill="url(#d{uid})" />
    <path d={sqD(main, w * 0.68, h * 0.56, h * 1.02, spec.rot + t * 0.45)} style:fill={fill} />
    <path d={sqD(spec.accent, w * 0.2, h * 0.3, h * (0.34 + 0.04 * t), spec.accentRot)} style:fill="none" style:stroke={on} stroke-opacity="0.55" stroke-width={Math.max(1.5, h / 70)} />
  {:else if L === 1}
    {#each Array.from({ length: 6 }, (_, i) => h * 0.2 + (i * h) / 9) as r}
      <circle cx={w * 0.42} cy={h * 0.55} {r} style:fill="none" style:stroke={on} stroke-opacity="0.1" stroke-width="1.2" />
    {/each}
    <path d={sqD(main, w * 0.4, h * 0.56, h * 0.86, spec.rot + t * 0.4)} style:fill={fill} />
    <path d={sqD(spec.accent, w * 0.7, h * 0.42, h * 0.62, spec.accentRot - t * 0.6)} style:fill={alt} fill-opacity="0.88" />
  {:else if L === 2}
    <path d={lines(w, h, h / 8)} style:stroke={on} stroke-opacity="0.08" stroke-width="1.2" />
    {#each spec.cluster as [shape, x, y, d, c], i}
      <path
        d={sqD(i === 1 ? main : radii(shape), w * x, h * y, h * d * (i === 1 ? 1 + 0.12 * t : 1), spec.rot * (i + 1))}
        style:fill={[fill, alt, on][c]}
        fill-opacity={c === 2 ? 0.22 : 1}
      />
    {/each}
  {:else}
    <path d={lines(w * 0.55, h * 0.55, h / 10)} style:stroke={on} stroke-opacity="0.1" stroke-width="1.2" />
    <path d={sqD(main, w * 0.86, h * 0.98, h * 1.7, spec.rot + t * 0.3)} style:fill={fill} />
    <path d={sqD(main, w * 0.86, h * 0.98, h * 1.7 * 0.56, spec.rot + t * 0.9)} style:fill={bg} fill-opacity="0.9" />
    <path d={sqD(spec.accent, w * 0.2, h * 0.32, h * 0.26, spec.accentRot)} style:fill={alt} />
  {/if}
</svg>

<style>
  .art { display: block; width: 100%; height: 100%; }
</style>
