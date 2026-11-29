class AgentStatusSegments::Recorder
  OFFLINE_GRACE = ENV.fetch('AGENT_STATUS_OFFLINE_GRACE', 90).to_i.seconds
  # Short TTL bounds any residual cache/DB divergence (e.g. a rollback after the SET).
  CACHE_TTL = 2.minutes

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

      # The cache is written while the row lock is held so cache writes stay ordered with the DB writes they describe.
      AgentStatusSegment.transaction do
        open_segment = AgentStatusSegment.open.lock.find_by(account_id: account_id, user_id: user_id)
        if open_segment&.status != status
          open_segment&.update!(ended_at: [at, open_segment.started_at].max)
          AgentStatusSegment.create!(account_id: account_id, user_id: user_id, status: status,
                                     started_at: [at, open_segment&.started_at].compact.max)
        end
        Redis::Alfred.set(cache_key(account_id, user_id), status, ex: CACHE_TTL)
      end
    rescue ActiveRecord::RecordNotUnique
      # A concurrent caller opened the segment first. If it recorded a different status, the next ping or sweep
      # corrects it because the cache then differs from the real status.
      nil
    end

    def close!(account_id:, user_id:, at: Time.current)
      AgentStatusSegment.transaction do
        open_segment = AgentStatusSegment.open.lock.find_by(account_id: account_id, user_id: user_id)
        open_segment&.update!(ended_at: [at, open_segment.started_at].max)
        Redis::Alfred.delete(cache_key(account_id, user_id))
      end
    end

    private

    def cache_key(account_id, user_id)
      format(Redis::RedisKeys::AGENT_STATUS_SEGMENT, account_id: account_id, user_id: user_id)
    end
  end
end
