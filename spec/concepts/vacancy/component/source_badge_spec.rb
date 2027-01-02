# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Vacancy::Component::SourceBadge, type: :component do
  def badge_classes(scraper)
    render_inline(described_class.new(source: build(:source, name: 'Board', scraper:)))
    page.find('span', text: 'Board')[:class]
  end

  it 'gives every source a colour of its own' do
    classes = Source::SCRAPERS.map { |scraper| badge_classes(scraper) }

    expect(classes.uniq.size).to eq(Source::SCRAPERS.size)
    expect(classes).to all(match(/\bbg-\w+-100 text-\w+-800 dark:bg-\w+-900 dark:text-\w+-200\b/))
  end

  it 'keeps the colour when the source is renamed' do
    render_inline(described_class.new(source: build(:source, name: 'Renamed', scraper: 'ApplyMate::Scraper::Dou')))

    expect(page).to have_css('span.bg-sky-100', text: 'Renamed')
  end

  it 'falls back to gray for a source without a colour' do
    expect(badge_classes('ApplyMate::Scraper::Unknown')).to include('bg-gray-100')
  end

  describe 'where a vacancy is shown' do
    let(:source) { create(:source, name: 'Board', scraper: 'ApplyMate::Scraper::Wellfound') }
    let(:vacancy) { create(:vacancy, source:) }

    [ Vacancy::Component::Card, Vacancy::Component::Show ].each do |component|
      it "has the source's colour in #{component}" do
        with_request_url('/') { render_inline(component.new(vacancy:)) }

        expect(page).to have_css('span.bg-violet-100', text: 'Board')
      end
    end
  end
end
