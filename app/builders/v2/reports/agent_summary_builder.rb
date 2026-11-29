class V2::Reports::AgentSummaryBuilder < V2::Reports::BaseSummaryBuilder
  pattr_initialize [:account!, :params!]

  def build
    load_data
    load_reply_timeouts
    load_status_totals
    prepare_report
  end

  private

  attr_reader :conversations_count, :resolved_count,
              :avg_resolution_time, :avg_first_response_time, :avg_reply_time

  def prepare_report
    account.account_users.map do |account_user|
      build_agent_stats(account_user)
    end
  end

  def load_reply_timeouts
    config = account.reply_timeout_config
    column = params[:business_hours] ? 'value_in_business_hours' : 'value'
    timeout_sql = ActiveRecord::Base.sanitize_sql_array(["COUNT(*) FILTER (WHERE #{column} > ?)", config[:threshold]])

    rows = account.reporting_events.where(name: 'reply_time', created_at: range).group(:user_id)
                  .pluck(:user_id, Arel.sql('COUNT(*)'), Arel.sql(timeout_sql))
    @reply_stats = rows.to_h { |user_id, count, timeouts| [user_id, { count: count, timeouts: timeouts }] }
    @reply_timeout_config = config
  end

  def load_status_totals
    @status_totals = range ? AgentStatusSegments::Report.new(account: account, range: range).totals : {}
  end

  def reply_timeout_flagged?(count, timeouts)
    timeouts >= @reply_timeout_config[:flag_min_count] && count.positive? &&
      timeouts * 100.0 / count >= @reply_timeout_config[:flag_rate]
  end

  def build_agent_stats(account_user)
    user_id = account_user.user_id
    reply_stats = @reply_stats[user_id] || { count: 0, timeouts: 0 }
    status_totals = @status_totals.fetch(user_id, {})
    {
      id: user_id,
      conversations_count: conversations_count[user_id] || 0,
      resolved_conversations_count: resolved_count[user_id] || 0,
      avg_resolution_time: avg_resolution_time[user_id],
      avg_first_response_time: avg_first_response_time[user_id],
      avg_reply_time: avg_reply_time[user_id],
      reply_count: reply_stats[:count],
      reply_timeout_count: reply_stats[:timeouts],
      reply_timeout_flagged: reply_timeout_flagged?(reply_stats[:count], reply_stats[:timeouts]),
      online_time: status_totals[:online] || 0,
      busy_time: status_totals[:busy] || 0,
      offline_time: status_totals[:offline] || 0
    }
  end

  def group_by_key
    :user_id
  end
end
