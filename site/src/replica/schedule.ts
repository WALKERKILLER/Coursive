import type { Replica } from './state.svelte';

export type Kind = 'review' | 'deadline' | 'exam';
export interface Item { id: string; kind: Kind; title: string; course: string; due: Date; time?: string; at?: number }

/** The demo plan, placed relative to the visitor's today so it always reads as upcoming. */
export function plan(r: Replica): Item[] {
  const day = (n: number) => new Date(r.now.getFullYear(), r.now.getMonth(), r.now.getDate() + n);
  const [review, assignment, exam] = r.text.demo.schedule;
  return [
    { id: 's3', kind: 'review', title: review, course: 'cv', due: day(1), at: 627 },
    { id: 's1', kind: 'deadline', title: assignment, course: 'cv', due: day(2), time: '23:59' },
    { id: 's2', kind: 'exam', title: exam, course: 'prob', due: day(5), time: '10:00' },
  ];
}

export const sameDay = (a: Date, b: Date) => a.getFullYear() === b.getFullYear() && a.getMonth() === b.getMonth() && a.getDate() === b.getDate();
export const daysBetween = (a: Date, b: Date) => Math.round((new Date(b.getFullYear(), b.getMonth(), b.getDate()).getTime() - new Date(a.getFullYear(), a.getMonth(), a.getDate()).getTime()) / 864e5);
