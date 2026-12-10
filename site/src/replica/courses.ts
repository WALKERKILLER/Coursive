import type { Shape } from './shapes';

// Each demo course's cover recipe, dumped from the app's CourseArtSpec.of(id)
// (app/lib/widgets/course_visuals.dart) so the covers match the app's exactly.
// The seed is the hue the app derives from the Chinese title.
export interface ArtSpec {
  seed: string; main: Shape; partner: Shape; accent: Shape; layout: number; tone: number; rot: number; accentRot: number;
  cluster: [Shape, number, number, number, number][];
}

export interface DemoCourse { id: string; lectures: number; progress: number; pinned?: boolean; local: number; art: ArtSpec }

const spec = (s: Omit<ArtSpec, 'cluster'> & { cluster: (string | number)[][] }) => s as ArtSpec;

export const COURSES: DemoCourse[] = [
  { id: 'cv', lectures: 17, progress: 0.42, pinned: true, local: 6, art: spec({ seed: '#a63f5c', main: 'cookie12', partner: 'softBurst', accent: 'pill', layout: 3, tone: 2, rot: 0.244, accentRot: 1.499, cluster: [['cookie9', 0.099, 0.3, 0.362, 0], ['triangle', 0.32, 0.623, 0.457, 2], ['oval', 0.522, 0.34, 0.478, 0], ['heart', 0.676, 0.649, 0.32, 1], ['cookie7', 0.906, 0.363, 0.428, 2]] }) },
  { id: 'fluid', lectures: 17, progress: 0.58, local: 3, art: spec({ seed: '#3f74a6', main: 'sunny', partner: 'verySunny', accent: 'cookie4', layout: 2, tone: 2, rot: 2.9, accentRot: 1.525, cluster: [['cookie4', 0.104, 0.325, 0.412, 0], ['clover8', 0.333, 0.661, 0.518, 2], ['triangle', 0.476, 0.269, 0.402, 2], ['diamond', 0.706, 0.675, 0.325, 0], ['squircle', 0.897, 0.266, 0.489, 1]] }) },
  { id: 'arch', lectures: 16, progress: 0.35, local: 0, art: spec({ seed: '#3fa64b', main: 'softBurst', partner: 'clover8', accent: 'circle', layout: 2, tone: 0, rot: 1.044, accentRot: 1.732, cluster: [['cookie7', 0.136, 0.287, 0.413, 0], ['triangle', 0.288, 0.669, 0.511, 1], ['clover8', 0.475, 0.277, 0.505, 0], ['pill', 0.665, 0.684, 0.519, 0], ['squircle', 0.903, 0.275, 0.313, 2]] }) },
  { id: 'aiphys', lectures: 16, progress: 0.21, local: 0, art: spec({ seed: '#3fa641', main: 'pentagon', partner: 'softBurst', accent: 'cookie4', layout: 0, tone: 2, rot: 2.756, accentRot: 3.038, cluster: [['puffy', 0.095, 0.332, 0.452, 2], ['squircle', 0.322, 0.71, 0.493, 0], ['oval', 0.512, 0.334, 0.309, 1], ['clover8', 0.674, 0.639, 0.472, 0], ['triangle', 0.866, 0.336, 0.436, 0]] }) },
  { id: 'prob', lectures: 23, progress: 0.76, local: 2, art: spec({ seed: '#a63f67', main: 'cookie7', partner: 'flower', accent: 'diamond', layout: 0, tone: 0, rot: 1.609, accentRot: 1.241, cluster: [['cookie7', 0.094, 0.283, 0.511, 2], ['cookie12', 0.29, 0.645, 0.302, 1], ['flower', 0.521, 0.24, 0.415, 2], ['triangle', 0.672, 0.676, 0.403, 0], ['puffy', 0.86, 0.254, 0.419, 0]] }) },
  { id: 'rs', lectures: 17, progress: 0.12, local: 0, art: spec({ seed: '#8e3fa6', main: 'squircle', partner: 'circle', accent: 'diamond', layout: 1, tone: 1, rot: 0.044, accentRot: 0.733, cluster: [['softBurst', 0.095, 0.239, 0.321, 0], ['clover4', 0.333, 0.695, 0.448, 1], ['circle', 0.473, 0.257, 0.301, 2], ['oval', 0.707, 0.693, 0.329, 0], ['cookie6', 0.859, 0.33, 0.49, 1]] }) },
  { id: 'audio', lectures: 12, progress: 0.66, local: 0, art: spec({ seed: '#a64f3f', main: 'clover8', partner: 'puffy', accent: 'diamond', layout: 0, tone: 2, rot: 2.295, accentRot: 0.952, cluster: [['sunny', 0.127, 0.305, 0.388, 2], ['pill', 0.308, 0.7, 0.418, 1], ['circle', 0.53, 0.334, 0.355, 0], ['verySunny', 0.697, 0.644, 0.464, 2], ['puffy', 0.903, 0.27, 0.424, 0]] }) },
  { id: 'lab', lectures: 24, progress: 0.08, local: 0, art: spec({ seed: '#3fa649', main: 'cookie12', partner: 'flower', accent: 'diamond', layout: 1, tone: 0, rot: 1.232, accentRot: 2.576, cluster: [['heart', 0.1, 0.342, 0.318, 2], ['diamond', 0.325, 0.73, 0.434, 2], ['gem', 0.508, 0.263, 0.348, 2], ['squircle', 0.688, 0.622, 0.398, 1], ['pill', 0.865, 0.32, 0.425, 2]] }) },
];

export const courseById = (id: string) => COURSES.find((c) => c.id === id)!;
// A canvas outside any course takes a palette from its title's hue (_canvasScheme in canvas_start.dart).
export const courseSeeds = { ...Object.fromEntries(COURSES.map((c) => [c.id, c.art.seed])), free: '#ac7339' };
