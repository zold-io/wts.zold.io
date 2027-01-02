# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2018-2026 Zerocracy
# SPDX-License-Identifier: MIT

require 'loog'
require 'nokogiri'
require 'stringio'
require 'zip'
require_relative '../wts'
require_relative 'test__helper'
require 'minitest/mock'

module Rack
  module Test
    class Session
      def default_env
        { 'REMOTE_ADDR' => '127.0.0.1', 'HTTPS' => 'on' }.merge(headers_for_env)
      end
    end
  end
end

class WTS::AppTest < Minitest::Test
  include Rack::Test::Methods

  def app
    Sinatra::Application.set(:log, t_log)
    Sinatra::Application.set(:pool, Concurrent::FixedThreadPool.new(1, max_queue: 0, fallback_policy: :caller_runs))
    Sinatra::Application
  end

  class FakeBtc
    def initialize(addr)
      @addr = addr
    end

    def create
      { hash: @addr, pvt: 'empty' }
    end
  end

  def test_renders_pages
    WebMock.allow_net_connect!
    [
      '/version',
      '/robots.txt',
      '/',
      '/css/main.css',
      '/gl',
      '/usd_rate',
      '/terms',
      '/payables',
      '/assets',
      '/context',
      '/remotes',
      '/quick',
      '/quick?haml=pageisabsent'
    ].each do |p|
      get(p)
      assert_predicate(last_response, :ok?, last_response.body)
    end
  end

  def test_rejects_out_of_range_ledger_cursor
    Sinatra::Application.settings.gl.stub(:fetch, ->(*) { flunk('Invalid cursor reached the ledger') }) do
      [-2_147_483_649, 2_147_483_648].each do |id|
        get('/gl', since: '2020-01-01T00:00:00Z', after: "0000111122223333:#{id}")
        assert_equal(400, last_response.status, "cursor ID #{id}")
        assert_equal('Invalid ledger cursor', last_response.body)
      end
    end
  end

  def test_accepts_ledger_cursor_at_integer_limits
    [-2_147_483_648, 2_147_483_647].each do |id|
      get('/gl', since: '2020-01-01T00:00:00Z', after: "0000111122223333:#{id}")
      assert_predicate(last_response, :ok?, last_response.body)
    end
  end

  def test_not_found
    WebMock.allow_net_connect!
    ['/unknown_path', '/js/x/y/z/not-found.js', '/css/a/b/c/not-found.css'].each do |p|
      get(p)
      assert_equal(404, last_response.status, last_response.body)
      assert_equal('text/html;charset=utf-8', last_response.content_type)
    end
  end

  def test_without_redirect
    WebMock.allow_net_connect!
    get('/rate.json?noredirect=1')
    assert_equal(200, last_response.status)
  end

  def test_200_user_pages
    WebMock.allow_net_connect!
    name = 'bill'
    login(name)
    user = WTS::User.new(
      name, WTS::Item.new(name, t_pgsql, log: t_log),
      Sinatra::Application.settings.wallets, log: t_log
    )
    user.create
    keygap = user.keygap
    user.confirm(keygap)
    [
      '/home',
      '/key',
      '/pay',
      '/balance',
      '/restart',
      '/log',
      '/push',
      '/head.json',
      '/txns.json',
      '/referrals',
      '/invoice',
      '/invoice.json',
      '/api',
      "/download?keygap=#{keygap}",
      "/id_rsa?keygap=#{keygap}",
      '/callbacks',
      '/payouts',
      '/buy-sell',
      '/btc-to-zld',
      '/zld-to-btc',
      '/zld-to-paypal'
    ].each do |p|
      get(p)
      assert_equal(200, last_response.status, "#{p} fails: #{last_response.body}")
    end
  end

  def test_txns_json_keeps_order_between_requests
    WebMock.allow_net_connect!
    name = 'txns_order'
    login(name)
    user = WTS::User.new(
      name, WTS::Item.new(name, t_pgsql, log: t_log),
      Sinatra::Application.settings.wallets, log: t_log
    )
    user.wallet do |wallet|
      [1, 2, 3].each do |id|
        wallet.add(
          Zold::Txn.new(
            id, Time.now - (id * 3600), Zold::Amount.new(zents: -id), 'NOPREFIX', Zold::Id.new, "t#{id}"
          )
        )
      end
    end
    bodies =
      Array.new(2) do
        get('/txns.json?sort=desc')
        last_response.body
      end
    assert_equal(bodies.first, bodies.last, 'the order of txns.json changes between requests')
  end

  def test_download_returns_zip_with_wallet_and_key
    WebMock.allow_net_connect!
    name = 'zip_dl'
    login(name)
    user = WTS::User.new(
      name, WTS::Item.new(name, t_pgsql, log: t_log),
      Sinatra::Application.settings.wallets, log: t_log
    )
    user.create
    keygap = user.keygap
    user.confirm(keygap)
    get("/download?keygap=#{keygap}")
    assert_equal(200, last_response.status, last_response.body)
    assert_equal('application/zip', last_response.headers['Content-Type'])
    assert_match(/\.zip\z/, last_response.headers['Content-Disposition'])
    entries = []
    Zip::InputStream.open(StringIO.new(last_response.body)) do |zis|
      while (entry = zis.get_next_entry)
        entries << [entry.name, zis.read]
      end
    end
    assert_equal(2, entries.size)
    names = entries.map(&:first)
    assert(names.any? { |n| n.end_with?(Zold::Wallet::EXT) }, "wallet entry missing: #{names}")
    assert_includes(names, 'id_rsa')
    assert_predicate(OpenSSL::PKey::RSA.new(entries.find { |n, _| n == 'id_rsa' }[1]), :private?)
  end

  def test_302_user_pages
    WebMock.allow_net_connect!
    login('nick')
    ['/pull', '/rate'].each do |p|
      get(p)
      assert_equal(302, last_response.status, "#{p} fails: #{last_response.body}")
    end
  end

  def test_pull_existing_wallet_is_fast
    WebMock.allow_net_connect!
    name = 'quick_pull'
    login(name)
    WTS::User.new(
      name, WTS::Item.new(name, t_pgsql, log: t_log),
      Sinatra::Application.settings.wallets, log: t_log
    ).create
    previous = ENV.fetch('RACK_ENV', nil)
    ENV['RACK_ENV'] = 'production'
    WTS::AsyncJob.stub(:new, ->(*) { flunk('an existing wallet must not be dispatched asynchronously') }) do
      get('/pull?noredirect=1')
    end
    assert_equal(200, last_response.status, last_response.body)
    get("/job?id=#{last_response.headers['X-Zold-Job']}")
    assert_equal('OK', last_response.body)
  ensure
    ENV['RACK_ENV'] = previous
  end

  def test_explains_value_and_pledge_on_rate_page
    WebMock.allow_net_connect!
    login('ivan')
    Sinatra::Application.settings.zache.put(
      :rate,
      {
        bank: 1.5, boss: 100, root: 900, boss_wallet: '0000000000000000',
        rate: 0.0019, deficit: 0.0, price: 7000.0, usd_rate: 12.5
      },
      lifetime: 600
    )
    get('/rate')
    assert_includes(last_response.body, 'P &times; R', 'Value and Pledge are not explained on the rate page')
  ensure
    Sinatra::Application.settings.zache.remove(:rate)
  end

  def test_api_code
    WebMock.allow_net_connect!
    login('poly')
    get('/api')
    assert_equal(200, last_response.status, last_response.body)
  end

  def test_sell_zld
    WebMock.allow_net_connect!
    name = 'jeff079'
    login(name)
    WTS::User.new(
      '0crat', WTS::Item.new('0crat', t_pgsql, log: t_log),
      Sinatra::Application.settings.wallets, log: t_log
    ).create
    user = WTS::User.new(
      name, WTS::Item.new(name, t_pgsql, log: t_log),
      Sinatra::Application.settings.wallets, log: t_log
    )
    user.create
    keygap = user.keygap
    user.confirm(keygap)
    Sinatra::Application.settings.wallets.acq(user.item.id) do |w|
      w.add(Zold::Txn.new(1, Time.now, Zold::Amount.new(zld: 1.0), 'NOPREFIX', Zold::Id.new, '-'))
    end
    assets = WTS::Assets.new(t_pgsql, log: t_log)
    assets.set(assets.acquire(user.login), 10_000_000)
    get('/zld-to-btc')
    assert_equal(200, last_response.status, last_response.body)
    post(
      '/do-zld-to-btc',
      form(
        amount: '1',
        btc: '1N1R2HP9JD4LvAtp7rTkpRqF19GH7PH2ZF',
        keygap: keygap,
        _csrf: Nokogiri.HTML(last_response.body).xpath('//input[@name="_csrf"]/@value')
      )
    )
    assert_equal(302, last_response.status, last_response.body)
  end

  def test_rejects_bad_address
    WebMock.allow_net_connect!
    name = 'jeff404'
    login(name)
    WTS::User.new(
      '0crat', WTS::Item.new('0crat', t_pgsql, log: t_log),
      Sinatra::Application.settings.wallets, log: t_log
    ).create
    user = WTS::User.new(
      name, WTS::Item.new(name, t_pgsql, log: t_log),
      Sinatra::Application.settings.wallets, log: t_log
    )
    user.create
    keygap = user.keygap
    user.confirm(keygap)
    Sinatra::Application.settings.wallets.acq(user.item.id) do |w|
      w.add(Zold::Txn.new(1, Time.now, Zold::Amount.new(zld: 1.0), 'NOPREFIX', Zold::Id.new, '-'))
    end
    assets = WTS::Assets.new(t_pgsql, log: t_log)
    assets.set(assets.acquire(user.login), 10_000_000)
    get('/zld-to-btc')
    post(
      '/do-zld-to-btc',
      form(
        amount: '1',
        btc: '35ZYqrGiMej3nD6UxNX85Cf6U3NnwAdgnn',
        keygap: keygap,
        _csrf: Nokogiri.HTML(last_response.body).xpath('//input[@name="_csrf"]/@value')
      )
    )
    assert_equal(303, last_response.status, 'The address with a wrong checksum was accepted')
  end

  def test_pay_for_pizza
    skip
    WebMock.allow_net_connect!
    get('/pay')
    assert_equal(200, last_response.status, last_response.body)
    post(
      '/do-pay',
      form(
        keygap: login('yegor1'), bnf: '1111222233334444', amount: 100, details: 'for pizza',
        _csrf: Nokogiri.HTML(last_response.body).xpath('//input[@name="_csrf"]/@value')
      )
    )
    assert_equal(302, last_response.status, last_response.body)
    job = last_response.headers['X-Zold-Job']
    get("/job?id=#{job}")
    assert_equal(200, last_response.status, last_response.body)
    get("/output?id=#{job}")
    assert_equal(200, last_response.status, last_response.body)
    get("/job.json?id=#{job}")
    assert_equal(200, last_response.status, last_response.body)
  end

  def test_migrate
    WebMock.allow_net_connect!
    get("/do-migrate?keygap=#{login('yegor565')}")
    assert_equal(302, last_response.status, last_response.body)
  end

  def test_push
    WebMock.allow_net_connect!
    get("/do-push?keygap=#{login('yegor565')}")
    assert_equal(302, last_response.status, last_response.body)
  end

  def test_register_callback
    WebMock.allow_net_connect!
    login('yegor565')
    get('/wait-for?prefix=abcdefgh&regexp=.*&uri=http://localhost/')
    assert_equal(200, last_response.status, last_response.body)
  end

  def test_ops_as_sandbox
    WebMock.allow_net_connect!
    header('X-Zold-WTS', '0000000000000000-b416493aefae4ca487c4739050aaec15')
    get('/id')
    assert_equal(200, last_response.status, last_response.body)
    get('/pull?noredirect=1')
    assert_equal(200, last_response.status, last_response.body)
    get('/balance')
    assert_equal(200, last_response.status, last_response.body)
    post('/do-pay?bnf=@yegor256&details=text&amount=16.0&keygap=1234567890&noredirect=1')
    assert_equal(200, last_response.status, last_response.body)
  end

  def test_enters_sandbox_mode
    WebMock.allow_net_connect!
    get('/sandbox')
    assert_equal(302, last_response.status, 'sandbox mode does not redirect after login')
  end

  def test_create_and_render_receipt
    WebMock.allow_net_connect!
    header('X-Zold-WTS', '0000000000000000-b416493aefae4ca487c4739050aaec15')
    get('/pull?noredirect=1')
    assert_equal(200, last_response.status, last_response.body)
    get('/receipt?txn=1')
    assert_equal(200, last_response.status, last_response.body)
    hash = SecureRandom.hex[0..8].upcase
    post("/do-receipt?txn=1&usd=10&zld=5=payer=Jeff&recipient=John&details=test&hash=#{hash}")
    assert_equal(302, last_response.status, last_response.body)
    header('X-Zold-WTS', '')
    get("/rcpt/#{hash}")
    assert_equal(200, last_response.status, last_response.body)
  end

  private

  def form(params)
    params.map { |k, v| "#{k}=#{CGI.escape(v.to_s)}" }.join('&')
  end

  def login(name)
    set_cookie("glogin=#{name}|#{name}")
    get('/create')
    assert_equal(302, last_response.status, last_response.body)
    get('/keygap')
    assert_equal(200, last_response.status, last_response.body)
    keygap = last_response.body
    get(
      "/do-confirm?keygap=#{keygap}&_csrf=#{Nokogiri.HTML(last_response.body).xpath('//input[@name="_csrf"]/@value')}"
    )
    assert_equal(302, last_response.status, last_response.body)
    get('/id')
    assert_equal(200, last_response.status, last_response.body)
    keygap
  end
end
