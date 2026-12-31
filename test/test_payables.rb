# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2018-2026 Zerocracy
# SPDX-License-Identifier: MIT

require 'zold/amount'
require 'zold/remotes'
require_relative '../objects/payables'
require_relative 'test__helper'

class WTS::PayablesTest < Minitest::Test
  def test_add_and_fetch
    WebMock.disable_net_connect!
    Dir.mktmpdir('test') do |dir|
      remotes = Zold::Remotes.new(file: File.join(dir, 'remotes.csv'))
      remotes.clean
      remotes.masters
      masters = remotes.all.take(2)
      remotes.all.each_with_index { |r, idx| remotes.remove(r[:host], r[:port]) if idx.positive? }
      wallets = %w[0000111122223333 ffffeeeeddddcccc 0123456701234567 9090909090909090 a1a1a1a1a1a1a1a1]
      masters.each do |m|
        stub_request(:get, "http://#{m[:host]}:#{m[:port]}/wallets").to_return(
          body: wallets.join("\n")
        )
      end
      remotes.add('localhost', 444)
      masters.each do |m|
        remotes.add(m[:host], m[:port])
      end
      remotes.add('localhost', 123)
      masters.each do |m|
        wallets.each do |id|
          stub_request(:get, "http://#{m[:host]}:#{m[:port]}/wallet/#{id}").to_return(
            body: '{ "balance": 1234567, "txns": 5 }'
          )
        end
      end
      payables = WTS::Payables.new(t_pgsql, remotes, log: t_log)
      payables.discover
      assert_equal(wallets.count, payables.fetch.count)
      payables.update(max: wallets.count)
      payables.remove_banned
      assert_equal(Zold::Amount.new(zents: 1_234_567), payables.fetch[0][:balance])
      assert_operator(payables.total, :>=, wallets.count)
      assert_operator(payables.balance, :>, Zold::Amount::ZERO)
      assert_operator(payables.txns, :>=, wallets.count)
    end
  end

  def test_retries_wallet_on_another_master
    WebMock.disable_net_connect!
    missing = Zold::Id.new.to_s
    available = Zold::Id.new.to_s
    [missing, available].each do |id|
      t_pgsql.exec(
        'INSERT INTO payable (id, node, updated) VALUES ($1, $2, NOW() - INTERVAL \'25 HOURS\')',
        [id, 'fixture']
      )
    end
    Dir.mktmpdir('test') do |dir|
      remotes = Zold::Remotes.new(file: File.join(dir, 'remotes.csv'))
      remotes.masters
      remotes.all.drop(2).each { |r| remotes.remove(r[:host], r[:port]) }
      first, second = remotes.all.map { |r| "#{r[:host]}:#{r[:port]}" }
      stub_request(:get, "http://#{first}/wallet/#{missing}").to_return(status: 404)
      stub_request(:get, "http://#{first}/wallet/#{available}").to_return(body: '{"balance":42,"txns":1}')
      stub_request(:get, "http://#{second}/wallet/#{missing}").to_return(body: '{"balance":1234567,"txns":5}')
      WTS::Payables.new(t_pgsql, remotes, log: t_log).update(max: 2)
      assert_requested(:get, "http://#{second}/wallet/#{missing}", times: 1)
      assert_not_requested(:get, "http://#{second}/wallet/#{available}")
      assert_equal(
        [['42', '1', first], ['1234567', '5', second]],
        [available, missing].map do |id|
          t_pgsql.exec('SELECT balance, txns, node FROM payable WHERE id = $1', [id])[0]
            .values_at('balance', 'txns', 'node')
        end
      )
    end
  ensure
    [missing, available].compact.each { |id| t_pgsql.exec('DELETE FROM payable WHERE id = $1', [id]) }
  end
end
