# frozen_string_literal: true

module PanoramicView
  # Propagates Panoramic identities across ENV, subprocesses, and HTTP headers.
  class Carrier
    ENV_KEYS = {
      journey_id: "PANORAMIC_JOURNEY_ID",
      run_id: "PANORAMIC_RUN_ID",
      correlation_id: "PANORAMIC_CORRELATION_ID",
      workflow_id: "PANORAMIC_WORKFLOW_ID",
      flow_id: "PANORAMIC_FLOW_ID",
      cohort: "PANORAMIC_COHORT",
      traceparent: "TRACEPARENT"
    }.freeze

    HEADER_KEYS = {
      journey_id: "X-Panoramic-Journey-ID",
      run_id: "X-Panoramic-Run-ID",
      correlation_id: "X-Panoramic-Correlation-ID",
      workflow_id: "X-Panoramic-Workflow-ID",
      flow_id: "X-Panoramic-Flow-ID",
      cohort: "X-Panoramic-Cohort",
      traceparent: "traceparent"
    }.freeze

    attr_reader :journey_id, :run_id, :correlation_id, :workflow_id, :flow_id, :cohort, :traceparent

    def self.from_env(env = ENV)
      vals = ENV_KEYS.transform_values { |k| clean(env[k]) }
      vals[:traceparent] ||= clean(env["traceparent"])
      new(**vals)
    end

    def self.from_headers(headers)
      downcased = headers.transform_keys { |k| k.to_s.downcase }
      vals = HEADER_KEYS.transform_values { |k| clean(downcased[k.downcase]) }
      new(**vals)
    end

    def self.clean(value)
      trimmed = value.to_s.strip
      trimmed.empty? ? nil : trimmed
    end

    def initialize(journey_id: nil, run_id: nil, correlation_id: nil, workflow_id: nil, flow_id: nil, cohort: nil, traceparent: nil)
      @journey_id = self.class.clean(journey_id)
      @run_id = self.class.clean(run_id)
      @correlation_id = self.class.clean(correlation_id)
      @workflow_id = self.class.clean(workflow_id)
      @flow_id = self.class.clean(flow_id)
      @cohort = %w[operational control].include?(cohort) ? cohort : nil
      @traceparent = self.class.clean(traceparent)
    end

    def to_env
      ENV_KEYS.each_with_object({}) do |(attr, key), out|
        val = public_send(attr)
        out[key] = val if val
      end
    end

    def inject_headers(headers = {})
      HEADER_KEYS.each do |attr, key|
        val = public_send(attr)
        headers[key] = val if val
      end
      headers
    end

    def apply_to_event(attrs)
      out = Event.stringify_keys(attrs)
      out["journey_id"] ||= journey_id
      out["run_id"] ||= run_id
      out["correlation_id"] ||= correlation_id if correlation_id
      out["workflow_id"] ||= workflow_id
      out["flow_id"] ||= flow_id
      out["cohort"] ||= cohort
      if traceparent
        out["otel"] ||= {}
        out["otel"]["traceparent"] ||= traceparent
      end
      out
    end
  end
end
