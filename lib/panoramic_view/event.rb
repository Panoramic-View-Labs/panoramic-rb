# frozen_string_literal: true

require "fileutils"
require "json"
require "securerandom"
require "time"

module PanoramicView
  SCHEMA_VERSION_V1 = "panoramic.event.v1"

  class ValidationError < StandardError; end

  # Builds, validates, and emits panoramic.event.v1 envelopes.
  module Event
    module_function

    def build(attrs)
      now = Time.now.utc
      raw = stringify_keys(attrs)
      event = {
        "schema_version" => SCHEMA_VERSION_V1,
        "observation_id" => raw["observation_id"] || SecureRandom.uuid,
        "observed_at" => raw["observed_at"] || now.iso8601(6),
        "attempt" => raw["attempt"] || 1
      }.merge(raw)
      event["schema_version"] = SCHEMA_VERSION_V1
      compact_nils(event)
    end

    def validate!(event)
      ev = stringify_keys(event)
      errors = []
      errors << "schema_version must be #{SCHEMA_VERSION_V1}" unless ev["schema_version"] == SCHEMA_VERSION_V1

      %w[observation_id observed_at journey_id run_id workflow_id flow_id checkpoint_id outcome].each do |key|
        errors << "#{key} is required" if ev[key].to_s.strip.empty?
      end
      service = ev["service"]
      errors << "service.name is required" unless service.is_a?(Hash) && !service["name"].to_s.strip.empty?

      errors << "cohort must be operational or control" unless Semconv::PANORAMIC_COHORT_VALUES.include?(ev["cohort"])

      if (boundary = ev["boundary"]) && !(boundary.is_a?(Hash) && Semconv::PANORAMIC_BOUNDARY_ROLE_VALUES.include?(boundary["role"]))
        errors << "boundary.role is invalid"
      end

      if (gate = ev["gate"])
        errors << "gate.gate_id is required" unless gate.is_a?(Hash) && !gate["gate_id"].to_s.strip.empty?
        unless gate.is_a?(Hash) && Semconv::PANORAMIC_GATE_DISPOSITION_VALUES.include?(gate["disposition"])
          errors << "gate.disposition is invalid"
        end
      end

      if (timing = ev["timing"]).is_a?(Hash)
        timing.each do |k, v|
          errors << "timing.#{k} must be non-negative" if v.is_a?(Numeric) && v.negative?
        end
      end

      raise ValidationError, errors.join("; ") unless errors.empty?

      ev
    end

    # Returns only low-cardinality metric-safe attributes.
    def metric_labels(event)
      ev = stringify_keys(event)
      candidates = {
        Semconv::PANORAMIC_WORKFLOW_ID => ev["workflow_id"],
        Semconv::PANORAMIC_FLOW_ID => ev["flow_id"],
        Semconv::PANORAMIC_COHORT => ev["cohort"],
        Semconv::PANORAMIC_CHECKPOINT_ID => ev["checkpoint_id"],
        Semconv::PANORAMIC_OUTCOME => ev["outcome"],
        Semconv::PANORAMIC_STAGE => ev["stage"],
        Semconv::PANORAMIC_COMPONENT => ev["component"],
        Semconv::PANORAMIC_SURFACE => ev["surface"],
        Semconv::PANORAMIC_BOUNDARY_ROLE => ev.dig("boundary", "role"),
        Semconv::PANORAMIC_GATE_ID => ev.dig("gate", "gate_id"),
        Semconv::PANORAMIC_GATE_DISPOSITION => ev.dig("gate", "disposition")
      }
      candidates.select { |k, v| Semconv::METRIC_SAFE_ATTRIBUTES.include?(k) && !v.to_s.empty? }
    end

    def stringify_keys(obj)
      case obj
      when Hash
        obj.each_with_object({}) { |(k, v), out| out[k.to_s] = stringify_keys(v) }
      when Array
        obj.map { |v| stringify_keys(v) }
      else
        obj
      end
    end

    def compact_nils(hash)
      hash.each_with_object({}) do |(k, v), out|
        next if v.nil?

        out[k] = v.is_a?(Hash) ? compact_nils(v) : v
      end
    end
  end

  # Thread-safe append-only JSONL sink.
  class JsonlSink
    attr_reader :path

    def self.from_env(env = ENV)
      target = env["PANORAMIC_SINK"].to_s.strip
      target = env["ZDOTS_APP_LOG"].to_s.strip if target.empty?
      target.empty? ? nil : new(target)
    end

    def initialize(path)
      @path = path.to_s
      @mutex = Mutex.new
    end

    def emit(event)
      validated = Event.validate!(Event.build(event))
      line = "#{JSON.generate(validated)}\n"
      @mutex.synchronize do
        FileUtils.mkdir_p(File.dirname(@path))
        File.open(@path, "a") { |f| f.write(line) }
      end
      validated
    end
  end
end
