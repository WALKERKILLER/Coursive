<script lang="ts">
  // The user avatar (app/lib/widgets/user_avatar.dart): the picture clipped to its frame.
  import { avatar, PROFILE } from './profile';
  import { shapeD } from './shapes';

  let { size = 40 }: { size?: number } = $props();
  const clip = $derived(`path("${shapeD(PROFILE.frame, 0, 0, size, size)}")`);
</script>

<img class="av" src={avatar} alt="" width={size} height={size} style:clip-path={clip} draggable="false" />

<style>
  .av { display: block; flex: none; object-fit: cover; }
</style>
