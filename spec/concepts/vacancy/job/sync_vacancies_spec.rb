# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Vacancy::Job::SyncVacancies, type: :job do
  it 'warms the bank cache after the run' do
    allow(Vacancy::Operation::SyncVacancies).to receive(:call)

    expect { described_class.perform_now(descriptions_only: true) }.to have_enqueued_job(Vacancy::Job::WarmBankCache)
    expect(Vacancy::Operation::SyncVacancies).to have_received(:call).with(descriptions_only: true)
  end

  it 'warms it after a failed run too, and still fails' do
    allow(Vacancy::Operation::SyncVacancies).to receive(:call).and_raise('no proxies')

    expect { expect { described_class.perform_now }.to raise_error('no proxies') }
      .to have_enqueued_job(Vacancy::Job::WarmBankCache)
  end
end
