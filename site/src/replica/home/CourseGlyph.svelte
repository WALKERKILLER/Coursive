<script lang="ts">
  // CourseGlyph (app/lib/widgets/course_visuals.dart): the course's main shape in its
  // container colour holding its accent shape; hovered, the main shape morphs to its partner.
  import { courseById } from '../courses';
  import { morph, shapeD } from '../shapes';
  let { id, size = 40, t = 0 }: { id: string; size?: number; t?: number } = $props();
  const spec = $derived(courseById(id).art);
  const tone = $derived(['primary', 'tertiary', 'secondary'][spec.tone]);
  const inner = $derived(size * 0.42);
</script>

<svg class="k-{id}" width={size} height={size} viewBox="0 0 {size} {size}" aria-hidden="true">
  <path d={shapeD(morph(spec.main, spec.partner, t), 0, 0, size, size, spec.rot + t * 0.5)} style:fill="var(--k-{tone}-container)" />
  <path d={shapeD(spec.accent, (size - inner) / 2, (size - inner) / 2, inner, inner, spec.accentRot - t * 0.8)} style:fill="var(--k-{tone})" />
</svg>

<style>
  svg { display: block; flex: none; }
</style>
