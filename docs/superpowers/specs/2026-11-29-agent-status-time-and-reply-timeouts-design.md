# Agent status time & reply timeouts — Design

Ngày: 2026-11-29 · Branch gốc: `custom/ramai`

## 1. Mục đích

Admin cần nhìn thấy hai điều về từng agent trong Reports → Agents:

1. **Agent thực sự có mặt bao lâu**: tổng thời gian Online / Busy / Offline và dòng thời gian từng đoạn trạng thái (bắt đầu, kết thúc, kéo dài bao lâu).
2. **Agent bắt khách chờ lâu bao nhiêu lần**: số lần khách phải chờ quá ngưỡng (mặc định 2 phút) trước khi được trả lời, đặt cạnh Avg. Customer Waiting Time, và **gắn cờ** agent có tỷ lệ timeout cao để Admin kịp nhắc nhở.

Hai phần độc lập. Thứ tự làm: **Phần B (timeouts) trước**, Phần A (status time) sau.

## 2. Goals / Non-goals / Anti-goals

**Goals**
- Trạng thái được tính theo **trạng thái thực tế**: agent không kết nối (mất ping) = Offline, bất kể đã chọn gì.
- Đồ thị dòng thời gian trạng thái trên trang chi tiết agent; tổng 3 trạng thái trên trang Agents Overview.
- Log trạng thái bị xoá theo mốc "Delete messages older than" (Message retention).
- Cột Avg. Customer Waiting Time hiển thị dạng `10 timeouts - 27 Sec`, kèm cờ đỏ khi vượt ngưỡng.
- Admin chỉnh được: mốc timeout (giây), tỷ lệ gắn cờ (%), số timeout tối thiểu để gắn cờ.

**Non-goals**
- Không gửi thông báo/email khi agent bị gắn cờ.
- Không đếm các lần khách chờ mà không bao giờ được trả lời (chỉ tính những lần có `reply_time`, giữ khớp với số trung bình).
- Không thêm timeouts/status time cho báo cáo Inbox, Team, Label.
- Không dựng lại lịch sử trạng thái trước thời điểm triển khai.

**Anti-goals**
- Số liệu Online bị thổi phồng vì agent đóng tab mà vẫn tính Online.
- Số timeout lệch với số trung bình hiển thị cạnh nó (khác nguồn, khác khoảng thời gian, khác chế độ business hours).
- Ghi DB mỗi lần ping presence (ping ~20s/agent) — gây tải không cần thiết.

## 3. Hiện trạng (liên quan)

- Trạng thái chọn: `account_users.availability` (enum `online: 0, offline: 1, busy: 2`), đồng bộ sang Redis hash qua `OnlineStatusTracker.set_status` (`AccountUser#update_presence_in_redis`). Không có lịch sử.
- Presence: dashboard gọi `RoomChannel#update_presence` định kỳ (`PRESENCE_INTERVAL`), ghi Redis sorted set (score = timestamp). User được coi là có mặt nếu ping trong `OnlineStatusTracker::PRESENCE_DURATION` (mặc định 20s). Không có sự kiện ngắt kết nối. Agent có `auto_offline: false` luôn được coi là có mặt.
- Waiting time: `ReportingEventListener#reply_created` ghi `reporting_events` tên `reply_time` với `value` và `value_in_business_hours` (giây), `user_id = conversation.assignee_id`.
- Agent summary: `V2::Reports::AgentSummaryBuilder` ← `BaseSummaryBuilder` ← `Reports::RawDataSource#summary` (đọc `reporting_events` trong `range`). Frontend: `components/SummaryReports.vue` (dùng chung cho agent/inbox/team), CSV `app/views/api/v2/accounts/reports/agents.csv.erb`.
- Retention: `accounts.settings.message_retention_after` (phút, ≥ 30, có thể null), `Internal::RemoveExpiredMessagesJob` chạy `*/30 * * * *`, service có override Enterprise (`enterprise/app/services/enterprise/internal/remove_expired_messages_service.rb`).
- Trang chi tiết: `AgentReportsShow.vue` → `WootReports`. Chart lib có sẵn: `chart.js` 4 + `vue-chartjs`.

## 4. Approaches đã cân nhắc

### Phần A — Ghi lịch sử trạng thái
- **A1. Ghi theo chuyển trạng thái (ĐÃ CHỌN).** Mỗi dòng DB là một đoạn trạng thái `[started_at, ended_at)`. Mở/đóng đoạn khi trạng thái thực tế đổi; một job mỗi phút phát hiện agent ngừng ping. Chính xác ~20s, dữ liệu nhỏ, vẽ timeline trực tiếp.
- A2. Chụp trạng thái mỗi phút. Code đơn giản nhưng chỉ chính xác tới phút, ~1.440 dòng/agent/ngày, vẫn phải gộp thành đoạn. Loại.
- Dựa vào `unsubscribed` của ActionCable: không chạy khi mất mạng/restart server → sai. Loại.

### Phần B — Timeouts
- **B1. Đếm trực tiếp từ `reporting_events` `reply_time` (ĐÃ CHỌN).** Đếm `value > ngưỡng` cùng truy vấn tính trung bình. Không thêm bảng, áp dụng được cho dữ liệu cũ, luôn khớp với số trung bình.
- B2. Lưu bộ đếm riêng. Chỉ có số từ lúc triển khai, dễ lệch. Loại.

Cách gắn cờ: theo **tỷ lệ** (đã chọn) thay vì số tuyệt đối hay so với cả đội.

## 5. Thiết kế — Phần B: Reply timeouts (làm trước)

### Cài đặt account
Thêm vào `account_settings_schema.rb` + `store_accessor` trên `Account`:
- `reply_timeout_threshold` — giây, mặc định 120 (integer, min 1).
- `reply_timeout_flag_rate` — %, mặc định 10 (integer 1–100).
- `reply_timeout_flag_min_count` — số lần, mặc định 3 (integer ≥ 1).

Giá trị null → dùng mặc định. UI: một card mới trong trang cài đặt account (cạnh `MessageRetention.vue`, cùng pattern), chỉ Admin. Strong params trong `Api::V1::AccountsController` như `message_retention_after`.

### Backend
- `Reports::RawDataSource#summary` (agent dimension): thêm 2 trường cho mỗi user:
  - `reply_count` — số event `reply_time` trong range.
  - `reply_timeout_count` — số event `reply_time` có cột giá trị (`value` hoặc `value_in_business_hours` theo `business_hours`, đúng cột mà avg đang dùng) `> account.reply_timeout_threshold`.
  - Tính bằng `COUNT(*) FILTER (WHERE name = 'reply_time' AND <col> > ?)` trong cùng select summary để không thêm truy vấn.
- `AgentSummaryBuilder#build_agent_stats` trả thêm `reply_timeout_count`, `reply_count`, `reply_timeout_flagged`
  (`reply_timeout_count >= min_count && reply_timeout_count * 100.0 / reply_count >= flag_rate`).
- Nếu summary builder của inbox/team cũng đi qua select này, trường thêm vào không được làm vỡ chúng (có thể bỏ qua ở đó).
- CSV agents: thêm cột "Reply timeouts" trước "Avg customer waiting time".

### Frontend
- `SummaryReports.vue`: khi `type === 'agent'`, ô Avg. Customer Waiting Time hiển thị `{count} timeouts - {avg}`; khi `reply_timeout_flagged` thêm badge đỏ (icon cờ) với tooltip giải thích ngưỡng (`{rate}% replies over {threshold}`). Các type khác giữ nguyên.
- Trang chi tiết agent: hiển thị cùng số timeout + cờ ở vùng metric (builder chọn vị trí phù hợp trong `WootReports`).
- i18n chỉ sửa `en.json` / `en.yml`.

## 6. Thiết kế — Phần A: Agent status time

### Định nghĩa trạng thái thực tế
`effective_status(account_user) =`
- `offline` nếu không có ping trong grace window (xem Sweeper) — **áp dụng cho mọi agent, kể cả `auto_offline == false`** (quyết định của user: báo cáo theo kết nối thật, không theo cờ "luôn online");
- ngược lại `account_user.availability`.

Không sửa `OnlineStatusTracker.get_available_user_ids` / chấm trạng thái trên dashboard: agent `auto_offline: false` vẫn hiển thị online cho đồng nghiệp, chỉ báo cáo tính theo ping thật.

Gần khớp với chấm trạng thái trên dashboard (khác ở grace window, xem Sweeper).

### Dữ liệu
Bảng mới `agent_status_segments`:
| cột | kiểu |
|---|---|
| account_id | bigint, not null |
| user_id | bigint, not null |
| status | integer (enum giống `AccountUser.availability`), not null |
| started_at | datetime, not null |
| ended_at | datetime, null (đoạn đang mở) |

Index: `(account_id, user_id, started_at)`; unique partial index `(account_id, user_id) WHERE ended_at IS NULL` (mỗi agent tối đa 1 đoạn mở).

### Ghi nhận
Service `AgentStatusSegments::Recorder.record!(account_id:, user_id:, status:, at:)`:
- Đọc trạng thái hiện tại đã ghi từ Redis cache (key mới, ví dụ `AGENT_STATUS_SEGMENT::<account>::<user>`); nếu trùng → không làm gì (ping thường xuyên không đụng DB).
- Nếu khác: trong transaction đóng đoạn mở tại `at`, mở đoạn mới `status` từ `at`; cập nhật cache. Cache miss → đọc đoạn mở từ DB.

Điểm gọi:
1. **Ping presence** — `RoomChannel#update_subscription` khi `current_user` là `User`: `record!(status: availability hiện tại, at: now)`. Ping đầu tiên sau khi vắng → đóng Offline, mở Online/Busy.
2. **Đổi trạng thái** — `AccountUser` `after_commit` khi `availability` đổi: `record!(status: effective_status, at: now)` (agent đang không có ping thì vẫn là offline → no-op).
3. **Sweeper** — job mới chạy mỗi phút (`config/schedule.yml`, queue `scheduled_jobs`): với mỗi đoạn mở có status ≠ offline (mọi agent, không lọc theo `auto_offline`), nếu ping cuối (zscore) cũ hơn **grace window** → đóng đoạn tại thời điểm ping cuối (thiếu zscore thì dùng now) và mở đoạn offline từ thời điểm đó.
   - *Quyết định của designer:* grace window = `ENV.fetch('AGENT_STATUS_OFFLINE_GRACE', 90)` giây, lớn hơn `PRESENCE_DURATION` (20s). Lý do: ping 20s với cutoff 20s bị jitter, và trình duyệt làm chậm timer của tab ẩn (Chrome ~1 lần/phút). Nếu dùng đúng 20s, timeline sẽ đầy các đoạn Offline giả. Vì vậy báo cáo có thể trễ hơn chấm trạng thái trên dashboard tối đa ~90s khi agent rời đi, và chấp nhận điều đó. Không đổi `PRESENCE_INTERVAL`/`PRESENCE_DURATION` hiện có.
4. **Agent bị xoá khỏi account** — đóng đoạn mở.

Nhiều tab/nhiều thiết bị không cần xử lý riêng: presence đã theo user, không theo socket.

### Retention
Trong `Internal::RemoveExpiredMessagesJob` (hoặc service), với mỗi account có `message_retention_after`: xoá `agent_status_segments` có `ended_at < cutoff` (`delete_all` theo batch). Account không bật retention → giữ toàn bộ. Đoạn đang mở không bao giờ bị xoá.

### API
- **Tổng**: `AgentSummaryBuilder` thêm `online_time`, `busy_time`, `offline_time` (giây) = tổng phần giao giữa từng đoạn và `range` (đoạn mở tính tới `now`), một truy vấn SQL group theo `user_id, status`. Khoảng thời gian không có đoạn nào (trước triển khai / đã bị xoá) không được tính vào trạng thái nào.
- **Timeline**: endpoint mới `GET /api/v2/accounts/:account_id/reports/agent_status_timeline?user_id=&since=&until=` → danh sách đoạn đã cắt theo range: `{ status, started_at, ended_at, duration }` (unix). Quyền như các report khác (Admin / quyền report).
- CSV agents: thêm 3 cột Online / Busy / Offline time.

### Frontend
- **Agents Overview** (`SummaryReports.vue`, chỉ `type === 'agent'`): thêm cột "Status time" hiển thị 3 giá trị có chấm màu (xanh Online · vàng Busy · xám Offline), định dạng thời lượng giống các cột thời gian khác.
- **Chi tiết agent**: khối "Status timeline" — 3 số tổng ở trên; bên dưới biểu đồ thanh ngang (chart.js floating bar), mỗi hàng là một ngày trong range, các đoạn tô màu theo trạng thái; hover hiện trạng thái, từ–đến, thời lượng. Dùng bộ lọc ngày sẵn có của trang.
- Màu lấy từ `tailwind.config.js`, chỉ Tailwind, i18n `en.json`.

## 7. Ràng buộc
- Theo `CLAUDE.md`: Composition API `<script setup>`, Tailwind only, i18n chỉ `en`, Rubocop 150 ký tự, compact class definitions.
- Kiểm tra override Enterprise trước khi sửa: `RemoveExpiredMessagesService` có override Enterprise — giữ tương thích.
- Không ghi DB mỗi ping.

## 8. Để builder quyết định
- Tên chính xác của service/job/key Redis, vị trí card cài đặt.
- Chi tiết layout biểu đồ timeline (miễn có hover đủ thông tin và đọc được với range nhiều ngày).
- Cách định dạng thời lượng (dùng helper có sẵn nếu có).
