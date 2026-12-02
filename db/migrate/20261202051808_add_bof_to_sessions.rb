# frozen_string_literal: true

class AddBofToSessions < ActiveRecord::Migration[8.1]
  def change
    add_column :sessions, :bof, :boolean, default: false, null: false
  end
end
