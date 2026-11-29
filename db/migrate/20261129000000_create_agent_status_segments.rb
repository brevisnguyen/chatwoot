class CreateAgentStatusSegments < ActiveRecord::Migration[7.1]
  def change
    create_table :agent_status_segments do |t|
      t.bigint :account_id, null: false
      t.bigint :user_id, null: false
      t.integer :status, null: false
      t.datetime :started_at, null: false
      t.datetime :ended_at
      t.timestamps
    end

    add_index :agent_status_segments, [:account_id, :user_id, :started_at], name: 'index_agent_status_segments_on_account_user_started_at'
    add_index :agent_status_segments, [:account_id, :user_id], unique: true, where: 'ended_at IS NULL',
                                                               name: 'index_agent_status_segments_one_open_per_user'
  end
end
