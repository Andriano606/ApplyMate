# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Vacancy::Component::TotalVacancies, type: :component do
  it 'gives a logo its proportions, so the row does not move when the picture loads' do
    create(:source, name: 'Dou').logo.blob.update!(metadata: { width: 1600, height: 581, analyzed: true })

    render_inline(described_class.new)

    expect(page).to have_css('img[alt="Dou"][width="1600"][height="581"]')
  end

  it 'renders a logo that has not been analyzed yet without them' do
    create(:source, name: 'Dou').logo.blob.update!(metadata: {})

    render_inline(described_class.new)

    expect(page).to have_css('img[alt="Dou"]:not([width])')
  end

  it 'separates the thousands in the total and next to each source' do
    counts = { create(:source, name: 'Robota.ua').id => 82_403, create(:source, name: 'Djinni').id => 3_965 }
    allow(Vacancy::Operation::CountBySource).to receive(:call).and_return(ApplyMate::Operation::Struct.new(model: counts))

    render_inline(described_class.new)

    expect(page).to have_css('span.whitespace-nowrap', exact_text: '86 368')
    expect(page).to have_css('a span.whitespace-nowrap', exact_text: '82 403')
    expect(page).to have_css('a span.whitespace-nowrap', exact_text: '3 965')
  end
end
