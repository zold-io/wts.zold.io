# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2018-2026 Zerocracy
# SPDX-License-Identifier: MIT

require 'minitest/autorun'
require_relative '../objects/wts'

require_relative '../objects/item'

class WTS::ItemWipeTest < Minitest::Test
  class Database
    def initialize(saved)
      @saved = saved
    end

    def exec(sql, _args)
      case sql
      when 'SELECT keygap FROM keygap WHERE login = $1'
        @saved.nil? ? [] : [{ 'keygap' => @saved }]
      when 'DELETE FROM keygap WHERE login = $1'
        @saved = nil
        []
      else
        raise(ArgumentError, "Unexpected SQL: #{sql}")
      end
    end
  end

  def test_rejects_a_different_keygap
    saved = 'TestFixture00001'
    item = WTS::Item.new('example', Database.new(saved))
    assert_equal(
      "E230: Keygap doesn't match",
      assert_raises(WTS::UserError) { item.wipe('TestFixture00002') }.message
    )
    assert_equal(saved, item.keygap)
    refute_predicate(item, :wiped?)
  end

  def test_accepts_the_saved_keygap
    saved = 'TestFixture00001'
    item = WTS::Item.new('example', Database.new(saved))
    item.wipe(saved)
    assert_predicate(item, :wiped?)
  end
end
