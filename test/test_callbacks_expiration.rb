# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2018-2026 Zerocracy
# SPDX-License-Identifier: MIT

require 'loog'
require_relative '../objects/wts'

require_relative '../objects/callbacks'
require_relative 'test__helper'

class WTS::CallbacksExpirationTest < Minitest::Test
  def test_preserves_forever_callbacks_on_failure
    callbacks = WTS::Callbacks.new(t_pgsql, log: t_log)
    wallet = Zold::Id.new.to_s
    login = "fixture-#{wallet}"
    forever = callbacks.add(
      login, wallet, 'NOPREFIX', /permanent/, 'http://example.invalid/permanent', repeat: true, forever: true
    )
    temporary = callbacks.add(login, wallet, 'NOPREFIX', /temporary/, 'http://example.invalid/temporary')
    recent = callbacks.add(login, wallet, 'NOPREFIX', /recent/, 'http://example.invalid/recent')
    old = callbacks.match("#{wallet}:1", wallet, 'NOPREFIX', 'permanent').first
    failed = callbacks.match("#{wallet}:2", wallet, 'NOPREFIX', 'temporary').first
    callbacks.match("#{wallet}:3", wallet, 'NOPREFIX', 'recent')
    [old, failed].each do |id|
      t_pgsql.exec(
        'UPDATE match SET created = NOW() - INTERVAL \'25 HOURS\', failure = $1 WHERE id = $2',
        ['error', id]
      )
    end
    assert_equal([forever, temporary, recent].sort!, callbacks.fetch(login).map { |callback| callback[:id] }.sort!)
    deleted = []
    callbacks.delete_failed { |callback| deleted << callback[:id] if callback[:login] == login }
    assert_equal([temporary], deleted, 'only the expired temporary registration should be deleted')
    assert_equal([forever, recent].sort!, callbacks.fetch(login).map { |callback| callback[:id] }.sort!)
    assert_equal(1, callbacks.match("#{wallet}:4", wallet, 'NOPREFIX', 'permanent').size)
  ensure
    t_pgsql.exec('DELETE FROM callback WHERE login = $1', [login]) unless login.nil?
  end
end
