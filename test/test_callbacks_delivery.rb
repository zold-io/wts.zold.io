# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2018-2026 Zerocracy
# SPDX-License-Identifier: MIT

require 'cgi'
require 'loog'
require 'minitest/autorun'
require 'webmock/minitest'
require 'zold/amount'
require 'zold/txn'
require_relative '../objects/callbacks'

class WTS::CallbacksDeliveryTest < Minitest::Test
  class Database
    attr_reader :updates

    def initialize
      @updates = []
    end

    def exec(sql, args = nil)
      if sql.start_with?('SELECT callback.*')
        return [1, 2].map do |num|
          row = {
            'login' => 'tenant', 'id' => '7', 'mid' => (10 + num).to_s,
            'wallet' => '0000111122223333', 'prefix' => 'NOPREFIX',
            'regexp' => 'pizza', 'uri' => 'http://example.invalid/hook', 'token' => 'none'
          }
          row['tid'] = "ffffffffffffffff:#{num}" if sql.include?('match.tid')
          row
        end
      end
      raise(ArgumentError, "Unexpected SQL: #{sql}") unless sql == 'UPDATE match SET failure = $1 WHERE id = $2'
      @updates << args
      []
    end
  end

  def test_records_delivery_outcome
    assert_equal([11, 12], ping.map(&:last))
    assert_requested(:get, %r{\Ahttp://example\.invalid/hook}, times: 2)
  end

  def test_keeps_failed_delivery_pending
    results = ping.to_h { |failure, mid| [mid, failure] }
    assert_match(/500/, results.fetch(11))
    assert_equal('', results.fetch(12))
  end

  private

  def ping
    database = Database.new
    stub_request(:get, %r{\Ahttp://example\.invalid/hook}).to_return do |called|
      if URI.decode_www_form(called.uri.query).to_h['tid'] == 'ffffffffffffffff:1'
        { status: 500, body: 'unavailable' }
      else
        { status: 200, body: 'OK' }
      end
    end
    WTS::Callbacks.new(database).ping do
      [txn(1), txn(2)]
    end
    database.updates
  end

  def txn(id)
    Zold::Txn.new(id, Time.now, Zold::Amount.new(zld: 1.0), 'NOPREFIX', Zold::Id.new('ffffffffffffffff'), 'for pizza')
  end
end
