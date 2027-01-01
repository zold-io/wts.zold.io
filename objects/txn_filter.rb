# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2018-2026 Zerocracy
# SPDX-License-Identifier: MIT

require 'time'
require_relative 'wts'

class WTS::TxnFilter
  def initialize(params)
    @params = params
  end

  def matches?(txn)
    fields = {
      id: txn.id.to_s,
      date: txn.date.utc.iso8601,
      amount: txn.amount.to_i.to_s,
      prefix: txn.prefix,
      bnf: txn.bnf.to_s,
      details: txn.details
    }
    criteria = fields.select { |key, _| @params[key] }
    !criteria.empty? && criteria.all? do |key, value|
      Regexp.new(@params[key]).match?(value)
    end
  end
end
