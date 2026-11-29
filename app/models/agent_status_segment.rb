# == Schema Information
#
# Table name: agent_status_segments
#
#  id         :bigint           not null, primary key
#  ended_at   :datetime
#  started_at :datetime         not null
#  status     :integer          not null
#  created_at :datetime         not null
#  updated_at :datetime         not null
#  account_id :bigint           not null
#  user_id    :bigint           not null
#
# Indexes
#
#  index_agent_status_segments_on_account_user_started_at  (account_id,user_id,started_at)
#  index_agent_status_segments_one_open_per_user           (account_id,user_id) UNIQUE WHERE (ended_at IS NULL)
#
class AgentStatusSegment < ApplicationRecord
  # Optional: segments are removed with their account/user, and closing one must not fail after the user row is gone.
  belongs_to :account, optional: true
  belongs_to :user, optional: true

  # Same values as AccountUser.availability
  enum status: { online: 0, offline: 1, busy: 2 }

  scope :open, -> { where(ended_at: nil) }
end
