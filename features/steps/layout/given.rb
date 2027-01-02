# The size of the page itself: a headless window is never narrower than 500px. Undone after the scenario.
Given('the window is {int} by {int}') do |width, height|
  page.driver.browser.execute_cdp('Emulation.setDeviceMetricsOverride',
                                  width:, height:, deviceScaleFactor: 1, mobile: false)
end

After do
  page.driver.browser.execute_cdp('Emulation.clearDeviceMetricsOverride')
end
