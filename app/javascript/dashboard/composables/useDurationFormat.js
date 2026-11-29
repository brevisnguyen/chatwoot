import { useI18n } from 'vue-i18n';

/**
 * Localized replacement for `formatTime` from `@chatwoot/utils`.
 * Same rounding rules, but the Day / Hr / Min / Sec units come from i18n.
 */
export function useDurationFormat() {
  const { t } = useI18n();

  const day = n => t('REPORT.DURATION.DAY', { n });
  const hour = n => t('REPORT.DURATION.HOUR', { n });
  const minute = n => t('REPORT.DURATION.MINUTE', { n });
  const second = n => t('REPORT.DURATION.SECOND', { n });

  const formatDuration = timeInSeconds => {
    if (timeInSeconds >= 86400) {
      const days = Math.floor(timeInSeconds / 86400);
      const hours =
        timeInSeconds % 86400 < 3600 || days >= 364
          ? 0
          : Math.floor((timeInSeconds % 86400) / 3600);
      return hours > 0 ? `${day(days)} ${hour(hours)}` : day(days);
    }

    if (timeInSeconds >= 3600) {
      const hours = Math.floor(timeInSeconds / 3600);
      const minutes =
        timeInSeconds % 3600 < 60 ? 0 : Math.floor((timeInSeconds % 3600) / 60);
      return minutes > 0 ? `${hour(hours)} ${minute(minutes)}` : hour(hours);
    }

    if (timeInSeconds >= 60) {
      const minutes = Math.floor(timeInSeconds / 60);
      const seconds = Math.floor(timeInSeconds % 60);
      return seconds > 0
        ? `${minute(minutes)} ${second(seconds)}`
        : minute(minutes);
    }

    return second(Math.floor(timeInSeconds));
  };

  return { formatDuration };
}
