# frozen_string_literal: true

require "rails_helper"

RSpec.describe Openai::TripPlannerService do
  describe "#call（excluded_areas の反映）" do
    let(:mock_client) { instance_double(OpenAI::Client) }
    let(:valid_response) do
      {
        "choices" => [
          {
            "message" => {
              "content" => {
                "plans" => Array.new(3) { |i| { "title" => "プラン#{i + 1}", "area" => "エリア#{i + 1}" } }
              }.to_json
            }
          }
        ]
      }
    end

    before do
      allow(OpenAI::Client).to receive(:new).and_return(mock_client)
      allow(ENV).to receive(:[]).and_call_original
      allow(ENV).to receive(:[]).with("USE_MOCK_OPENAI").and_return("false")
    end

    it "excluded_areas を渡すと、プロンプトに除外エリアの指示が含まれる" do
      captured_params = nil
      allow(mock_client).to receive(:chat) do |args|
        captured_params = args[:parameters]
        valid_response
      end

      described_class.new(
        duration: "day_trip",
        budget: 5000,
        departure: "大阪駅",
        transport: "public_transit",
        companion: "solo",
        excluded_areas: [ "兵庫県 神戸・元町", "京都府 宇治" ]
      ).call

      user_message = captured_params[:messages].find { |m| m[:role] == "user" }[:content]
      expect(user_message).to include("# 除外するエリア（重要）")
      expect(user_message).to include("- 兵庫県 神戸・元町")
      expect(user_message).to include("- 京都府 宇治")
    end

    it "excluded_areas が空のときは、除外エリアの指示が含まれない" do
      captured_params = nil
      allow(mock_client).to receive(:chat) do |args|
        captured_params = args[:parameters]
        valid_response
      end

      described_class.new(
        duration: "day_trip",
        budget: 5000,
        departure: "大阪駅",
        transport: "public_transit",
        companion: "solo",
        excluded_areas: []
      ).call

      user_message = captured_params[:messages].find { |m| m[:role] == "user" }[:content]
      expect(user_message).not_to include("# 除外するエリア（重要）")
    end
  end
end
