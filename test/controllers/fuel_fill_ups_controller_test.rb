# frozen_string_literal: true

require 'test_helper'

class FuelFillUpsControllerTest < ActionDispatch::IntegrationTest
  setup do
    cookies[:locale] = 'en'
    sign_in users(:keith)
  end

  def params(**changes)
    { fuel_fill_up: { filled_at: 1.hour.ago.strftime('%Y-%m-%dT%H:%M'), litres: '41.5',
                      full_tank: '1', fuel_type: 'gasoline' }.merge(changes) }
  end

  test 'logs a fill-up typed with a decimal comma' do
    assert_difference 'Fuel::FillUp.count', 1 do
      post fuel_fill_ups_path, params: params(litres: '41,5', fuel_type: 'ethanol', full_tank: '0')
    end

    fill_up = Fuel::FillUp.last
    assert_equal BigDecimal('41.5'), fill_up.litres
    assert_predicate fill_up, :ethanol?
    assert_not fill_up.full_tank
    assert_redirected_to fuel_fill_ups_path
  end

  test 'refuses a slipped decimal point, text and a future time' do
    [{ litres: '415' }, { litres: 'abc' }, { filled_at: 1.day.from_now.strftime('%Y-%m-%dT%H:%M') }].each do |bad|
      assert_no_difference('Fuel::FillUp.count') { post fuel_fill_ups_path, params: params(**bad) }
      assert_response :unprocessable_content
    end
  end

  test 'lists, edits and deletes, in every language' do
    post fuel_fill_ups_path, params: params
    fill_up = Fuel::FillUp.last

    %w[en pt es].each do |locale|
      cookies[:locale] = locale
      [fuel_fill_ups_path, new_fuel_fill_up_path, edit_fuel_fill_up_path(fill_up)].each do |path|
        get path
        assert_response :success
        assert_select '.translation_missing', 0
        assert_no_match(/translation missing/i, response.body)
      end
    end

    patch fuel_fill_up_path(fill_up), params: params(litres: '30')
    assert_equal 30, fill_up.reload.litres

    assert_difference('Fuel::FillUp.count', -1) { delete fuel_fill_up_path(fill_up) }
  end

  test 'a new fill-up starts with the last fuel used' do
    post fuel_fill_ups_path, params: params(fuel_type: 'ethanol')
    get new_fuel_fill_up_path

    assert_select 'input[value=ethanol][checked]'
  end

  test 'viewers cannot see or log fill-ups' do
    sign_in users(:watcher)

    get fuel_fill_ups_path
    assert_redirected_to follow_path
    assert_no_difference('Fuel::FillUp.count') { post fuel_fill_ups_path, params: params }
  end
end
