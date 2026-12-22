# frozen_string_literal: true

module PanoramicView
  # Empirical, cohort-isolated calibration statistics (no normal-distribution assumptions).
  module Calibration
    RUN_CLASSES = %w[operational control].freeze
    PERCENTILES = { p50: 0.50, p90: 0.90, p95: 0.95, p99: 0.99 }.freeze

    module_function

    def validate_cohort!(cohort)
      raise ArgumentError, "Unknown cohort: #{cohort.inspect}" unless RUN_CLASSES.include?(cohort)
    end

    def distribution(values)
      sorted = Array(values).compact.map(&:to_f).sort
      return { sample_count: 0 } if sorted.empty?

      {
        sample_count: sorted.length,
        min: sorted.first.round(2),
        max: sorted.last.round(2),
        mean: (sorted.sum / sorted.length).round(2),
        percentiles: PERCENTILES.transform_values { |q| percentile(sorted, q).round(2) }
      }
    end

    def percentile(sorted, quantile)
      return sorted.first if sorted.length == 1

      position = quantile * (sorted.length - 1)
      lower = position.floor
      upper = position.ceil
      sorted[lower] + ((sorted[upper] - sorted[lower]) * (position - lower))
    end

    # Summarizes panoramic.event.v1 hashes filtered strictly to a single cohort.
    def summarize_events(events, workflow_id:, flow_id: nil, cohort: "operational")
      validate_cohort!(cohort)

      filtered = events.map { |e| Event.stringify_keys(e) }.select do |ev|
        ev["cohort"] == cohort &&
          ev["workflow_id"] == workflow_id &&
          (flow_id.nil? || ev["flow_id"] == flow_id)
      end

      grouped = filtered.group_by { |ev| ev["checkpoint_id"] }
      checkpoints = grouped.keys.sort.map do |cid|
        rows = grouped[cid]
        outcomes = Hash.new(0)
        durations = []
        waits = []
        markers = []
        handoffs = []

        rows.each do |ev|
          outcomes[ev["outcome"]] += 1
          timing = ev["timing"] || {}
          durations << timing["duration_ms"] unless timing["duration_ms"].nil?
          waits << timing["queue_wait_ms"] unless timing["queue_wait_ms"].nil?
          markers << timing["time_since_previous_ms"] unless timing["time_since_previous_ms"].nil?
          handoffs << timing["handoff_latency_ms"] unless timing["handoff_latency_ms"].nil?
        end

        {
          checkpoint_id: cid,
          observation_count: rows.size,
          duration: distribution(durations),
          queue_wait: distribution(waits),
          inter_marker_latency: distribution(markers),
          handoff_latency: distribution(handoffs),
          outcomes: outcomes
        }
      end

      {
        workflow_id: workflow_id,
        flow_id: flow_id,
        cohort: cohort,
        run_count: filtered.map { |ev| ev["run_id"] }.uniq.size,
        journey_count: filtered.map { |ev| ev["journey_id"] }.uniq.size,
        checkpoints: checkpoints
      }
    end
  end
end
