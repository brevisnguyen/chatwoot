class AgentStatusSegments::Recorder
  OFFLINE_GRACE = ENV.fetch('AGENT_STATUS_OFFLINE_GRACE', 90).to_i.seconds

  class << self
    def present?(account_id, user_id)
      last_seen = Redis::Alfred.zscore(OnlineStatusTracker.presence_key(account_id, 'User'), user_id)
      last_seen.present? && last_seen > (Time.current - OFFLINE_GRACE).to_i
    end

    # Keeps exactly one open segment per agent with the given effective status.
    # A concurrent call that already opened the segment surfaces as RecordNotUnique and is a no-op.
    def record!(account_id:, user_id:, status:, at: Time.current)
      status = status.to_s
      return if Redis::Alfred.get(cache_key(account_id, user_id)) == status

      AgentStatusSegment.transaction do
        open_segment = AgentStatusSegment.open.lock.find_by(account_id: account_id, user_id: user_id)
        next if open_segment&.status == status

        open_segment&.update!(ended_at: [at, open_segment.started_at].max)
        AgentStatusSegment.create!(account_id: account_id, user_id: user_id, status: status,
                                   started_at: [at, open_segment&.started_at].compact.max)
      end
      Redis::Alfred.set(cache_key(account_id, user_id), status, ex: 1.day)
    rescue ActiveRecord::RecordNotUnique
      nil
    end

    def close!(account_id:, user_id:, at: Time.current)
      AgentStatusSegment.transaction do
        open_segment = AgentStatusSegment.open.lock.find_by(account_id: account_id, user_id: user_id)
        open_segment&.update!(ended_at: [at, open_segment.started_at].max)
      end
      Redis::Alfred.delete(cache_key(account_id, user_id))
    end

    private

    def cache_key(account_id, user_id)
      format(Redis::RedisKeys::AGENT_STATUS_SEGMENT, account_id: account_id, user_id: user_id)
    end
  end
end
