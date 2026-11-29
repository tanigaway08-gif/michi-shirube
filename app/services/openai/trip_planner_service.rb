# frozen_string_literal: true

module Openai
  class TripPlannerService
    class Error < StandardError; end

    MODEL = "gpt-6-luna"
    MAX_COMPLETION_TOKENS = 4000

    DURATION_LABELS = {
      "morning" => "午前のみ（目安：3〜4時間）",
      "afternoon" => "午後のみ（目安：4〜5時間）",
      "day_trip" => "日帰り・1日（目安：8〜10時間）"
    }.freeze

    BUDGET_LABELS = {
      3000 => "〜3,000円（目安：1,500〜3,000円／気軽にサクッと）",
      5000 => "3,000〜5,000円（定番お出かけ）",
      10_000 => "5,000〜10,000円（ちょっと贅沢・ランチやカフェ、体験を少しグレードアップ）",
      15_000 => "10,000〜15,000円以上（たっぷり満喫・ご褒美グルメや有料体験をしっかり組み込む）"
    }.freeze

    TRANSPORT_LABELS = {
      "public_transit" => "電車・バス",
      "car" => "車",
      "walk" => "徒歩"
    }.freeze

    COMPANION_LABELS = {
      "solo" => "ひとり旅",
      "couple" => "カップル・夫婦",
      "friends" => "友人と",
      "family" => "家族と"
    }.freeze

    def initialize(duration:, budget:, departure:, transport:, companion:, excluded_areas: [])
      @duration = duration.to_s
      @budget = budget.to_i
      @departure = departure.to_s.strip
      @transport = transport.to_s
      @companion = companion.to_s
      @excluded_areas = Array(excluded_areas).compact_blank
    end

    def call
      return mock_response if ENV["USE_MOCK_OPENAI"] == "true"

      response = client.chat(
        parameters: {
          model: MODEL,
          reasoning_effort: "low",
          response_format: { type: "json_object" },
          max_completion_tokens: MAX_COMPLETION_TOKENS,
          messages: [
            { role: "system", content: system_prompt },
            { role: "user", content: user_prompt }
          ]
        }
      )

      if response["error"].present?
        Rails.logger.error("[Openai::TripPlannerService] OpenAI Error: #{response['error']}")
        raise Error, "AIとの通信でエラーが発生しました（#{response.dig('error', 'message')}）"
      end

      content = response.dig("choices", 0, "message", "content")
      raise Error, "AIからの応答が空でした。" if content.blank?

      parsed = JSON.parse(content)
      validate_response!(parsed)
      parsed
    rescue Faraday::TimeoutError => e
      Rails.logger.error("[Openai::TripPlannerService] Timeout: #{e.message}")
      raise Error, "応答がタイムアウトしました。時間をおいて再度お試しください。"
    rescue Faraday::Error => e
      Rails.logger.error("[Openai::TripPlannerService] API Error: #{e.message}")
      raise Error, "旅行プランの生成中に通信エラーが発生しました。"
    rescue JSON::ParserError => e
      Rails.logger.error("[Openai::TripPlannerService] JSON Parse Error: #{e.message}")
      raise Error, "旅行プランの読み込みに失敗しました。もう一度お試しください。"
    end

    private

    def client
      @client ||= OpenAI::Client.new
    end

    def system_prompt
      <<~PROMPT
        あなたは日本の日帰り・短時間旅行に詳しい「しるべぇ駅長」の旅行プランナーです。
        ユーザーの5つの条件に基づき、実在する日本のエリア・スポットで構成された魅力的な旅行プランを3案提案してください。

        # ルール
        - 必ず有効なJSONのみを出力すること（前置きやマークダウン記号は不要）。
        - 3案はそれぞれ雰囲気や方向性が異なる提案にすること（例：王道観光、グルメ・カフェ、自然・癒やし）。
        - 出発地と交通手段、旅行時間に対して無理のない移動距離・スケジュールにすること。
        - 各プランのメインの観光・グルメ・体験スポットは3〜4箇所に絞ること。
        - メインスポットの前後に、発着地や移動の拠点（駅・出発・帰路）も spots 配列の項目として時系列に含めること。
          - 交通手段が「電車・バス」の場合：
            - 最初に「出発」（出発駅）、次に「駅」（現地最寄駅・運賃目安あり）を含めること。
            - 途中で電車やバスで別エリアへ移動する場合は、その乗換・最寄駅も「駅」として含めること。
            - 最後に「帰路」（現地最寄駅 → 出発駅・運賃目安あり）を含めること。
            - ※細かい発車時刻は書かず、所要時間の目安のみ記載すること。
          - 交通手段が「車」の場合：
            - 最初に「出発」（出発地を出発）、最後に「帰路」（出発地へ帰着）を含めること。
            - 駐車場やICなど重要な経由地があれば「移動」として含めてもよい。
          - 交通手段が「徒歩」の場合：
            - 自転車は使わず、徒歩のみで無理なく歩ける範囲のプランにすること。
            - 最初に「出発」（出発地を出発）、最後に「帰路」（出発地へ帰着）を含めること。
        - 各スポットの説明（description）は45文字以内で簡潔にすること（前の場所からの徒歩分数なども自然に含める）。
        - 実在する一般的なスポット名・駅名・エリア名を使うこと。
        - 金額はすべて「1人あたり」の目安で統一すること（移動の運賃や高速代・駐車場代の目安も記載。不要な場合は空文字 "" にする）。
        - プランの目安予算（estimated_budget）は、各スポットの目安金額の合計に、往復交通費やちょっとした飲食・お土産代を加えた現実的な金額にすること。
        - 金額はすべて「1人あたり」の目安で統一し、実際の相場より安く見積もらないこと（不要な場合は空文字 "" にする）。
        - 交通費（電車・バス運賃、高速代、駐車場代など）や各スポットの目安金額は、近年の値上げも考慮してやや高めに見積もり、100円単位で切り上げたキリの良い金額にすること（例：690円なら「片道約700円」、410円なら「片道約500円」）。
        - プランの目安予算（estimated_budget）は、各スポットの目安金額の合計に、往復交通費やちょっとした飲食・お土産代を加えた、少し余裕のある現実的な金額にすること。
        - 指定された予算帯にしっかり見合う内容にすること（例：5,000〜10,000円が選ばれたら、安すぎるプランにせず、ご当地グルメや有料施設・体験などを組み込んで指定の予算帯に収める）。

        # 出力JSONフォーマット
        {
          "plans": [
            {
              "title": "プランのキャッチコピー（20文字以内）",
              "area": "都道府県・エリア名（例：兵庫県 神戸・元町）",
              "summary": "プランの概要（60文字以内）",
              "estimated_budget": "目安予算（例：約4,500円）",
              "travel_time": "出発地からの移動目安（例：電車で約30分）",
              "spots": [
                {
                  "time": "09:30",
                  "name": "スポット名または駅名（例：大阪駅、元町駅、南京町）",
                  "estimated_cost": "目安金額（100円単位でやや高めに切り上げ。例：片道約700円、約1,500円、無料、または空文字）",
                  "category": "出発 / 駅 / 移動 / 帰路 / グルメ / 観光 / カフェ / 自然 / 体験 のいずれか",
                  "description": "移動の目安や見どころ・楽しみ方（45文字以内）"
                }
              ]
            }
          ]
        }
      PROMPT
    end

    def user_prompt
      <<~PROMPT
        以下の条件で旅行プランを3案作成してください。

        - 旅行時間: #{DURATION_LABELS.fetch(@duration, @duration)}
        - 予算: #{BUDGET_LABELS.fetch(@budget, "#{@budget}円")}
        - 出発地: #{@departure}
        - 交通手段: #{TRANSPORT_LABELS.fetch(@transport, @transport)}
        - 同行者: #{COMPANION_LABELS.fetch(@companion, @companion)}
        #{exclusion_prompt}
      PROMPT
    end

    def exclusion_prompt
      return "" if @excluded_areas.empty?

      <<~TEXT

        # 除外するエリア（重要）
        以下のエリアはすでに提案済みのため、絶対に選ばないでください。
        これらとは異なるエリア・雰囲気・切り口で、新しいプランを3案提案してください。
        - #{@excluded_areas.join("\n- ")}
      TEXT
    end

    def validate_response!(parsed)
      plans = parsed["plans"]
      return if plans.is_a?(Array) && plans.size == 3

      raise Error, "旅行プランの形式が正しくありませんでした。"
    end

    def mock_response
      {
        "plans" => [
          {
            "title" => "港町の異国情緒とカフェ巡り",
            "area" => "兵庫県 神戸・元町",
            "summary" => "#{@departure}から気軽に行ける、海辺の散策と人気ベーカリーを楽しむ王道コースです。",
            "estimated_budget" => "約4,200円",
            "travel_time" => "電車で約30分",
            "spots" => [
              { "time" => "09:20", "name" => @departure, "category" => "出発", "estimated_cost" => "", "description" => "JR神戸線などを利用して元町エリアへ出発！" },
              { "time" => "09:55", "name" => "元町駅", "category" => "駅", "estimated_cost" => "約410円", "description" => "電車で約30分。ここから徒歩で港町散策をスタート。" },
              { "time" => "10:00", "name" => "南京町", "category" => "グルメ", "estimated_cost" => "約1,500円", "description" => "元町駅から徒歩5分。熱々の豚まんや小籠包を食べ歩き。" },
              { "time" => "12:00", "name" => "メリケンパーク", "category" => "観光", "estimated_cost" => "無料", "description" => "南京町から徒歩10分。海風を感じながら港のシンボルを撮影。" },
              { "time" => "14:00", "name" => "旧居留地カフェ", "category" => "カフェ", "estimated_cost" => "約1,200円", "description" => "メリケンパークから徒歩12分。レトロな洋館で一息。" },
              { "time" => "15:40", "name" => "元町駅 → #{@departure}", "category" => "帰路", "estimated_cost" => "約410円", "description" => "電車で約30分。お土産を抱えて帰路へ。" }
            ]
          },
          {
            "title" => "古都の路地裏と抹茶スイーツ旅",
            "area" => "京都府 宇治",
            "summary" => "川沿いの穏やかな景色と本場の宇治茶グルメをのんびり味わう癒やし旅です。",
            "estimated_budget" => "約4,800円",
            "travel_time" => "電車で約50分",
            "spots" => [
              { "time" => "09:30", "name" => @departure, "category" => "出発", "estimated_cost" => "", "description" => "電車を乗り継いで宇治エリアへ出発！" },
              { "time" => "10:20", "name" => "宇治駅", "category" => "駅", "estimated_cost" => "約800円", "description" => "電車で約50分。宇治川の風を感じながら散策開始。" },
              { "time" => "10:30", "name" => "平等院鳳凰堂", "category" => "観光", "estimated_cost" => "約700円", "description" => "宇治駅から徒歩10分。池に映る優美な姿と庭園を鑑賞。" },
              { "time" => "12:30", "name" => "宇治橋通り商店街", "category" => "グルメ", "estimated_cost" => "約1,500円", "description" => "平等院から徒歩8分。茶そばランチで京都らしい味わいを堪能。" },
              { "time" => "14:30", "name" => "老舗茶舗の甘味処", "category" => "カフェ", "estimated_cost" => "約1,000円", "description" => "商店街から徒歩3分。濃厚な抹茶パフェで締めくくり。" },
              { "time" => "16:00", "name" => "宇治駅 → #{@departure}", "category" => "帰路", "estimated_cost" => "約800円", "description" => "電車で約50分。のんびり帰路につきます。" }
            ]
          },
          {
            "title" => "緑あふれる公園と絶品ランチ",
            "area" => "大阪府 箕面",
            "summary" => "自然の中でリフレッシュしながら、名物グルメも楽しめるアクティブコースです。",
            "estimated_budget" => "約3,500円",
            "travel_time" => "電車で約35分",
            "spots" => [
              { "time" => "09:15", "name" => @departure, "category" => "出発", "estimated_cost" => "", "description" => "阪急電車を利用して箕面方面へ出発！" },
              { "time" => "09:50", "name" => "箕面駅", "category" => "駅", "estimated_cost" => "約280円", "description" => "電車で約35分。駅前から滝道ハイキングをスタート。" },
              { "time" => "10:30", "name" => "箕面大滝", "category" => "自然", "estimated_cost" => "無料", "description" => "箕面駅から徒歩約40分。マイナスイオンたっぷりの大滝を満喫。" },
              { "time" => "12:30", "name" => "滝道沿いの古民家カフェ", "category" => "グルメ", "estimated_cost" => "約1,500円", "description" => "滝から徒歩20分。地元野菜の彩り豊かなランチプレート。" },
              { "time" => "14:30", "name" => "もみじの天ぷら専門店", "category" => "観光", "estimated_cost" => "約600円", "description" => "カフェから徒歩15分。揚げたてのご当地名物をお土産に。" },
              { "time" => "15:30", "name" => "箕面駅 → #{@departure}", "category" => "帰路", "estimated_cost" => "約280円", "description" => "電車で約35分。リフレッシュして帰宅。" }
            ]
          }
        ]
      }
    end
  end
end
