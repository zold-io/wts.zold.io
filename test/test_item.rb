# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2018-2026 Zerocracy
# SPDX-License-Identifier: MIT

require 'openssl'
require 'zold/http'
require 'zold/id'
require 'zold/key'
require_relative '../objects/item'
require_relative 'test__helper'

class WTS::ItemTest < Minitest::Test
  def test_create_and_read
    WebMock.allow_net_connect!
    item = WTS::Item.new("jeff13#{rand(999)}", t_pgsql, log: t_log)
    refute_predicate(item, :exists?)
    id = Zold::Id.new
    item.create(id, Zold::Key.new(text: OpenSSL::PKey::RSA.new(2048).to_pem))
    assert_predicate(item, :exists?)
    assert_equal(id, item.id)
  end

  def test_attach_tags
    WebMock.allow_net_connect!
    item = WTS::Item.new("jeff32#{rand(999)}", t_pgsql, log: t_log)
    item.create(Zold::Id.new, Zold::Key.new(text: OpenSSL::PKey::RSA.new(2048).to_pem))
    tag = 'hey-you'
    refute(item.tags.exists?(tag))
    item.tags.attach(tag)
    assert(item.tags.exists?(tag))
  end

  def test_wipes_keygap
    WebMock.allow_net_connect!
    item = WTS::Item.new("jeff095#{rand(999)}", t_pgsql, log: t_log)
    id = Zold::Id.new
    key = Zold::Key.new(text: OpenSSL::PKey::RSA.new(2048).to_pem)
    keygap = item.create(id, key)
    assert_equal(key, item.key(keygap))
    assert_equal(id, item.id)
    refute_predicate(item, :wiped?)
    item.wipe(keygap)
    assert_predicate(item, :wiped?)
    assert_equal(key, item.key(keygap))
  end

  def test_preserves_keygap_on_wrong_confirmation
    item = WTS::Item.new("fixture-#{Zold::Id.new}", t_pgsql, log: t_log)
    keygap = item.create(Zold::Id.new, Zold::Key.new(text: OpenSSL::PKey::RSA.new(2048).to_pem))
    wrong = "#{keygap.start_with?('x') ? 'y' : 'x'}#{keygap[1..]}"
    assert_equal("E230: Keygap doesn't match", assert_raises(WTS::UserError) { item.wipe(wrong) }.message)
    assert_equal(keygap, item.keygap)
    refute_predicate(item, :wiped?)
    item.wipe(keygap)
    assert_predicate(item, :wiped?)
  end

  def test_rename_change_login
    WebMock.allow_net_connect!
    item = WTS::Item.new("jeff#{rand(999)}", t_pgsql, log: t_log)
    item.create(Zold::Id.new, Zold::Key.new(text: OpenSSL::PKey::RSA.new(2048).to_pem))
    item.tags.attach('some-tag')
    after = "peter#{rand(999)}"
    item.rename(after)
    assert_equal(after, item.login)
    assert_predicate(item, :exists?)
  end
end
