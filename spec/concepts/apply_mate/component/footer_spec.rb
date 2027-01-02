# frozen_string_literal: true

require 'rails_helper'

RSpec.describe ApplyMate::Component::Footer, type: :component do
  it 'shows the name with the current year' do
    travel_to(Time.zone.local(2031, 5, 1)) { render_inline(described_class.new) }

    expect(page).to have_css('footer', text: 'ApplyMate · 2031')
  end

  # A hover would load the page and mark the viewer's replies read.
  it 'links to the feedback page without prefetching it' do
    render_inline(described_class.new)

    expect(page).to have_css("footer a[href='/feedbacks'][data-turbo-prefetch='false']", text: I18n.t('navbar.feedbacks'))
  end
end
