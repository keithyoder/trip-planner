# frozen_string_literal: true

require 'test_helper'

class DashboardEnginePanelTest < ActiveSupport::TestCase
  setup { TelemetryLog.delete_all }

  def log(ago: 0.seconds, device: 'pi', **data)
    at = Time.current - ago
    TelemetryLog.create!(mongo_id: SecureRandom.hex, timestamp: at,
                         data: { device: device, obd_rpm: 1850, obd_coolant_temp: 80, obd_engine_load: 42.4,
                                 obd_battery_voltage: 12.5 }.merge(data))
  end

  def panel(at: Time.current, locale: :pt)
    Dashboard::EnginePanel.new(at: at, locale: locale).as_json
  end

  test 'shows the Pi readings, with the battery reading corrected' do
    log(ago: 5.seconds)
    log(device: 'keith', obd_rpm: nil)

    assert_equal({ coolant: { value: 80, unit: '°C', level: :normal }, battery: { value: 13.5, low: false },
                   rpm: 1850, load: 42 }, panel)
  end

  test 'flags a hot engine and a battery that is not charging' do
    log(obd_coolant_temp: 109, obd_battery_voltage: 11.8)

    assert_equal :very_hot, panel[:coolant][:level]
    assert panel[:battery][:low]
    assert_equal '°F', panel(locale: :en)[:coolant][:unit]
  end

  test 'is empty with the engine off, or for an old log' do
    log(obd_rpm: 0)
    assert_nil panel

    log(ago: 1.hour)
    assert_nil panel(at: 1.hour.ago + 1.second)
  end
end

# The words the block's script reads from its data attributes.
class DashboardEnginePanelViewTest < ActionDispatch::IntegrationTest
  test 'the side bar has the engine block in every language' do
    sign_in users(:keith)

    { en: 'Engine off', pt: 'Motor desligado', es: 'Motor apagado' }.each do |locale, off|
      cookies[:locale] = locale.to_s
      get dashboard_path

      assert_select '#engine-panel[data-off=?]', off
      assert_select '#engine-panel .engine-tile', 4
      assert_select '.translation_missing', 0
    end
  end
end
