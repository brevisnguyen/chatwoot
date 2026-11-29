<script setup>
import { computed } from 'vue';
import { useI18n } from 'vue-i18n';
import { useDurationFormat } from 'dashboard/composables/useDurationFormat';
import { useAccount } from 'dashboard/composables/useAccount';

const props = defineProps({
  count: { type: Number, default: 0 },
  avg: { type: String, default: '--' },
  flagged: { type: Boolean, default: false },
});

const { t } = useI18n();
const { formatDuration } = useDurationFormat();
const { currentAccount } = useAccount();

const label = computed(
  () =>
    `${t('SUMMARY_REPORTS.REPLY_TIMEOUTS', { count: props.count }, props.count)} - ${props.avg}`
);

const flagTooltip = computed(() => {
  const settings = currentAccount.value?.settings || {};
  return t('SUMMARY_REPORTS.REPLY_TIMEOUT_FLAG', {
    rate: settings.reply_timeout_flag_rate ?? 10,
    threshold: formatDuration(settings.reply_timeout_threshold ?? 120),
  });
});
</script>

<template>
  <span class="inline-flex items-center gap-1.5">
    <span>{{ label }}</span>
    <span
      v-if="flagged"
      v-tooltip="flagTooltip"
      class="i-ph-flag-fill size-4 text-n-ruby-11"
    />
  </span>
</template>
