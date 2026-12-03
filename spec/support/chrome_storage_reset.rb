# frozen_string_literal: true

# Capybara 3.40 resets Chrome by clearing storage for the origin "*", which Chrome 158
# rejects ("* is not a valid URL"), failing every browser example in its after hook.
# Clear the cookies through CDP instead, as Capybara itself does when CDP is unavailable.
module ChromeStorageReset
  private

  def execute_cdp(cmd, params = {})
    return super unless cmd == 'Storage.clearDataForOrigin' && params[:origin] == '*'

    super('Network.clearBrowserCookies')
  end
end

Capybara::Selenium::Driver::ChromeDriver.prepend(ChromeStorageReset)
