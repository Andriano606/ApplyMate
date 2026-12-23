# frozen_string_literal: true

# The test cache is a null_store; examples about caching itself need one that keeps entries.
RSpec.shared_context 'with memory cache' do
  before { allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new) }
end
