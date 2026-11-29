class AgentStatusSegments::SweepJob < ApplicationJob
  queue_as :scheduled_jobs

  # Agents whose pings stopped never trigger a transition themselves, so their online/busy segment is closed
  # here at the last ping time. This applies to every agent, regardless of auto_offline.
  def perform
    AgentStatusSegment.open.where.not(status: :offline).find_each do |segment|
      last_seen = Redis::Alfred.zscore(OnlineStatusTracker.presence_key(segment.account_id, 'User'), segment.user_id)
      next if last_seen.present? && last_seen >= AgentStatusSegments::Recorder::OFFLINE_GRACE.ago.to_i

      AgentStatusSegments::Recorder.record!(account_id: segment.account_id, user_id: segment.user_id, status: :offline,
                                            at: last_seen ? Time.zone.at(last_seen) : Time.current)
    end
  end
end
