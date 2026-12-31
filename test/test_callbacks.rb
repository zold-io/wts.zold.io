# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2018-2026 Zerocracy
# SPDX-License-Identifier: MIT

require 'telepost'
require 'zold/amount'
require_relative '../objects/callbacks'
require_relative 'test__helper'

class WTS::CallbacksTest < Minitest::Test
  def test_register_and_ping
    WebMock.disable_net_connect!
    callbacks = WTS::Callbacks.new(t_pgsql, log: t_log)
    id = Zold::Id.new
    login = 'yegor256'
    callbacks.restart(callbacks.add(login, id.to_s, 'NOPREFIX', /pizza/, 'http://localhost:888/'))
    assert_equal(1, callbacks.fetch(login).count)
    assert_nil(callbacks.fetch(login)[0][:matched])
    tid = "#{id}:1"
    refute_empty(callbacks.match(tid, id.to_s, 'NOPREFIX', 'for pizza'))
    refute_nil(callbacks.fetch(login)[0][:matched])
    assert_empty(callbacks.match(tid, id.to_s, 'NOPREFIX', 'for pizza'))
    stub_request(:get, /localhost:888/).to_return(body: 'OK')
    callbacks.ping do |owner, *|
      next [] unless owner == login
      [
        Zold::Txn.new(1, Time.now, Zold::Amount.new(zld: 1.99), 'NOPREFIX', id, '-')
      ]
    end
    callbacks.delete_succeeded
    callbacks.repeat_succeeded
    callbacks.delete_failed
    callbacks.delete_expired
    assert_requested(:get, /localhost:888/, times: 1)
  end

  def test_matches_delivery_to_its_transaction
    WebMock.disable_net_connect!
    callbacks = WTS::Callbacks.new(t_pgsql, log: t_log)
    wallet = Zold::Id.new
    source = Zold::Id.new
    login = "delivery-#{wallet}"
    callbacks.add(login, wallet.to_s, 'NOPREFIX', /pizza/, 'http://example.invalid/delivery', repeat: true)
    mids =
      [1, 2].map do |id|
        callbacks.match("#{source}:#{id}", wallet.to_s, 'NOPREFIX', 'for pizza').first
      end
    stub_request(:get, %r{http://example\.invalid/delivery}).to_return do |request|
      if URI.decode_www_form(request.uri.query).to_h['tid'] == "#{source}:1"
        { status: 500, body: 'unavailable' }
      else
        { status: 200, body: 'OK' }
      end
    end
    callbacks.ping do |owner, *|
      next [] unless owner == login
      [1, 2].map do |id|
        Zold::Txn.new(id, Time.now, Zold::Amount.new(zld: 1.0), 'NOPREFIX', source, 'for pizza')
      end
    end
    rows = t_pgsql.exec('SELECT id, failure FROM match WHERE id IN ($1, $2) ORDER BY id', mids)
    assert_equal(mids, rows.map { |row| row['id'].to_i })
    assert_match(/500/, rows.first['failure'])
    assert_equal('', rows.last['failure'])
    assert_requested(:get, %r{http://example\.invalid/delivery}, times: 2)
  ensure
    t_pgsql.exec('DELETE FROM callback WHERE login = $1', [login]) unless login.nil?
  end

  def test_yields_repeated_callback_after_success
    callbacks = WTS::Callbacks.new(t_pgsql, log: t_log)
    id = Zold::Id.new
    login = "u#{rand(99_999)}"
    callbacks.add(login, id.to_s, 'REPEATPFX', /coffee/, 'http://localhost:889/', repeat: true)
    t_pgsql.exec(
      'UPDATE match SET failure = $1 WHERE id = $2',
      ['', callbacks.match("#{id}:7", id.to_s, 'REPEATPFX', 'for coffee').first]
    )
    seen = []
    callbacks.repeat_succeeded { |c| seen << c[:login] }
    assert_includes(seen, login, 'repeated callback was not yielded')
  end

  def test_rejects_duplicate_callback_with_coded_error
    callbacks = WTS::Callbacks.new(t_pgsql, log: t_log)
    id = Zold::Id.new
    login = "d#{rand(99_999)}"
    callbacks.add(login, id.to_s, 'DUPPFX', /tea/, 'http://localhost:887/')
    assert_match(
      /\AE\d{3}: /,
      assert_raises(WTS::UserError) do
        callbacks.add(login, id.to_s, 'DUPPFX', /tea/, 'http://localhost:887/')
      end.message,
      'duplicate callback error does not start with an E### code'
    )
  end

  def test_matches_every_callback_once_per_transaction
    callbacks = WTS::Callbacks.new(t_pgsql, log: t_log)
    id = Zold::Id.new
    login = "m#{rand(99_999)}"
    callbacks.add(login, id.to_s, 'MULTIPFX', /pizza/, 'http://localhost:886/a')
    callbacks.add(login, id.to_s, 'MULTIPFX', /pizza/, 'http://localhost:886/b')
    tid = "#{id}:4"
    assert_equal(
      [2, 0],
      Array.new(2) { callbacks.match(tid, id.to_s, 'MULTIPFX', 'for pizza').size },
      'matched fewer callbacks than registered, or matched twice'
    )
  end
end
