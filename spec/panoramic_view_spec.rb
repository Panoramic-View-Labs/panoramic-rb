# frozen_string_literal: true

require "json"
require "open3"
require "tmpdir"
require_relative "../lib/panoramic_view"
require_relative "../lib/panoramic_view/active_record_append_only"

RSpec.describe PanoramicView do
  describe PanoramicView::Event do
    let(:valid_attrs) do
      {
        journey_id: "0194f1c0-0000-7000-8000-000000000010",
        run_id: "0194f1c0-0000-7000-8000-000000000020",
        correlation_id: "0194f1c0-0000-7000-8000-000000000030",
        workflow_id: "media-publication",
        flow_id: "media-enrichment.v1",
        cohort: "operational",
        checkpoint_id: "ztranscribe_path_a",
        stage: "enrichment",
        outcome: "ok",
        boundary: { pair_id: "pair-42", role: "checkpoint" },
        gate: { gate_id: "confidence_gate", disposition: "continued" },
        timing: { duration_ms: 142.5, queue_wait_ms: 8.0 },
        service: { name: "media-pipeline", namespace: "just3ws", environment: "local" }
      }
    end

    it "builds valid panoramic.event.v1 records and strips high-cardinality metric labels" do
      ev = described_class.validate!(described_class.build(valid_attrs))
      expect(ev["schema_version"]).to eq("panoramic.event.v1")
      expect(ev["attempt"]).to eq(1)

      labels = described_class.metric_labels(ev)
      expect(labels[PanoramicView::Semconv::PANORAMIC_WORKFLOW_ID]).to eq("media-publication")
      expect(labels[PanoramicView::Semconv::PANORAMIC_COHORT]).to eq("operational")
      expect(labels).not_to have_key(PanoramicView::Semconv::PANORAMIC_JOURNEY_ID)
      expect(labels).not_to have_key(PanoramicView::Semconv::PANORAMIC_RUN_ID)
      expect(labels).not_to have_key(PanoramicView::Semconv::PANORAMIC_CORRELATION_ID)

      schema_path = File.expand_path("../../spec/schemas/panoramic.event.v1.schema.json", __dir__)
      spec_dir = File.expand_path("../../spec", __dir__)
      if File.exist?(schema_path)
        py_validate = [
          "import json,sys,jsonschema;",
          "s=json.load(open(sys.argv[1]));",
          "jsonschema.Draft202012Validator(s, format_checker=jsonschema.FormatChecker()).validate(json.loads(sys.stdin.read()))"
        ].join(" ")
        _out, err, status = Open3.capture3(
          "uv", "run", "--project", spec_dir, "--quiet", "python", "-c", py_validate, schema_path,
          stdin_data: JSON.generate(ev)
        )
        expect(status.success?).to be(true), err
      end
    end

    it "rejects invalid cohort and negative timing" do
      bad = described_class.build(valid_attrs.merge(cohort: "bogus", timing: { duration_ms: -1 }))
      expect { described_class.validate!(bad) }.to raise_error(PanoramicView::ValidationError, /cohort/)
    end
  end

  describe PanoramicView::JsonlSink do
    it "appends validated JSONL lines to disk" do
      Dir.mktmpdir do |dir|
        path = File.join(dir, "nested", "panoramic.jsonl")
        sink = described_class.new(path)
        sink.emit(
          journey_id: "j-1",
          run_id: "r-1",
          workflow_id: "wf",
          flow_id: "wf.v1",
          cohort: "operational",
          checkpoint_id: "cp",
          outcome: "ok",
          service: { name: "ztranscribe" }
        )
        lines = File.readlines(path, chomp: true)
        expect(lines.size).to eq(1)
        expect(JSON.parse(lines.first)["journey_id"]).to eq("j-1")
      end
    end
  end

  describe PanoramicView::Carrier do
    it "round-trips ENV and HTTP headers" do
      carrier = described_class.new(
        journey_id: "j-1",
        run_id: "r-1",
        correlation_id: "c-1",
        workflow_id: "wf",
        flow_id: "wf.v1",
        cohort: "control",
        traceparent: "00-4bf92f3577b34da6a3ce929d0e0e4736-00f067aa0ba902b7-01"
      )
      from_env = described_class.from_env(carrier.to_env)
      from_hdr = described_class.from_headers(carrier.inject_headers)
      expect(from_env.to_env).to eq(carrier.to_env)
      expect(from_hdr.to_env).to eq(carrier.to_env)
    end
  end

  describe PanoramicView::Calibration do
    it "isolates operational and control cohorts and computes empirical percentiles" do
      events = [
        { journey_id: "j1", run_id: "r1", workflow_id: "wf", flow_id: "wf.v1", cohort: "operational", checkpoint_id: "step", outcome: "ok",
          timing: { duration_ms: 100 } },
        { journey_id: "j2", run_id: "r2", workflow_id: "wf", flow_id: "wf.v1", cohort: "operational", checkpoint_id: "step", outcome: "ok",
          timing: { duration_ms: 200 } },
        { journey_id: "jc", run_id: "rc", workflow_id: "wf", flow_id: "wf.v1", cohort: "control", checkpoint_id: "step", outcome: "ok",
          timing: { duration_ms: 99_999 } }
      ]
      summary = described_class.summarize_events(events, workflow_id: "wf", flow_id: "wf.v1", cohort: "operational")
      expect(summary[:run_count]).to eq(2)
      cp = summary[:checkpoints].first
      expect(cp[:duration][:percentiles][:p50]).to eq(150.0)
      expect(cp[:duration][:max]).to eq(200.0)
    end
  end

  describe PanoramicView::SloEvaluator do
    it "enforces calibration, minimum_samples, and sustain windows before alerting" do
      cal = described_class.evaluate_window(values: [100], sample_count: 1, metric: "checkpoint_duration_ms", target: 200, active: false)
      expect(cal[:state]).to eq("calibration")
      expect(cal[:alert_state]).to eq("disabled")

      sparse = described_class.evaluate_window(values: [500], sample_count: 5, metric: "checkpoint_duration_ms", target: 200,
                                               minimum_samples: 30, active: true, alert_enabled: true)
      expect(sparse[:state]).to eq("insufficient_data")
      expect(sparse[:alert_state]).to eq("waiting_for_data")

      breach = described_class.evaluate_window(
        values: Array.new(30, 500),
        sample_count: 30,
        metric: "checkpoint_duration_ms",
        target: 200,
        minimum_samples: 30,
        active: true,
        alert_enabled: true,
        sustain_windows: 3,
        consecutive_prior_breaches: 2
      )
      expect(breach[:state]).to eq("breached")
      expect(breach[:alert_state]).to eq("active")
      expect(breach[:alert_triggered]).to be(true)
    end
  end

  describe PanoramicView::ActiveRecordAppendOnly do
    it "wires before_update and before_destroy callbacks that raise ActiveRecord::ReadOnlyRecord" do
      stub_const("ActiveRecord", Module.new)
      stub_const("ActiveRecord::ReadOnlyRecord", Class.new(StandardError))
      klass = Class.new do
        @callbacks = []
        class << self
          attr_reader :callbacks

          def before_update(sym) = @callbacks << [:update, sym]
          def before_destroy(sym) = @callbacks << [:destroy, sym]
        end
        include PanoramicView::ActiveRecordAppendOnly
      end
      expect(klass.callbacks).to eq([%i[update prevent_panoramic_mutation], %i[destroy prevent_panoramic_mutation]])
      expect { klass.new.send(:prevent_panoramic_mutation) }.to raise_error(ActiveRecord::ReadOnlyRecord)
    end
  end

  describe PanoramicView::Narrative do
    it "evaluates aligned vs broken_promise runs with explicit assumptions" do
      contract = {
        stated_purpose: "Carry uploads cleanly to publication.",
        promise: "Close ingress pairs 1:1.",
        assumptions: ["Daily YouTube quota > 501 units"],
        acceptable_interrupts: ["quota_hold"]
      }
      aligned = described_class.evaluate_tension(
        contract,
        [
          { journey_id: "j1", checkpoint_id: "in", outcome: "ok", boundary: { pair_id: "p1", role: "ingress" } },
          { journey_id: "j1", checkpoint_id: "out", outcome: "ok", boundary: { pair_id: "p1", role: "egress" } }
        ]
      )
      expect(aligned[:tension]).to eq("aligned")
      expect(aligned[:assumptions]).to eq(["Daily YouTube quota > 501 units"])

      broken = described_class.evaluate_tension(
        contract,
        [{ journey_id: "j2", checkpoint_id: "in", outcome: "ok", boundary: { pair_id: "p2", role: "ingress" } }]
      )
      expect(broken[:tension]).to eq("broken_promise")
    end
  end
end
