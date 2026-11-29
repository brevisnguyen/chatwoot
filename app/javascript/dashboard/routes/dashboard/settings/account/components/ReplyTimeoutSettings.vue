<script setup>
import { ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAccount } from 'dashboard/composables/useAccount';
import { useAlert } from 'dashboard/composables';
import NextButton from 'dashboard/components-next/button/Button.vue';
import Input from 'dashboard/components-next/input/Input.vue';

const FIELDS = [
  {
    key: 'reply_timeout_threshold',
    i18nKey: 'THRESHOLD',
    defaultValue: 120,
    min: 1,
    max: 86400,
  },
  {
    key: 'reply_timeout_flag_rate',
    i18nKey: 'FLAG_RATE',
    defaultValue: 10,
    min: 1,
    max: 100,
  },
  {
    key: 'reply_timeout_flag_min_count',
    i18nKey: 'MIN_COUNT',
    defaultValue: 3,
    min: 1,
    max: null,
  },
];

const { t } = useI18n();
const { currentAccount, updateAccount } = useAccount();
const values = ref({});
const isSubmitting = ref(false);

watch(
  currentAccount,
  () => {
    const settings = currentAccount.value?.settings || {};
    values.value = Object.fromEntries(
      FIELDS.map(({ key, defaultValue }) => [
        key,
        settings[key] ?? defaultValue,
      ])
    );
  },
  { deep: true, immediate: true }
);

const isValid = ({ key, min, max }) => {
  const value = values.value[key];
  if (value === '' || value === null) return true;
  return (
    Number.isInteger(value) && value >= min && (max === null || value <= max)
  );
};

const handleSubmit = async () => {
  if (!FIELDS.every(isValid)) {
    useAlert(t('CONVERSATION_WORKFLOW.REPLY_TIMEOUT.VALIDATION_ERROR'));
    return;
  }

  const settings = Object.fromEntries(
    FIELDS.map(({ key }) => [
      key,
      values.value[key] === '' ? null : values.value[key],
    ])
  );

  try {
    isSubmitting.value = true;
    await updateAccount(settings, { silent: true });
    useAlert(t('CONVERSATION_WORKFLOW.REPLY_TIMEOUT.API.SUCCESS'));
  } catch (error) {
    useAlert(t('CONVERSATION_WORKFLOW.REPLY_TIMEOUT.API.ERROR'));
  } finally {
    isSubmitting.value = false;
  }
};
</script>

<template>
  <div
    class="flex flex-col w-full outline-1 outline outline-n-container rounded-xl bg-n-solid-2 divide-y divide-n-weak"
  >
    <div class="flex flex-col gap-2 items-start px-5 py-4">
      <h3 class="text-heading-2 text-n-slate-12">
        {{ t('CONVERSATION_WORKFLOW.REPLY_TIMEOUT.TITLE') }}
      </h3>
      <p class="mb-0 text-body-para text-n-slate-11">
        {{ t('CONVERSATION_WORKFLOW.REPLY_TIMEOUT.NOTE') }}
      </p>
    </div>

    <div class="px-5 py-4">
      <form class="grid gap-5" @submit.prevent="handleSubmit">
        <Input
          v-for="field in FIELDS"
          :key="field.key"
          v-model="values[field.key]"
          type="number"
          :min="String(field.min)"
          :max="field.max ? String(field.max) : ''"
          :label="
            t(`CONVERSATION_WORKFLOW.REPLY_TIMEOUT.${field.i18nKey}.LABEL`)
          "
          :message="
            t(`CONVERSATION_WORKFLOW.REPLY_TIMEOUT.${field.i18nKey}.HELP`)
          "
        />
        <div class="flex gap-2">
          <NextButton
            blue
            type="submit"
            :is-loading="isSubmitting"
            :label="t('CONVERSATION_WORKFLOW.REPLY_TIMEOUT.UPDATE_BUTTON')"
          />
        </div>
      </form>
    </div>
  </div>
</template>
