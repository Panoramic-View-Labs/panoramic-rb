# frozen_string_literal: true

Gem::Specification.new do |spec|
  spec.name = "panoramic_view"
  spec.version = "0.1.0"
  spec.authors = ["Mike Hall"]
  spec.email = ["mike@just3ws.com"]

  spec.summary = "Thin Ruby and Rails adapters for Panoramic View"
  spec.description = "OTel-inspired semantic conventions, panoramic.event.v1 emitter, " \
                     "cohort-isolated calibration, SLO evaluator, and append-only Rails guard."
  spec.homepage = "https://github.com/Panoramic-View-Labs/panoramic-rb"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 3.3"

  spec.files = Dir["lib/**/*.rb", "README.md", "LICENSE"]
  spec.require_paths = ["lib"]
  spec.metadata["rubygems_mfa_required"] = "true"
end
