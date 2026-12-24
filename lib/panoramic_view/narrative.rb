# frozen_string_literal: true

module PanoramicView
  # Evaluates stated panoramic.catalog.v1 narrative contracts against observed events.
  module Narrative
    module_function

    def evaluate_tension(contract, events, wait_alert_ms: 5000.0)
      c = Event.stringify_keys(contract || {})
      if c["stated_purpose"].to_s.strip.empty? || c["promise"].to_s.strip.empty?
        return {
          tension: "unknown",
          headline: "No stated narrative contract linked",
          observed_summary: "Observed #{events.length} event(s), without a complete stated_purpose and promise."
        }
      end

      if events.empty?
        return {
          tension: "unknown",
          headline: "NO DATA to test stated promise",
          observed_summary: "Stated promise '#{c['promise']}' has 0 observed events."
        }
      end

      open_pairs = {}
      closed_pairs = {}
      error_count = 0
      max_wait_ms = 0.0

      events.each do |raw|
        ev = Event.stringify_keys(raw)
        boundary = ev["boundary"].is_a?(Hash) ? ev["boundary"] : {}
        pair_id = (boundary["pair_id"] || ev["pair_id"]).to_s.strip
        role = (boundary["role"] || ev["role"]).to_s.strip
        unless pair_id.empty?
          if role == "ingress" && !closed_pairs[pair_id]
            open_pairs[pair_id] = ev["checkpoint_id"].to_s
          elsif %w[egress error interrupt].include?(role)
            closed_pairs[pair_id] = true
            open_pairs.delete(pair_id)
          end
        end
        error_count += 1 if %w[error interrupt].include?(role) || %w[failed error].include?(ev["outcome"].to_s)
        wait_val = ev.dig("timing", "queue_wait_ms")
        max_wait_ms = wait_val.to_f if wait_val.is_a?(Numeric) && wait_val.to_f > max_wait_ms
      end

      assumptions = Array(c["assumptions"])
      if !open_pairs.empty?
        {
          tension: "broken_promise",
          headline: "Broken Promise: #{open_pairs.size} open boundary pair(s)",
          observed_summary: "#{open_pairs.size} seam(s) opened ingress without closure; closed=#{closed_pairs.size}.",
          assumptions: assumptions
        }
      elsif error_count.positive?
        allowed = Array(c["acceptable_interrupts"]).join(", ")
        {
          tension: "broken_promise",
          headline: "Explicit Interrupt / Error (#{error_count} event(s))",
          observed_summary: "Acceptable interrupts: #{allowed.empty? ? 'none' : allowed}.",
          assumptions: assumptions
        }
      elsif max_wait_ms > wait_alert_ms
        {
          tension: "unaccounted_delay",
          headline: "Unaccounted Delay: queue wait reached #{max_wait_ms.round} ms",
          observed_summary: "All #{closed_pairs.size} pair(s) closed, yet queue wait exceeded #{wait_alert_ms.round} ms.",
          assumptions: assumptions
        }
      else
        {
          tension: "aligned",
          headline: "Aligned: #{closed_pairs.size} closed pair(s) fulfill stated promise",
          observed_summary: "Zero open seams across #{events.size} event(s); assumptions intact (#{assumptions.size}).",
          assumptions: assumptions
        }
      end
    end
  end
end
