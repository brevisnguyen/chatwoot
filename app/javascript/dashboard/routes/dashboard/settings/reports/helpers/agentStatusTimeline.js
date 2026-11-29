import {
  addDays,
  format,
  fromUnixTime,
  getUnixTime,
  startOfDay,
} from 'date-fns';

const SECONDS_PER_HOUR = 3600;

// Splits status segments (unix seconds) into one bar per local day in [from, to).
// Each bar keeps the original segment for tooltips; x is [startHour, endHour] of that day.
export const splitSegmentsByDay = (
  segments,
  from,
  to,
  formatLabel = day => format(day, 'dd MMM yyyy')
) => {
  const days = [];
  for (
    let day = startOfDay(fromUnixTime(from));
    getUnixTime(day) < to;
    day = addDays(day, 1)
  ) {
    days.push({
      start: getUnixTime(day),
      end: getUnixTime(addDays(day, 1)),
      label: formatLabel(day),
    });
  }

  const bars = days.flatMap(day =>
    segments
      .filter(
        segment => segment.started_at < day.end && segment.ended_at > day.start
      )
      .map(segment => ({
        segment,
        y: day.label,
        x: [
          (Math.max(segment.started_at, day.start) - day.start) /
            SECONDS_PER_HOUR,
          (Math.min(segment.ended_at, day.end) - day.start) / SECONDS_PER_HOUR,
        ],
      }))
  );

  return { labels: days.map(day => day.label), bars };
};
