# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2018-2026 Zerocracy
# SPDX-License-Identifier: MIT

require 'cgi'
require 'loog'
require 'minitest/autorun'
require 'webmock/minitest'
require 'zold/amount'
require 'zold/txn'
require_relative '../objects/wts'

require_relative '../objects/callbacks'
require_relative 'test__helper'

class WTS::CallbacksQueryTest < Minitest::Test
  class Database
    attr_reader :updates

    def initialize(uri)
      @row = {
        'login' => 'tenant', 'id' => '7', 'mid' => '11',
        'wallet' => '0000111122223333', 'prefix' => 'NOPREFIX',
        'regexp' => 'pizza', 'uri' => uri, 'token' => 'none', 'tid' => 'ffffffffffffffff:1'
      }
      @updates = []
    end

    def exec(sql, args = nil)
      return [@row] if sql.start_with?('SELECT callback.*')
      raise(ArgumentError, "Unexpected SQL: #{sql}") unless sql == 'UPDATE match SET failure = $1 WHERE id = $2'
      @updates << args
      []
    end
  end

  def test_preserves_existing_callback_query
    query = ping('http://example.invalid/hook?tenant=shop')
    assert_includes(query, %w[tenant shop])
    assert_includes(query, ['tid', 'ffffffffffffffff:1'])
  end

  def test_preserves_encoded_query_values
    query = ping('http://example.invalid/hook?tenant=shop%20east&tag=a%2Bb')
    assert_includes(query, ['tenant', 'shop east'])
    assert_includes(query, ['tag', 'a+b'])
    assert_includes(query, ['tid', 'ffffffffffffffff:1'])
  end

  def test_sends_transaction_id_without_existing_query
    query = ping('http://example.invalid/hook')
    assert_includes(query, ['tid', 'ffffffffffffffff:1'])
    assert_includes(query, %w[callback 7])
  end

  def test_preserves_query_on_stored_registration
    WebMock.disable_net_connect!
    callbacks = WTS::Callbacks.new(t_pgsql, log: t_log)
    wallet = Zold::Id.new
    source = Zold::Id.new
    login = "query-#{wallet}"
    callbacks.add(
      login, wallet.to_s, 'NOPREFIX', /pizza/, 'http://example.invalid/pg-hook?tenant=shop%20east&tag=a%2Bb'
    )
    callbacks.match("#{source}:1", wallet.to_s, 'NOPREFIX', 'for pizza')
    seen = []
    stub_request(:get, %r{http://example\.invalid/pg-hook}).to_return do |request|
      seen.concat(URI.decode_www_form(request.uri.query))
      { status: 200, body: 'OK' }
    end
    callbacks.ping do |owner, *|
      next [] unless owner == login
      [Zold::Txn.new(1, Time.now, Zold::Amount.new(zld: 1.0), 'NOPREFIX', source, 'for pizza')]
    end
    assert_includes(seen, ['tenant', 'shop east'])
    assert_includes(seen, ['tag', 'a+b'])
    assert_includes(seen, ['tid', "#{source}:1"])
    assert_requested(:get, %r{http://example\.invalid/pg-hook}, times: 1)
    assert_equal('', callbacks.fetch(login).first[:failure])
  ensure
    t_pgsql.exec('DELETE FROM callback WHERE login = $1', [login]) unless login.nil?
  end

  private

  def ping(uri)
    database = Database.new(uri)
    seen = []
    stub_request(:get, %r{\Ahttp://example\.invalid/hook}).to_return do |called|
      seen.concat(URI.decode_www_form(called.uri.query.to_s))
      { body: 'OK', status: 200 }
    end
    WTS::Callbacks.new(database).ping do
      [
        Zold::Txn.new(
          1, Time.now, Zold::Amount.new(zld: 1.0), 'NOPREFIX', Zold::Id.new('ffffffffffffffff'), 'for pizza'
        )
      ]
    end
    assert_requested(:get, %r{\Ahttp://example\.invalid/hook}, times: 1)
    assert_equal([['', 11]], database.updates)
    seen
  end
end
