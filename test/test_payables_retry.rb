# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2018-2026 Zerocracy
# SPDX-License-Identifier: MIT

require 'loog'
require 'minitest/autorun'
require 'webmock/minitest'
require 'zold/remotes'
require_relative '../objects/payables'

class WTS::PayablesRetryTest < Minitest::Test
  class Database
    attr_reader :updates

    def initialize(ids)
      @ids = ids
      @updates = []
    end

    def exec(sql, args)
      return @ids.map { |id| { 'id' => id } } if sql.start_with?('SELECT id FROM payable')
      raise(ArgumentError, "Unexpected SQL: #{sql}") unless sql.start_with?('UPDATE payable SET balance =')
      @updates << args
      []
    end
  end

  class Remotes
    def initialize(nodes)
      @nodes = nodes
    end

    def all
      @nodes
    end

    def iterate(_log, &block)
      @nodes.each(&block)
    end
  end

  def test_retries_missing_wallet_at_next_master
    db = Database.new(%w[0000111122223333 abcdef0123456789])
    stub_request(:get, 'http://first.invalid:80/wallet/0000111122223333').to_return(status: 404)
    stub_request(:get, 'http://first.invalid:80/wallet/abcdef0123456789').to_return(body: '{"balance":42,"txns":1}')
    stub_request(:get, 'http://second.invalid:80/wallet/0000111122223333')
      .to_return(body: '{"balance":1234567,"txns":5}')
    WTS::Payables.new(db, Remotes.new([node('first.invalid'), node('second.invalid')])).update(max: 2)
    assert_requested(:get, 'http://second.invalid:80/wallet/0000111122223333', times: 1)
    assert_equal(
      [
        ['abcdef0123456789', 42, 1, 'first.invalid:80'],
        ['0000111122223333', 1_234_567, 5, 'second.invalid:80']
      ],
      db.updates
    )
  end

  def test_stops_when_all_masters_fail
    db = Database.new(%w[0000111122223333])
    stub_request(:get, 'http://first.invalid:80/wallet/0000111122223333').to_return(status: 404)
    stub_request(:get, 'http://second.invalid:80/wallet/0000111122223333').to_return(status: 503)
    WTS::Payables.new(db, Remotes.new([node('first.invalid'), node('second.invalid')])).update(max: 1)
    assert_requested(:get, 'http://first.invalid:80/wallet/0000111122223333', times: 1)
    assert_requested(:get, 'http://second.invalid:80/wallet/0000111122223333', times: 1)
    assert_empty(db.updates)
  end

  private

  def node(host)
    Zold::RemoteNode.new(host: host, port: 80, score: Zold::Score::ZERO, idx: 0, master: true)
  end
end
