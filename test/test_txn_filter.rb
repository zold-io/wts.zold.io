# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2018-2026 Zerocracy
# SPDX-License-Identifier: MIT

require 'minitest/autorun'
require 'zold/amount'
require 'zold/id'
require 'zold/txn'
require_relative '../objects/txn_filter'

class WTS::TxnFilterTest < Minitest::Test
  def test_requires_all_supplied_patterns
    filter = WTS::TxnFilter.new(bnf: '012345670.+', details: 'Hello!')
    assert_empty([rent, greeting].select { |txn| filter.matches?(txn) })
    assert_equal([3], [rent, greeting, both].select { |txn| filter.matches?(txn) }.map!(&:id))
  end

  def test_matches_a_single_filter
    filter = WTS::TxnFilter.new(bnf: '012345670.+')
    assert_equal([1, 3], [rent, greeting, both].select { |txn| filter.matches?(txn) }.map!(&:id))
  end

  def test_rejects_missing_filters
    refute(WTS::TxnFilter.new({}).matches?(both))
    refute(WTS::TxnFilter.new(unknown: 'Hello!').matches?(both))
  end

  def test_matches_every_documented_field
    filter = WTS::TxnFilter.new(
      id: '^3$', date: '^2026-01-01', amount: '^4294967296$', prefix: '^NOPREFIX$',
      bnf: '^012345670abcdef0$', details: '^Hello!$'
    )
    assert(filter.matches?(both))
    refute(filter.matches?(rent))
  end

  private

  def rent
    txn(1, '012345670abcdef0', 'Rent')
  end

  def greeting
    txn(2, 'fedcba9876543210', 'Hello!')
  end

  def both
    txn(3, '012345670abcdef0', 'Hello!')
  end

  def txn(id, bnf, details)
    Zold::Txn.new(id, Time.utc(2026), Zold::Amount.new(zld: 1.0), 'NOPREFIX', Zold::Id.new(bnf), details)
  end
end
