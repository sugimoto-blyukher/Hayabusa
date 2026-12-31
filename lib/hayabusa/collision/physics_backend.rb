# frozen_string_literal: true

module Hayabusa
  module Collision
    # Abstract skeleton for future external physics backend integration.
    # MVP does not load any external physics engine.
    class PhysicsBackend
      def create_body(_desc = nil)
        raise NotImplementedError, "#{self.class}#create_body must be implemented"
      end

      def destroy_body(_body_id)
        raise NotImplementedError, "#{self.class}#destroy_body must be implemented"
      end

      def step(_dt)
        raise NotImplementedError, "#{self.class}#step must be implemented"
      end

      def set_transform(_body_id, _transform)
        raise NotImplementedError, "#{self.class}#set_transform must be implemented"
      end

      def get_transform(_body_id)
        raise NotImplementedError, "#{self.class}#get_transform must be implemented"
      end

      def query(_shape_or_ray, _options = {})
        raise NotImplementedError, "#{self.class}#query must be implemented"
      end

      def contacts
        raise NotImplementedError, "#{self.class}#contacts must be implemented"
      end
    end
  end
end
