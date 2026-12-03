# frozen_string_literal: true

require 'capybara/selenium/driver'
require 'capybara/selenium/driver_specializations/chrome_driver'

# Chrome 158 rejects the "*" origin Capybara 3.40 uses to clear cookies between examples
# (https://www.redmine.org/issues/44809). Clear them through Network instead until Capybara fixes it.
module ChromeCookieReset
  private

  def execute_cdp(cmd, params = {})
    return super('Network.clearBrowserCookies') if cmd == 'Storage.clearDataForOrigin' && params[:origin] == '*'

    super
  end
end

Capybara::Selenium::Driver::ChromeDriver.prepend(ChromeCookieReset)
