# frozen_string_literal: true

require "rails_helper"

RSpec.describe "TripProposals", type: :request do
  describe "POST /proposals/retry" do
    let(:memory_store) { ActiveSupport::Cache::MemoryStore.new }
    let(:service_double) { instance_double(Openai::TripPlannerService) }

    let(:first_plans) do
      {
        "plans" => [
          { "title" => "プランA", "area" => "兵庫県 神戸・元町" },
          { "title" => "プランB", "area" => "京都府 宇治" },
          { "title" => "プランC", "area" => "大阪府 箕面" }
        ]
      }
    end

    let(:retry_plans) do
      {
        "plans" => [
          { "title" => "プランD", "area" => "奈良県 奈良公園" },
          { "title" => "プランE", "area" => "滋賀県 大津" },
          { "title" => "プランF", "area" => "和歌山県 和歌山市" }
        ]
      }
    end

    before do
      allow(Rails).to receive(:cache).and_return(memory_store)

      # STEP1〜5の条件をセッションに保存
      post save_step1_trips_path, params: { duration: "day_trip" }
      post save_step2_trips_path, params: { budget: 5000 }
      post save_step3_trips_path, params: { departure: "大阪駅" }
      post save_step4_trips_path, params: { transport: "public_transit" }
      post save_step5_trips_path, params: { companion: "solo" }
    end

    it "前回の提案エリアを excluded_areas に渡して再提案し、一覧へリダイレクトする" do
      allow(Openai::TripPlannerService).to receive(:new).and_return(service_double)
      allow(service_double).to receive(:call).and_return(first_plans, retry_plans)

      # 1回目（通常提案）
      post proposals_path
      expect(response).to redirect_to(proposals_path)

      # 2回目（同じ条件で再提案）
      post retry_proposals_path
      expect(response).to redirect_to(proposals_path)

      expect(Openai::TripPlannerService).to have_received(:new).with(
        duration: "day_trip",
        budget: 5000,
        departure: "大阪駅",
        transport: "public_transit",
        companion: "solo",
        excluded_areas: [ "兵庫県 神戸・元町", "京都府 宇治", "大阪府 箕面" ]
      )
    end
  end
end
