# frozen_string_literal: true

# Allow chaining negative expectations with `.and`, so that a single request
# can be checked against multiple side effects in one example:
#   expect { req }.to not_change(User, :count).and(not_change { user.reload.status })
RSpec::Matchers.define_negated_matcher :not_change, :change
