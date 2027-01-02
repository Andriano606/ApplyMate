require 'rails_helper'

RSpec.describe Vacancy::Component::SearchBar, type: :component do
  def render_count(count)
    with_request_url('/vacancies') { render_inline(described_class.new(count:)) }
  end

  {
    262_401 => 'Знайдено 262 401 вакансію',
    82_403  => 'Знайдено 82 403 вакансії',
    170_650 => 'Знайдено 170 650 вакансій',
    0       => 'Знайдено 0 вакансій'
  }.each do |count, text|
    it "writes «#{text}» for #{count}" do
      render_count(count)

      expect(page).to have_css('p', exact_text: text)
    end
  end

  it 'separates the thousands the English way in English' do
    I18n.with_locale(:en) { render_count(262_401) }

    expect(page).to have_css('p', exact_text: 'Found 262,401 vacancies')
  end
end
