# frozen_string_literal: true

module PanoramicView
  # Evaluates policy-window SLO objectives against empirical values without
  # inventing targets when calibration-only or under-sampled.
  module SloEvaluator
    module_function

    def evaluate_window(values:, sample_count:, metric:, target: nil, minimum_samples: 30,
                        active: false, alert_enabled: false, sustain_windows: 3,
                        consecutive_prior_breaches: 0, prior_alert_active: false)
      effective_target = active ? target : nil
      state = if effective_target.nil?
                "calibration"
              elsif sample_count < minimum_samples
                "insufficient_data"
              elsif target_met?(values, metric, effective_target)
                "met"
              else
                "breached"
              end

      observed = aggregate(values, metric)
      sustain = [Integer(sustain_windows), 1].max
      alert_triggered = active && alert_enabled && state == "breached" &&
                        sample_count >= minimum_samples &&
                        (sustain == 1 || consecutive_prior_breaches >= sustain - 1)

      alert_state = if !active || !alert_enabled
                      "disabled"
                    elsif %w[insufficient_data calibration].include?(state)
                      "waiting_for_data"
                    elsif state != "breached"
                      "clear"
                    elsif alert_triggered || prior_alert_active
                      "active"
                    else
                      "sustaining"
                    end

      {
        state: state,
        alert_state: alert_state,
        alert_triggered: alert_triggered,
        sample_count: sample_count,
        observed_value: observed,
        target_value: effective_target
      }
    end

    def target_met?(values, metric, target)
      observed = aggregate(values, metric)
      return false if observed.nil?

      case metric.to_s
      when "checkpoint_duration_ms", "path_duration_ms", "queue_wait_ms", "handoff_latency_ms"
        observed <= target.to_f
      when "checkpoint_success_rate", "path_completion_rate"
        observed >= target.to_f
      else
        raise ArgumentError, "Unsupported SLO metric: #{metric}"
      end
    end

    def aggregate(values, metric)
      nums = Array(values).compact.map(&:to_f)
      return nil if nums.empty?

      case metric.to_s
      when "checkpoint_duration_ms", "path_duration_ms", "queue_wait_ms", "handoff_latency_ms"
        Calibration.distribution(nums).dig(:percentiles, :p95)
      when "checkpoint_success_rate", "path_completion_rate"
        (nums.sum / nums.size).round(2)
      else
        raise ArgumentError, "Unsupported SLO metric: #{metric}"
      end
    end
  end
end
