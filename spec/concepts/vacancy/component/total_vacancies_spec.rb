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
end
