// Picking a time for "Schedule post" on the website, with the app's limits.
export const MIN_MINUTES = 15;
export const MAX_DAYS = 30;

/** A time as <input type="datetime-local"> wants it: the person's own time zone, to the minute. */
export function toLocalInput(date: Date) {
  const local = new Date(date.getTime() - date.getTimezoneOffset() * 60_000);
  return local.toISOString().slice(0, 16);
}

/** The earliest and latest time that can be picked now. */
export function scheduleLimits() {
  const now = Date.now();
  return { min: toLocalInput(new Date(now + (MIN_MINUTES + 1) * 60_000)), max: toLocalInput(new Date(now + MAX_DAYS * 86_400_000)) };
}

/** What's wrong with a picked time, or null. */
export function scheduleProblem(value: string) {
  const at = new Date(value).getTime();
  if (Number.isNaN(at)) return "Pick a day and time";
  if (at < Date.now() + MIN_MINUTES * 60_000) return `Pick a time at least ${MIN_MINUTES} minutes from now`;
  if (at > Date.now() + MAX_DAYS * 86_400_000) return `Pick a time in the next ${MAX_DAYS} days`;
  return null;
}
