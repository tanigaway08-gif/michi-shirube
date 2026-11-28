class AddAccessToSchedules < ActiveRecord::Migration[8.1]
  def change
    add_column :schedules, :access, :string
  end
end
