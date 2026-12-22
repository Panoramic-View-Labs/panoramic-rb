# frozen_string_literal: true

module PanoramicView
  module Rails
    # Include in ActiveRecord models storing append-only Panoramic evidence.
    module AppendOnly
      def self.included(base)
        base.before_update :prevent_panoramic_mutation
        base.before_destroy :prevent_panoramic_mutation
      end

      private

      def prevent_panoramic_mutation
        raise ActiveRecord::ReadOnlyRecord, "#{self.class.name} records are append-only Panoramic evidence"
      end
    end
  end
end
