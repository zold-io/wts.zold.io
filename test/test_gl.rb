# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2018-2026 Zerocracy
# SPDX-License-Identifier: MIT

require 'zold/remotes'
require_relative '../objects/gl'
require_relative 'test__helper'

class WTS::GlTest < Minitest::Test
  def test_scan_and_fetch
    WebMock.allow_net_connect!
    Dir.mktmpdir('test') do |dir|
      remotes = Zold::Remotes.new(file: File.join(dir, 'remotes.csv'))
      remotes.clean
      id = rand(1000)
      stub_request(:get, 'http://localhost:4096/ledger.json').to_return(
        body: JSON.pretty_generate(
          [
            {
              id: id,
              date: Time.now.utc.iso8601,
              source: '0000111122223333',
              target: 'ffffeeeeddddcccc',
              amount: 9_999_999_999_999,
              prefix: 'NOPREFIX',
              details: 'for pizza'
            },
            {
              id: id,
              date: Time.now.utc.iso8601,
              source: '0000111122223333',
              target: 'aaaa5555aaaa5555',
              amount: 2048,
              prefix: 'NOPREFIX',
              details: 'for another pizza'
            }
          ]
        )
      )
      remotes.add('localhost', 4096)
      gl = WTS::Gl.new(t_pgsql, log: t_log)
      gl.scan(remotes) do |t|
        assert_equal(id, t[:id], t)
        assert_equal("#{t[:source]}:#{t[:id]}", t[:tid], t)
      end
      assert_predicate(gl.fetch(query: '0000111122223333'), :any?)
      row = gl.fetch[0]
      assert_equal(id, row[:id], row)
      assert_equal('0000111122223333', row[:source].to_s, row)
      assert_equal('ffffeeeeddddcccc', row[:target].to_s, row)
      assert_operator(row[:date], :>, Time.now - 60, row)
      assert_equal(9_999_999_999_999, row[:amount].to_i, row)
      assert_equal('for pizza', row[:details], row)
    end
  end

  def test_paginates_across_equal_timestamps
    gl = WTS::Gl.new(t_pgsql)
    date = Time.utc(2020, 1, 1)
    query = "pizza-#{Zold::Id.new}"
    a = Zold::Id.new.to_s
    low, high = [a, Zold::Id.new.to_s].minmax
    [[high, 2, date], [high, 1, date], [low, 2, date], [low, 3, date - 1]].each do |source, id, time|
      t_pgsql.exec(
        'INSERT INTO txn (source, id, date, amount, target, details) VALUES ($1, $2, $3, 1, $4, $5)',
        [source, id, time.iso8601, a, query]
      )
    end
    first = gl.fetch(since: date, limit: 1, query: query)
    assert_equal(["#{high}:2"], first.map { |row| row[:tid] })
    second = gl.fetch(since: date, after: first.last[:tid], limit: 2, query: query)
    assert_equal(["#{high}:1", "#{low}:2"], second.map { |row| row[:tid] })
    third = gl.fetch(since: date, after: second.last[:tid], limit: 2, query: query)
    assert_equal(["#{low}:3"], third.map { |row| row[:tid] })
  ensure
    t_pgsql.exec('DELETE FROM txn WHERE details = $1', [query]) if query
  end

  def test_calc_volume
    refute_nil(WTS::Gl.new(t_pgsql, log: t_log).volume(4))
  end
end
