<script setup>
import { computed } from 'vue';
import { useI18n } from 'vue-i18n';
import { useDurationFormat } from 'dashboard/composables/useDurationFormat';

const props = defineProps({
  online: { type: Number, default: 0 },
  busy: { type: Number, default: 0 },
  offline: { type: Number, default: 0 },
});

const { t } = useI18n();
const { formatDuration } = useDurationFormat();

const items = computed(() => [
  {
    key: 'online',
    dot: 'bg-n-teal-9',
    label: t('SUMMARY_REPORTS.STATUS.ONLINE'),
    seconds: props.online,
  },
  {
    key: 'busy',
    dot: 'bg-n-amber-9',
    label: t('SUMMARY_REPORTS.STATUS.BUSY'),
    seconds: props.busy,
  },
  {
    key: 'offline',
    dot: 'bg-n-slate-9',
    label: t('SUMMARY_REPORTS.STATUS.OFFLINE'),
    seconds: props.offline,
  },
]);
</script>

<template>
  <div class="inline-flex flex-col gap-1">
    <span
      v-for="item in items"
      :key="item.key"
      v-tooltip="item.label"
      class="inline-flex items-center gap-1.5 whitespace-nowrap"
    >
      <span class="size-2 rounded-full shrink-0" :class="item.dot" />
      <span>{{ item.seconds ? formatDuration(item.seconds) : '--' }}</span>
    </span>
  </div>
</template>
