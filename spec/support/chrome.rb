# frozen_string_literal: true

require 'selenium-webdriver'

# CI drives the Chrome it installs, not whichever one the runner image ships.
Selenium::WebDriver::Chrome.path = ENV['CHROME_PATH'] if ENV['CHROME_PATH']
