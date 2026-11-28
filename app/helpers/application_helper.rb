module ApplicationHelper
  def travel_time_icon(travel_time, transport: nil)
    text = travel_time.to_s
    return "🚶" if text.match?(/徒歩|歩/)
    return "🚃" if text.match?(/電車|バス|線|駅/)
    return "🚗" if text.match?(/車|ドライブ|高速/)

    case transport.to_s
    when "car"  then "🚗"
    when "walk" then "🚶"
    else "🚃"
    end
  end
end
