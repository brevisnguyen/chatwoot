# Agent Status Time & Reply Timeouts Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Show per-agent reply-timeout counts with a flag, and per-agent Online/Busy/Offline time (totals + timeline) based on real connection presence, in Reports → Agents.

**Architecture:** Timeouts are counted on the fly from existing `reporting_events` (`reply_time`) in `V2::Reports::AgentSummaryBuilder`, with account-level thresholds. Status time comes from a new `agent_status_segments` table written only on status transitions: presence pings, availability changes, and a per-minute sweeper that closes stale segments. A Redis cache avoids DB writes on unchanged pings. Segments are purged in the message-retention job.

**Tech Stack:** Rails 7.1, PostgreSQL, Redis (`Redis::Alfred`), Sidekiq-cron, ActionCable, Vue 3 `<script setup>`, Tailwind, `@tanstack/vue-table`, `chart.js` 4 + `vue-chartjs`.

**Spec:** `docs/superpowers/specs/2026-11-29-agent-status-time-and-reply-timeouts-design.md`

## Global Constraints

- CLAUDE.md: **do not write new specs unless the user asks**. Each task is verified with a `rails runner` script in the scratchpad, plus the existing specs for the files it touches.
- Before any `bundle`/`rspec` command: `eval "$(rbenv init -)"`.
- Ruby: RuboCop, 150-character lines, compact `class Foo::Bar` definitions. Run `bundle exec rubocop -a <files>` before each commit.
- Vue: Composition API `<script setup>`, Tailwind classes only (no custom/scoped/inline CSS), colors from `tailwind.config.js`, `pnpm eslint` clean.
- I18n: only edit `config/locales/en.yml` and `app/javascript/dashboard/i18n/locale/en/*.json`.
- Commits: Conventional Commits, no mention of Claude, ending with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.
- Timeout defaults: threshold `120` s, flag rate `10` %, flag min count `3`. Null settings use these defaults.
- Offline grace: `ENV.fetch('AGENT_STATUS_OFFLINE_GRACE', 90).to_i.seconds`. Applies to **all** agents, including `auto_offline: false`.
- Do not change `OnlineStatusTracker.get_available_user_ids`, `PRESENCE_INTERVAL` or `PRESENCE_DURATION`. The dashboard status dot keeps its current behavior.
- Timeouts and status time apply to the **agent** report only (not inbox/team/label).
- Timeouts use the same value column as the average: `value_in_business_hours` when `business_hours` is true, otherwise `value`.

## Review Focus

1. **Concurrent pings from several tabs of one agent** create two open segments at the same moment. Expected: at most one open segment per (account, user). The unique partial index plus `rescue ActiveRecord::RecordNotUnique` (no-op) in Task 5 covers this; the Task 5 verify script fires two `record!` calls on separate threads.
2. **The sweeper and a returning ping race**, so a segment gets closed at a time earlier than its own `started_at`. Expected: `at` is clamped to `>= started_at`, so durations are never negative (Task 6 verify script).
3. **The report range starts or ends inside a segment, or the segment is still open.** Expected: only the overlap is counted, and an open segment ends at `Time.current` (Task 8 verify script uses a segment straddling `since`, plus an open one).
4. **An agent with zero replies in the range.** Expected: `0 timeouts - --` and no flag; no division by zero (Task 2 verify script).
5. **Retention not enabled on the account.** Expected: no segments are deleted. The open segment is never deleted, even when its `started_at` is older than the cutoff (Task 7 verify script).

---

## Part B — Reply timeouts

### Task 1: Account settings for timeout thresholds

**Files:**
- Modify: `app/models/concerns/account_settings_schema.rb` (add 3 properties next to `message_retention_after`)
- Modify: `app/models/account.rb:58` (`store_accessor`), add defaults constant and reader
- Modify: `app/controllers/api/v1/accounts_controller.rb:131-133` (`permitted_settings_attributes`)

**Interfaces:**
- Produces: `Account::REPLY_TIMEOUT_DEFAULTS = { threshold: 120, flag_rate: 10, flag_min_count: 3 }.freeze`
- Produces: `Account#reply_timeout_config -> { threshold: Integer, flag_rate: Integer, flag_min_count: Integer }` (stored value or default per key)
- Settings keys: `reply_timeout_threshold` (integer|null, min 1, max 86_400), `reply_timeout_flag_rate` (integer|null, 1–100), `reply_timeout_flag_min_count` (integer|null, min 1)

- [ ] **Step 1: Add the schema properties, `store_accessor`, constant, `reply_timeout_config`, and permitted params**
- [ ] **Step 2: Verify**

Run: `bundle exec rails runner 'a=Account.first; p a.reply_timeout_config; a.update!(reply_timeout_flag_rate: 25); p a.reload.reply_timeout_config; a.update!(reply_timeout_flag_rate: nil)'`
Expected: `{threshold: 120, flag_rate: 10, flag_min_count: 3}` then `flag_rate: 25`.
Run: `bundle exec rspec spec/controllers/api/v1/accounts_controller_spec.rb spec/models/account_spec.rb` → PASS.

- [ ] **Step 3: Commit** — `feat(reports): add reply timeout threshold settings`

### Task 2: Timeout counts and flag in agent summary + CSV

**Files:**
- Modify: `app/builders/v2/reports/agent_summary_builder.rb`
- Modify: `app/helpers/api/v2/accounts/reports_helper.rb:2-12` (agent rows only)
- Modify: `app/views/api/v2/accounts/reports/agents.csv.erb`
- Modify: `config/locales/en.yml` (`reports.agent_csv.reply_timeouts: "Reply timeouts"`)

**Interfaces:**
- Consumes: `Account#reply_timeout_config` (Task 1)
- Produces, in each agent hash from `AgentSummaryBuilder#build`: `reply_count: Integer`, `reply_timeout_count: Integer`, `reply_timeout_flagged: Boolean`

- [ ] **Step 1: Add one grouped query in `AgentSummaryBuilder`**

`account.reporting_events.where(name: 'reply_time', created_at: range).group(:user_id)` selecting `COUNT(*)` and `COUNT(*) FILTER (WHERE <col> > threshold)`. `<col>` is `value_in_business_hours` when `params[:business_hours]` is truthy, otherwise `value`. Index the result by `user_id`. `range` comes from `DateRangeHelper`, same as the data source.
Flag rule: `timeouts >= flag_min_count && reply_count.positive? && timeouts * 100.0 / reply_count >= flag_rate`.

- [ ] **Step 2: Extend the CSV**

In `generate_agents_report`, insert `report[:reply_timeout_count]` into the agent row before the avg reply time. Build the agent row inline; keep `generate_readable_report_metrics` unchanged for the other reports. Add the header `reply_timeouts` before `avg_customer_waiting_time` in `agents.csv.erb`.

- [ ] **Step 3: Verify** with a scratchpad script that creates `reply_time` events for one agent (values `30, 150, 200, 400` → 3 of 4 over 120) and one agent with none, then prints `V2::Reports::AgentSummaryBuilder.new(account:, params: {since:, until:, business_hours: false}).build`.
Expected: the first agent has `reply_count: 4, reply_timeout_count: 3, reply_timeout_flagged: true`; the second has `0, 0, false`. Then set `reply_timeout_flag_min_count: 5` → flagged `false`.
Run: `bundle exec rspec spec/builders/v2/reports/agent_summary_builder_spec.rb spec/controllers/api/v2/accounts/reports_controller_spec.rb spec/controllers/api/v2/accounts/summary_reports_controller_spec.rb` → PASS. If an existing CSV spec asserts the old header list, update that expectation.

- [ ] **Step 4: Commit** — `feat(reports): count reply timeouts per agent`

### Task 3: Settings card for timeout thresholds

**Files:**
- Create: `app/javascript/dashboard/routes/dashboard/settings/account/components/ReplyTimeoutSettings.vue`
- Modify: `app/javascript/dashboard/routes/dashboard/settings/conversationWorkflow/index.vue:45` (render after `<MessageRetention />`)
- Modify: `app/javascript/dashboard/i18n/locale/en/settings.json` (new `CONVERSATION_WORKFLOW.REPLY_TIMEOUT` block next to `MESSAGE_RETENTION`)

**Interfaces:**
- Consumes: settings keys from Task 1 via `useAccount().updateAccount(settings, { silent: true })`, same as `MessageRetention.vue`

- [ ] **Step 1: Build the card**

Three number inputs: threshold (seconds), flag rate (%), minimum timeouts. Prefill from `currentAccount.settings`, falling back to `120 / 10 / 3`. Add a save button and success/error alerts. Mirror the structure and components of `MessageRetention.vue`.
Copy: title "Reply timeouts", note "A reply counts as a timeout when the customer waited longer than the threshold. Agents are flagged when their timeout rate reaches the flag rate and they have at least the minimum number of timeouts."

- [ ] **Step 2: Verify in the browser:** open Settings → Conversation workflow, save `90 / 20 / 2`, reload, and check the values persist. Run `pnpm eslint` → clean.
- [ ] **Step 3: Commit** — `feat(settings): configure reply timeout thresholds`

### Task 4: Show timeouts and flag in the agent report UI

**Files:**
- Modify: `app/javascript/dashboard/routes/dashboard/settings/reports/components/SummaryReports.vue`
- Create: `app/javascript/dashboard/routes/dashboard/settings/reports/components/AgentReplyTimeoutCell.vue`
- Modify: `app/javascript/dashboard/i18n/locale/en/report.json` (`SUMMARY_REPORTS.REPLY_TIMEOUTS: "{count} timeouts"`, `SUMMARY_REPORTS.REPLY_TIMEOUT_FLAG: "Over {rate}% of replies took longer than {threshold}"`)

**Interfaces:**
- Consumes: `replyTimeoutCount`, `replyCount`, `replyTimeoutFlagged` (camelCased by the store) from Task 2; `currentAccount.settings` for the tooltip values
- Produces: `AgentReplyTimeoutCell` props `{ count: Number, avg: String, flagged: Boolean }`

- [ ] **Step 1: Add the cell component**

Renders `{count} timeouts - {avg}`. When `flagged` is true, shows a red flag icon (`i-ph-flag-fill`, `text-n-ruby-11`; the builder confirms the icon exists in the Iconify set the project loads) with a `v-tooltip` built from `REPLY_TIMEOUT_FLAG`.

- [ ] **Step 2: Wire it into `SummaryReports.vue`**

Only when `props.type === 'agent'`: the `avgReplyTime` column renders `AgentReplyTimeoutCell`. Other types keep `defaulSpanRender`. Add `replyTimeoutCount` and `replyTimeoutFlagged` to `tableData` rows.

- [ ] **Step 3: Verify in the browser:** Reports → Agents shows `N timeouts - X` and the flag on an agent seeded as in Task 2. Inbox/Team overview is unchanged. Run `pnpm eslint`, then `pnpm test app/javascript/dashboard/routes/dashboard/settings/reports` → PASS.
- [ ] **Step 4: Commit** — `feat(reports): show reply timeouts and flag per agent`

(The agent detail page gets its timeout display in Task 10, together with the status block, so it uses a single summary fetch.)

---

## Part A — Agent status time

### Task 5: `agent_status_segments` table, model and recorder

**Files:**
- Create: `db/migrate/20261129000000_create_agent_status_segments.rb` (`ActiveRecord::Migration[7.1]`)
- Create: `app/models/agent_status_segment.rb`
- Create: `app/services/agent_status_segments/recorder.rb`
- Modify: `lib/redis/redis_keys.rb` (add `AGENT_STATUS_SEGMENT = 'AGENT_STATUS_SEGMENT::%<account_id>d::%<user_id>d'.freeze`)

**Interfaces:**
- Table: `account_id bigint not null`, `user_id bigint not null`, `status integer not null`, `started_at datetime not null`, `ended_at datetime null`, timestamps. Indexes: `[:account_id, :user_id, :started_at]`, and unique `[:account_id, :user_id]` `where: 'ended_at IS NULL'`.
- `AgentStatusSegment`: `belongs_to :account`, `belongs_to :user`; `enum status: { online: 0, offline: 1, busy: 2 }` (same values as `AccountUser.availability`); `scope :open, -> { where(ended_at: nil) }`.
- `AgentStatusSegments::Recorder::OFFLINE_GRACE = ENV.fetch('AGENT_STATUS_OFFLINE_GRACE', 90).to_i.seconds`
- `AgentStatusSegments::Recorder.present?(account_id, user_id) -> Boolean`: zscore in `OnlineStatusTracker.presence_key(account_id, 'User')` is newer than `OFFLINE_GRACE`.
- `AgentStatusSegments::Recorder.record!(account_id:, user_id:, status:, at: Time.current) -> void`
- `AgentStatusSegments::Recorder.close!(account_id:, user_id:, at: Time.current) -> void`: ends the open segment and clears the cache (used when an agent is removed).

- [ ] **Step 1: Migration + model.** Run `bundle exec rails db:migrate`, then check that `db/schema.rb` contains the table.
- [ ] **Step 2: Implement `record!`**

```
status = status.to_s
return if cached_status == status                 # Redis GET, key AGENT_STATUS_SEGMENT
transaction:
  open = AgentStatusSegment.open.lock.find_by(account_id:, user_id:)
  if open&.status == status → write cache, return
  if open: open.update!(ended_at: [at, open.started_at].max)
  AgentStatusSegment.create!(account_id:, user_id:, status:, started_at: [at, open&.started_at].compact.max)
write cache (SET status, ex: 1.day) after the transaction commits
rescue ActiveRecord::RecordNotUnique → no-op (a concurrent call opened the segment)
```

- [ ] **Step 3: Verify** with a scratchpad script:
  - `record!(online)` → 1 open online segment.
  - `record!(online)` again → no new row (check the SQL log: no INSERT).
  - `record!(busy)` → online closed, busy open.
  - Two threads calling `record!(offline)` at the same time → exactly 1 open segment.
  - `close!` → 0 open segments.
- [ ] **Step 4: Commit** — `feat(reports): add agent status segment recorder`

### Task 6: Record transitions from pings, availability changes, the sweeper, and agent removal

**Files:**
- Modify: `app/channels/room_channel.rb` (`update_subscription`)
- Modify: `app/models/account_user.rb` (availability-change callback; `after_destroy` close)
- Create: `app/jobs/agent_status_segments/sweep_job.rb` (`queue_as :scheduled_jobs`)
- Modify: `config/schedule.yml` (add `agent_status_segments_sweep_job`, cron `'*/1 * * * *'`, class `AgentStatusSegments::SweepJob`, queue `scheduled_jobs`)

**Interfaces:**
- Consumes: `Recorder.record!`, `Recorder.present?`, `Recorder.close!` (Task 5)
- Produces: `AgentStatusSegments::SweepJob#perform -> void`

- [ ] **Step 1: Ping hook**

In `RoomChannel#update_subscription`, after `update_presence`, when `@current_user.is_a?(User)`:
`Recorder.record!(account_id:, user_id:, status: OnlineStatusTracker.get_status(account_id, user_id) || account_user.availability)`.
Load the account user from `@current_account.account_users.find_by(user_id:)` only when the Redis status is missing.

- [ ] **Step 2: Availability-change hook**

In the `AccountUser` `after_commit` with `saved_change_to_availability?`: if `Recorder.present?(account_id, user_id)` then `record!(status: availability)`; otherwise do nothing (the agent is offline either way). In `after_destroy`: `Recorder.close!`.

- [ ] **Step 3: Sweeper**

`AgentStatusSegment.open.where.not(status: :offline).find_each`. For each segment: `last = zscore`. If `last.nil? || last < OFFLINE_GRACE.ago.to_i`, then `record!(status: :offline, at: last ? Time.zone.at(last) : Time.current)`. `record!` already clamps `at >= started_at`.

- [ ] **Step 4: Verify** with a scratchpad script:
  - Set the zscore to now, call `record!(online)`, set the zscore to 120 s ago, run `SweepJob.perform_now` → online segment closed at the zscore time, offline segment open.
  - Set the zscore to now and call `RoomChannel`'s recorder path (or `record!` with the Redis status) → back to online.
  - Edge case: segment started 10 s ago with a zscore from 200 s ago → `ended_at == started_at` (never negative).
  - Change availability to busy while present → busy segment. Change it while absent → no change.
  - Run `bundle exec rspec spec/channels/room_channel_spec.rb spec/models/account_user_spec.rb` → PASS.
- [ ] **Step 5: Commit** — `feat(reports): track agent effective status transitions`

### Task 7: Purge segments with message retention

**Files:**
- Modify: `app/services/internal/remove_expired_messages_service.rb` (`process_account`)
- Check: `enterprise/app/services/enterprise/internal/remove_expired_messages_service.rb`. It only overrides `excluded_message_ids_for`; keep it that way.

**Interfaces:**
- Consumes: `AgentStatusSegment`

- [ ] **Step 1:** At the start of `process_account` (after the retention guard, using the same `cutoff`): `AgentStatusSegment.where(account_id: account.id).where('ended_at < ?', cutoff).in_batches(of: BATCH_SIZE).delete_all`.
- [ ] **Step 2: Verify** with a scratchpad script for an account with `message_retention_after: 60`:
  - A closed segment ended 2 h ago → deleted.
  - A closed segment ended 10 min ago → kept.
  - An open segment started 5 h ago → kept.
  - An account without retention → nothing deleted.
  - There is no existing spec for this service; the verify script is the check.
- [ ] **Step 3: Commit** — `feat(reports): purge agent status segments with message retention`

### Task 8: Status totals in agent summary, timeline endpoint, CSV

**Files:**
- Create: `app/services/agent_status_segments/report.rb`
- Modify: `app/builders/v2/reports/agent_summary_builder.rb`
- Modify: `app/controllers/api/v2/accounts/reports_controller.rb` (new action `agent_status_timeline`)
- Modify: `config/routes.rb` (add `get :agent_status_timeline` under `resources :reports` → `collection`)
- Modify: `app/helpers/api/v2/accounts/reports_helper.rb`, `app/views/api/v2/accounts/reports/agents.csv.erb`, `config/locales/en.yml` (`reports.agent_csv.online_time` / `busy_time` / `offline_time`)

**Interfaces:**
- `AgentStatusSegments::Report.new(account:, range:)`
  - `#totals -> { user_id => { online: Integer, busy: Integer, offline: Integer } }` (seconds)
  - `#timeline(user_id) -> [{ status: String, started_at: Integer, ended_at: Integer, duration: Integer }]` (unix seconds, clipped, ordered by `started_at`)
- Overlap filter: `started_at < range.end AND (ended_at IS NULL OR ended_at > range.begin)`. Clipped duration: `EXTRACT(EPOCH FROM LEAST(COALESCE(ended_at, now()), :until) - GREATEST(started_at, :since))`. `totals` uses one SQL `SUM` grouped by `user_id, status`.
- Agent summary hash gains `online_time`, `busy_time`, `offline_time` (Integer seconds, 0 when absent).
- `GET /api/v2/accounts/:account_id/reports/agent_status_timeline?user_id=&since=&until=` → `200` JSON array from `#timeline`. Same `check_authorization` as the other report actions. `user_id` must belong to `Current.account` (`Current.account.users.find(params[:user_id])`).

- [ ] **Step 1: Implement `Report`, the summary fields, the endpoint and route, and the CSV columns** (append Online / Busy / Offline time formatted with `Reports::TimeFormatPresenter`).
- [ ] **Step 2: Verify** with a scratchpad script using range `[T, T+1h)` and segments:
  - online `[T-10m, T+20m)` → 20 m
  - busy `[T+20m, T+30m)` → 10 m
  - offline open from `T+30m`, with `until` = now inside the range → `now - (T+30m)`

  Check `totals`, `timeline` (first item `started_at == T`), and `curl`/`rails runner` against the endpoint (another account's `user_id` → 404).
  Run `bundle exec rspec spec/controllers/api/v2/accounts/reports_controller_spec.rb spec/builders/v2/reports/agent_summary_builder_spec.rb` → PASS.
- [ ] **Step 3: Commit** — `feat(reports): expose agent status totals and timeline`

### Task 9: "Status time" column on Agents Overview

**Files:**
- Create: `app/javascript/dashboard/routes/dashboard/settings/reports/components/AgentStatusTimeCell.vue`
- Modify: `app/javascript/dashboard/routes/dashboard/settings/reports/components/SummaryReports.vue`
- Modify: `app/javascript/dashboard/i18n/locale/en/report.json` (`SUMMARY_REPORTS.STATUS_TIME: "Status time"`, `SUMMARY_REPORTS.STATUS.ONLINE/BUSY/OFFLINE`)

**Interfaces:**
- Consumes: `onlineTime`, `busyTime`, `offlineTime` (camelCased by the store) from Task 8
- Produces: `AgentStatusTimeCell` props `{ online: Number, busy: Number, offline: Number }`

- [ ] **Step 1:** The cell shows three items, each a colored dot plus `formatTime(seconds)` (`--` when 0). Colors: `bg-n-teal-9` online, `bg-n-amber-9` busy, `bg-n-slate-9` offline. Each item has a tooltip with the status name.
- [ ] **Step 2:** In `SummaryReports.vue`, add the column after `avgReplyTime`, only when `props.type === 'agent'`.
- [ ] **Step 3: Verify in the browser** with the Task 8 seed data: the column shows the totals, and inbox/team views have no extra column. Run `pnpm eslint`.
- [ ] **Step 4: Commit** — `feat(reports): show agent status time on overview`

### Task 10: Agent detail page — timeouts + status timeline

**Files:**
- Create: `app/javascript/dashboard/routes/dashboard/settings/reports/components/AgentStatusTimeline.vue`
- Modify: `app/javascript/dashboard/routes/dashboard/settings/reports/components/WootReports.vue` (render `<AgentStatusTimeline>` after `ReportContainer` when `type === 'agent'`, passing `from`, `to`, `businessHours`, `selectedFilterId`)
- Modify: `app/javascript/dashboard/api/reports.js` (add `getAgentStatusTimeline({ userId, from, to })` → `GET ${this.url}/agent_status_timeline` with params `user_id, since, until`)
- Modify: `app/javascript/dashboard/i18n/locale/en/report.json` (`AGENT_REPORTS.STATUS_TIMELINE.TITLE`, `.EMPTY`, `.TOOLTIP: "{status}: {from} – {to} ({duration})"`)

**Interfaces:**
- Consumes: the `summaryReports/fetchAgentSummaryReports` action and `summaryReports/getAgentSummaryReports` getter (`replyTimeoutCount`, `replyTimeoutFlagged`, `avgReplyTime`, `onlineTime`, `busyTime`, `offlineTime`); `AgentReplyTimeoutCell` (Task 4); `ReportsAPI.getAgentStatusTimeline` (this task)
- Props: `{ agentId: Number, from: Number, to: Number, businessHours: Boolean }`. Refetch when any of them changes.

- [ ] **Step 1: Header row.** Use `AgentReplyTimeoutCell` for timeouts and `AgentStatusTimeCell` (Task 9) for the three totals, both taken from the summary entry whose `id === agentId`.
- [ ] **Step 2: Timeline chart**

`vue-chartjs` `Bar` with `indexAxis: 'y'`; one row per local day in `[from, to)`. Split segments at local midnight. The x axis is the hour of day, 0–24. Use one dataset per status with floating bars `{ x: [startHour, endHour], y: dayLabel }` and the same colors as Task 9. The tooltip uses `STATUS_TIMELINE.TOOLTIP` with times formatted in local time and the duration from `formatTime`. Show the empty state when no segments come back.

- [ ] **Step 3: Verify in the browser:** open an agent's report with the Task 8 seed data. Totals and timeouts match the overview row. Hovering a bar shows status, from–to, and duration. A segment crossing midnight shows on two rows. Changing the date filter refetches. Run `pnpm eslint`, then `pnpm test app/javascript/dashboard/routes/dashboard/settings/reports` → PASS.
- [ ] **Step 4: Commit** — `feat(reports): add agent status timeline to agent report`
