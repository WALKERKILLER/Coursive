// Plugin logos from the catalog, written out as files so pages don't inline them.
import type { APIRoute } from 'astro';
import { loadPlugins, type PluginIcon } from '../../data/plugins';

export async function getStaticPaths() {
  const { icons } = await loadPlugins();
  return icons.map((icon) => ({ params: { file: icon.file }, props: { icon } }));
}

export const GET: APIRoute = ({ props }) => {
  const { icon } = props as { icon: PluginIcon };
  return new Response(icon.bytes, { headers: { 'Content-Type': icon.type } });
};
