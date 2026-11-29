<script setup>
import { computed, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import { Bar } from 'vue-chartjs';
import {
  Chart as ChartJS,
  Tooltip,
  Legend,
  BarElement,
  CategoryScale,
  LinearScale,
} from 'chart.js';
import { fromUnixTime } from 'date-fns';
import { useDurationFormat } from 'dashboard/composables/useDurationFormat';
import { useAlert } from 'dashboard/composables';
import { useStore, useMapGetter } from 'dashboard/composables/store';
import ReportsAPI from 'dashboard/api/reports';
import AgentReplyTimeoutCell from './AgentReplyTimeoutCell.vue';
import AgentStatusTimeCell from './AgentStatusTimeCell.vue';
import { splitSegmentsByDay } from '../helpers/agentStatusTimeline';
import { useLocale } from 'shared/composables/useLocale';

const props = defineProps({
  agentId: { type: Number, default: null },
  from: { type: Number, default: 0 },
  to: { type: Number, default: 0 },
  businessHours: { type: Boolean, default: false },
});

ChartJS.register(Tooltip, Legend, BarElement, CategoryScale, LinearScale);

const { t } = useI18n();
const { formatDuration } = useDurationFormat();
const { resolvedLocale } = useLocale();
const store = useStore();

const agentSummaries = useMapGetter('summaryReports/getAgentSummaryReports');
const summary = computed(
  () => agentSummaries.value.find(item => item.id === props.agentId) || {}
);

const avgReplyTime = computed(() =>
  summary.value.avgReplyTime ? formatDuration(summary.value.avgReplyTime) : '--'
);

const segments = ref([]);
const isFetching = ref(false);

const fetchData = async () => {
  if (!props.agentId || !props.from || !props.to) return;

  const { agentId, from, to, businessHours } = props;
  store.dispatch('summaryReports/fetchAgentSummaryReports', {
    since: from,
    until: to,
    businessHours,
  });

  isFetching.value = true;
  try {
    const { data } = await ReportsAPI.getAgentStatusTimeline({
      userId: agentId,
      from,
      to,
    });
    segments.value = data;
  } catch {
    segments.value = [];
    useAlert(t('REPORT.DATA_FETCHING_FAILED'));
  } finally {
    isFetching.value = false;
  }
};

watch(
  () => [props.agentId, props.from, props.to, props.businessHours],
  fetchData,
  { immediate: true }
);

// Same design tokens as bg-n-teal-9 / bg-n-amber-9 / bg-n-slate-9 in AgentStatusTimeCell.
const statuses = computed(() => [
  {
    key: 'online',
    token: '--teal-9',
    label: t('SUMMARY_REPORTS.STATUS.ONLINE'),
  },
  { key: 'busy', token: '--amber-9', label: t('SUMMARY_REPORTS.STATUS.BUSY') },
  {
    key: 'offline',
    token: '--slate-9',
    label: t('SUMMARY_REPORTS.STATUS.OFFLINE'),
  },
]);

const tokenColor = token =>
  `rgb(${getComputedStyle(document.body).getPropertyValue(token).trim()})`;

const timeline = computed(() =>
  splitSegmentsByDay(segments.value, props.from, props.to, day =>
    new Intl.DateTimeFormat(resolvedLocale.value, {
      day: '2-digit',
      month: 'short',
      year: 'numeric',
    }).format(day)
  )
);

const chartData = computed(() => ({
  labels: timeline.value.labels,
  datasets: statuses.value.map(status => ({
    label: status.label,
    backgroundColor: tokenColor(status.token),
    data: timeline.value.bars.filter(bar => bar.segment.status === status.key),
    grouped: false,
    barPercentage: 0.8,
    categoryPercentage: 1,
  })),
}));

const formatTimestamp = timestamp =>
  new Intl.DateTimeFormat(resolvedLocale.value, {
    day: '2-digit',
    month: 'short',
    hour: '2-digit',
    minute: '2-digit',
    hourCycle: 'h23',
  }).format(fromUnixTime(timestamp));

const chartOptions = computed(() => ({
  indexAxis: 'y',
  responsive: true,
  maintainAspectRatio: false,
  animation: { duration: 0 },
  plugins: {
    legend: { position: 'bottom' },
    tooltip: {
      callbacks: {
        label: context => {
          const { segment } = context.raw;
          return t('AGENT_REPORTS.STATUS_TIMELINE.TOOLTIP', {
            status: context.dataset.label,
            from: formatTimestamp(segment.started_at),
            to: formatTimestamp(segment.ended_at),
            duration: formatDuration(segment.duration),
          });
        },
      },
    },
  },
  scales: {
    x: {
      type: 'linear',
      min: 0,
      max: 24,
      ticks: { stepSize: 2, callback: value => `${value}h` },
    },
    y: { type: 'category', grid: { drawOnChartArea: false } },
  },
}));

// Canvas height scales with the number of day rows; the wrapper scrolls for long ranges.
const chartHeightClass = computed(() => {
  const rows = timeline.value.labels.length;
  if (rows <= 7) return 'h-72';
  if (rows <= 31) return 'h-[48rem]';
  if (rows <= 92) return 'h-[96rem]';
  return 'h-[192rem]';
});
</script>

<template>
  <div
    class="flex flex-col gap-4 px-6 py-5 mt-4 shadow outline-1 outline outline-n-container rounded-xl bg-n-solid-2"
  >
    <div class="flex flex-wrap items-center justify-between gap-4">
      <h3 class="text-base font-medium text-n-slate-12">
        {{ t('AGENT_REPORTS.STATUS_TIMELINE.TITLE') }}
      </h3>
      <div class="flex flex-wrap items-center gap-6 text-sm text-n-slate-12">
        <div class="flex items-center gap-2">
          <span class="text-n-slate-11">
            {{ t('SUMMARY_REPORTS.AVG_REPLY_TIME') }}
          </span>
          <AgentReplyTimeoutCell
            :count="summary.replyTimeoutCount ?? 0"
            :avg="avgReplyTime"
            :flagged="!!summary.replyTimeoutFlagged"
          />
        </div>
        <div class="flex items-center gap-2">
          <span class="text-n-slate-11">
            {{ t('SUMMARY_REPORTS.STATUS_TIME') }}
          </span>
          <AgentStatusTimeCell
            :online="summary.onlineTime ?? 0"
            :busy="summary.busyTime ?? 0"
            :offline="summary.offlineTime ?? 0"
          />
        </div>
      </div>
    </div>
    <woot-loading-state
      v-if="isFetching"
      class="text-xs"
      :message="t('REPORT.LOADING_CHART')"
    />
    <div
      v-else-if="!segments.length"
      class="flex items-center justify-center h-40 text-sm text-n-slate-10"
    >
      {{ t('AGENT_REPORTS.STATUS_TIMELINE.EMPTY') }}
    </div>
    <div v-else class="overflow-y-auto max-h-[40rem]">
      <div :class="chartHeightClass">
        <Bar :data="chartData" :options="chartOptions" />
      </div>
    </div>
  </div>
</template>
