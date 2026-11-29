class AgentStatusSegments::Report
  pattr_initialize [:account!, :range!]

  def totals
    result = Hash.new { |hash, user_id| hash[user_id] = { online: 0, busy: 0, offline: 0 } }
    overlapping.group(:user_id, :status).pluck(:user_id, :status, Arel.sql("SUM(#{clipped_seconds})")).each do |user_id, status, seconds|
      result[user_id][status.to_sym] = seconds.to_i
    end
    result
  end

  def timeline(user_id)
    segments = overlapping.where(user_id: user_id).order(:started_at).pluck(:status, :started_at, :ended_at).map do |status, started_at, ended_at|
      started = [started_at.to_i, range.begin.to_i].max
      ended = [(ended_at || Time.current).to_i, range.end.to_i].min
      { status: status, started_at: started, ended_at: ended, duration: ended - started }
    end
    # A range reaching past now can include an open segment that has not started yet within it.
    segments.select { |segment| segment[:duration].positive? }
  end

  private

  def overlapping
    AgentStatusSegment.where(account_id: account.id)
                      .where('started_at < ? AND (ended_at IS NULL OR ended_at > ?)', range.end, range.begin)
  end

  def clipped_seconds
    ActiveRecord::Base.sanitize_sql_array(
      ['GREATEST(EXTRACT(EPOCH FROM LEAST(COALESCE(ended_at, now()), ?) - GREATEST(started_at, ?)), 0)', range.end, range.begin]
    )
  end
end
