require "test_helper"

class Balance::MaterializerTest < ActiveSupport::TestCase
  include EntriesTestHelper
  include BalanceTestHelper

  setup do
    @account = families(:empty).accounts.create!(
      name: "Test",
      balance: 20000,
      cash_balance: 20000,
      currency: "USD",
      accountable: Investment.new
    )
  end

  # A sync and a lot edit's restatement both take the account row lock before
  # writing holdings, so they cannot deadlock on each other's rows.
  test "materializing takes the account row lock before writing holdings" do
    order = sequence("materialize")
    Account.any_instance.expects(:lock!).in_sequence(order).returns(true)
    Holding::Materializer.any_instance.expects(:materialize_holdings).in_sequence(order).returns([])

    Balance::Materializer.new(@account, strategy: :forward).materialize_balances
  end

  test "syncs balances" do
    Holding::Materializer.any_instance.expects(:materialize_holdings).returns([]).once

    expected_balances = [
      Balance::BalanceData.new(
        account: @account, date: 1.day.ago.to_date, balance: 1000, cash_balance: 1000, currency: "USD",
        start_cash_balance: 500, start_non_cash_balance: 0, cash_inflows: 500,
        cash_outflows: 0, non_cash_inflows: 0, non_cash_outflows: 0,
        net_market_flows: 0, cash_adjustments: 0, non_cash_adjustments: 0, flows_factor: 1
      ),
      Balance::BalanceData.new(
        account: @account, date: Date.current, balance: 1000, cash_balance: 1000, currency: "USD",
        start_cash_balance: 1000, start_non_cash_balance: 0, cash_inflows: 0,
        cash_outflows: 0, non_cash_inflows: 0, non_cash_outflows: 0,
        net_market_flows: 0, cash_adjustments: 0, non_cash_adjustments: 0, flows_factor: 1
      )
    ]

    Balance::ForwardCalculator.any_instance.expects(:calculate).returns(expected_balances)

    assert_difference "@account.balances.count", 2 do
      Balance::Materializer.new(@account, strategy: :forward).materialize_balances
    end

    assert_balance_fields_persisted(expected_balances)
  end

  test "incremental sync preserves balances before window_start_date and purges only beyond calc_end_date" do
    # Add an opening anchor so opening_anchor_date is well in the past.
    @account.entries.create!(
      name: "Opening Balance",
      date: 10.days.ago.to_date,
      amount: 5000,
      currency: "USD",
      entryable: Valuation.new(kind: "opening_anchor")
    )

    cover_inputs(@account)
    preserved_old  = create_balance(account: @account, date: 5.days.ago.to_date, balance: 10000)
    preserved_mid  = create_balance(account: @account, date: 3.days.ago.to_date, balance: 12000)
    stale_future   = create_balance(account: @account, date: 5.days.from_now.to_date, balance: 99000)

    # Calculator returns only the window being recalculated (2.days.ago).
    recalculated = [
      Balance::BalanceData.new(
        account: @account, date: 2.days.ago.to_date, balance: 15000, cash_balance: 15000, currency: "USD",
        start_cash_balance: 12000, start_non_cash_balance: 0, cash_inflows: 3000,
        cash_outflows: 0, non_cash_inflows: 0, non_cash_outflows: 0,
        net_market_flows: 0, cash_adjustments: 0, non_cash_adjustments: 0, flows_factor: 1
      )
    ]

    Balance::ForwardCalculator.any_instance.expects(:calculate).returns(recalculated)
    Balance::ForwardCalculator.any_instance.stubs(:incremental?).returns(true)
    Holding::Materializer.any_instance.expects(:materialize_holdings).returns([]).once

    Balance::Materializer.new(@account, strategy: :forward, window_start_date: 2.days.ago.to_date).materialize_balances

    # Balances before window_start_date must be preserved.
    assert_not_nil @account.balances.find_by(id: preserved_old.id),
      "Balance at 5.days.ago should be preserved (before window_start_date)"
    assert_not_nil @account.balances.find_by(id: preserved_mid.id),
      "Balance at 3.days.ago should be preserved (before window_start_date)"

    # Balance after calc_end_date must be purged.
    assert_nil @account.balances.find_by(id: stale_future.id),
      "Balance at 5.days.from_now should be purged (after calc_end_date)"

    # Recalculated balance must be present.
    assert_not_nil @account.balances.find_by(date: 2.days.ago.to_date),
      "Recalculated balance for 2.days.ago should be persisted"
  end

  # Regression: account.balance must never surface a future-dated balance row,
  # even if one exists in the table (e.g. left behind by a race between
  # overlapping syncs). purge_stale_balances is the primary defense, but
  # update_account_info must not rely on it exclusively -- see Entry#scheduled?.
  test "update_account_info ignores future-dated balance rows even if one exists" do
    create_balance(account: @account, date: Date.current, balance: 20000)
    create_balance(account: @account, date: 3.days.from_now.to_date, balance: 99000)

    Balance::Materializer.new(@account, strategy: :forward).send(:update_account_info)

    assert_equal 20000, @account.reload.balance
  end

  # Regression: a prior full sync materializes balances for entries dated BEFORE
  # the opening anchor; a later incremental sync (window after the anchor) must
  # preserve them. The purge lower bound uses calculation_start_date — the same
  # bound the calculator uses — not opening_anchor_date.
  test "incremental sync preserves balances dated before the opening anchor" do
    # Opening anchor at 5.days.ago, but a reconciliation backfilled earlier.
    @account.entries.create!(
      name: "Opening Balance", date: 5.days.ago.to_date, amount: 5000,
      currency: "USD", entryable: Valuation.new(kind: "opening_anchor")
    )
    @account.entries.create!(
      name: "Backfilled reconciliation", date: 8.days.ago.to_date, amount: 3000,
      currency: "USD", entryable: Valuation.new(kind: "reconciliation")
    )

    cover_inputs(@account)

    # Pre-anchor balance materialized by a prior full sync.
    pre_anchor    = create_balance(account: @account, date: 8.days.ago.to_date, balance: 3000)
    preserved_mid = create_balance(account: @account, date: 6.days.ago.to_date, balance: 4000)

    recalculated = [
      Balance::BalanceData.new(
        account: @account,
        date: 2.days.ago.to_date, balance: 15000, cash_balance: 15000, currency: "USD",
        start_cash_balance: 12000, start_non_cash_balance: 0,
        cash_inflows: 3000, cash_outflows: 0, non_cash_inflows: 0, non_cash_outflows: 0,
        net_market_flows: 0, cash_adjustments: 0, non_cash_adjustments: 0, flows_factor: 1
      )
    ]

    Balance::ForwardCalculator.any_instance.expects(:calculate).returns(recalculated)
    Balance::ForwardCalculator.any_instance.stubs(:incremental?).returns(true)
    Holding::Materializer.any_instance.expects(:materialize_holdings).returns([]).once

    Balance::Materializer.new(@account, strategy: :forward, window_start_date: 2.days.ago.to_date).materialize_balances

    assert_not_nil @account.balances.find_by(id: pre_anchor.id),
      "Balance before the opening anchor must be preserved during incremental purge"
    assert_not_nil @account.balances.find_by(id: preserved_mid.id),
      "Balance between anchor and window must be preserved"
  end

  test "falls back to full recalculation when window_start_date is given but no prior balance exists" do
    @account.entries.create!(
      name: "Opening Balance",
      date: 5.days.ago.to_date,
      amount: 20000,
      currency: "USD",
      entryable: Valuation.new(kind: "opening_anchor")
    )
    @account.entries.create!(
      name: "Test transaction",
      date: 3.days.ago.to_date,
      amount: -1000,
      currency: "USD",
      entryable: Transaction.new
    )

    cover_inputs(@account)

    # A stale pre-window balance with a wrong value.
    # In successful incremental mode this would be preserved as-is;
    # in fallback (no prior balance) the full recalc must overwrite it.
    wrong_pre_window = create_balance(account: @account, date: 4.days.ago.to_date, balance: 99999)

    # A stale balance before opening_anchor_date — must be purged in both modes.
    stale_before_anchor = create_balance(account: @account, date: 8.days.ago.to_date, balance: 99999)

    Holding::Materializer.any_instance.stubs(:materialize_holdings).returns([])

    # No prior balance exists for window_start_date - 1 (3.days.ago) → calculator falls back to full recalc.
    Balance::Materializer.new(@account, strategy: :forward, window_start_date: 2.days.ago.to_date).materialize_balances

    # After fallback the pre-window balance must be recalculated with the correct value, not preserved.
    recalculated = @account.balances.find_by(date: wrong_pre_window.date)
    assert_not_nil recalculated, "Balance at 4.days.ago should exist after full recalculation"
    assert_equal 20000, recalculated.balance, "Balance should reflect full recalculation, not the stale value (99999)"

    # Stale balance before opening_anchor_date should be purged.
    assert_nil @account.balances.find_by(id: stale_before_anchor.id),
      "Balance before opening_anchor_date should be purged"
  end

  test "purges stale balances outside calculated range" do
    # Create existing balances that will be stale
    stale_old = create_balance(account: @account, date: 5.days.ago.to_date, balance: 5000)
    stale_future = create_balance(account: @account, date: 2.days.from_now.to_date, balance: 15000)

    # Calculator will return balances for only these dates
    expected_balances = [
      Balance::BalanceData.new(
        account: @account, date: 2.days.ago.to_date, balance: 10000, cash_balance: 10000, currency: "USD",
        start_cash_balance: 10000, start_non_cash_balance: 0, cash_inflows: 0,
        cash_outflows: 0, non_cash_inflows: 0, non_cash_outflows: 0,
        net_market_flows: 0, cash_adjustments: 0, non_cash_adjustments: 0, flows_factor: 1
      ),
      Balance::BalanceData.new(
        account: @account, date: 1.day.ago.to_date, balance: 1000, cash_balance: 1000, currency: "USD",
        start_cash_balance: 10000, start_non_cash_balance: 0, cash_inflows: 0,
        cash_outflows: 9000, non_cash_inflows: 0, non_cash_outflows: 0,
        net_market_flows: 0, cash_adjustments: 0, non_cash_adjustments: 0, flows_factor: 1
      ),
      Balance::BalanceData.new(
        account: @account, date: Date.current, balance: 1000, cash_balance: 1000, currency: "USD",
        start_cash_balance: 1000, start_non_cash_balance: 0, cash_inflows: 0,
        cash_outflows: 0, non_cash_inflows: 0, non_cash_outflows: 0,
        net_market_flows: 0, cash_adjustments: 0, non_cash_adjustments: 0, flows_factor: 1
      )
    ]

    Balance::ForwardCalculator.any_instance.expects(:calculate).returns(expected_balances)
    Holding::Materializer.any_instance.expects(:materialize_holdings).returns([]).once

    # Should end up with 3 balances (stale ones deleted, new ones created)
    assert_difference "@account.balances.count", 1 do
      Balance::Materializer.new(@account, strategy: :forward).materialize_balances
    end

    # Verify stale balances were deleted
    assert_nil @account.balances.find_by(id: stale_old.id)
    assert_nil @account.balances.find_by(id: stale_future.id)

    # Verify expected balances were persisted
    assert_balance_fields_persisted(expected_balances)
  end

  test "reverse materialization persists opening boundary adjustment" do
    account = families(:empty).accounts.create!(
      name: "Linked Depository",
      balance: 1000,
      cash_balance: 1000,
      currency: "USD",
      accountable: Depository.new
    )
    opening_date = Date.new(2024, 1, 1)
    boundary_date = opening_date + 1.day
    transaction_date = opening_date + 2.days
    current_anchor_date = opening_date + 3.days

    account.entries.create!(
      name: "Current Balance",
      date: current_anchor_date,
      amount: 1000,
      currency: "USD",
      entryable: Valuation.new(kind: "current_anchor")
    )
    account.entries.create!(
      name: "Transaction",
      date: transaction_date,
      amount: 200,
      currency: "USD",
      entryable: Transaction.new
    )
    account.entries.create!(
      name: "Opening Balance",
      date: opening_date,
      amount: 1000,
      currency: "USD",
      entryable: Valuation.new(kind: "opening_anchor")
    )

    Holding::Materializer.any_instance.expects(:materialize_holdings).returns([]).once

    Balance::Materializer.new(account, strategy: :reverse).materialize_balances

    opening_balance = account.balances.find_by!(date: opening_date)
    boundary_balance = account.balances.find_by!(date: boundary_date)
    transaction_balance = account.balances.find_by!(date: transaction_date)

    assert_equal 1000, opening_balance.end_balance
    assert_equal 1000, boundary_balance.start_balance
    assert_equal 1200, boundary_balance.end_balance
    assert_equal 200, boundary_balance.cash_adjustments
    assert_equal 0, boundary_balance.cash_inflows
    assert_equal 0, boundary_balance.cash_outflows
    assert_equal 1200, transaction_balance.start_balance
    assert_equal 1000, transaction_balance.end_balance
  end

  # A windowed forward run seeds from the stored balance on the day before its
  # window. The tests below run real syncs. Where one marks that stored seed,
  # a seeded run carries the mark forward and a full replay erases it.

  test "a windowed sync with every input covered seeds from the stored prior-day balance" do
    account, expense = synced_cash_account
    mark_seed(account, before: expense.date)

    expense.update!(name: "Weekly groceries") # descriptive only: no new revision
    expense.sync_account_later
    assert account.balances_cover_inputs?
    account.syncs.visible.sole.perform

    assert_equal [ 9_000, 8_600 ], end_balances(account, expense.date - 1, expense.date)
    assert account.balances_cover_inputs?
  end

  test "an uncovered write inside the window replays the whole history before it is certified" do
    account, expense = synced_cash_account
    mark_seed(account, before: expense.date)

    expense.update!(amount: 500)
    expense.sync_account_later
    assert_not account.balances_cover_inputs?
    account.syncs.visible.sole.perform

    assert_equal [ 10_000, 9_500 ], end_balances(account, expense.date - 1, expense.date)
    assert_equal 9_500, account.reload.balance
    assert account.balances_cover_inputs?
  end

  test "a write committed before the lock is in that run even when its own sync request comes later" do
    account, expense = synced_cash_account
    # Starts after the last entry, where a seeded run recalculates no day at all.
    sync = account.sync_later(window_start_date: expense.date + 1)
    rent = add_expense(account, date: 6.days.ago.to_date, amount: 2_000)
    sync.perform

    assert account.balances_cover_inputs?
    assert_equal [ 8_000, 7_600 ], end_balances(account, rent.date, expense.date)
    assert_equal 7_600, account.reload.balance

    assert_no_changes -> { account.balances.order(:date).pluck(:date, :end_balance) } do
      rent.sync_account_later
      account.syncs.visible.sole.perform
    end
    assert account.balances_cover_inputs?
  end

  test "a write after the run reads the revision stays uncovered until the follow-up sync covers it" do
    account, expense = synced_cash_account
    revision = account.reload.balance_inputs_revision
    sync = account.sync_later(window_start_date: expense.date)
    # Holdings are materialized after the lock and the revision read. A real
    # writer would wait on the lock here and commit after this run.
    Holding::Materializer.any_instance.stubs(:materialize_holdings).with do
      Account.bump_balance_inputs_revision!([ account.id ])
      true
    end.returns([])

    sync.perform

    assert sync.reload.completed?
    inputs, materialized = Account.where(id: account.id).pick(:balance_inputs_revision, :balances_materialized_revision)
    assert_equal revision, materialized
    assert_operator inputs, :>, materialized
    follow_up = account.syncs.visible.sole
    assert_nil follow_up.window_start_date

    Holding::Materializer.any_instance.unstub(:materialize_holdings)
    follow_up.perform
    assert account.balances_cover_inputs?
  end

  test "a failed run rolls back its balances and certification, queues nothing, and the next sync replays the write" do
    account, expense = synced_cash_account
    rent = add_expense(account, date: 6.days.ago.to_date, amount: 2_000)
    stored = account.balances.order(:date).pluck(:date, :end_balance)
    sync = account.sync_later(window_start_date: expense.date)
    # Fails after the balances are written, inside the same transaction.
    Account.any_instance.stubs(:update!).raises(ActiveRecord::ActiveRecordError, "simulated write failure")

    assert_no_difference -> { account.syncs.count } do
      sync.perform
    end

    assert sync.reload.failed?
    assert_equal stored, account.balances.order(:date).pluck(:date, :end_balance)
    assert_not account.balances_cover_inputs?

    Account.any_instance.unstub(:update!)
    account.sync_later(window_start_date: expense.date).perform

    assert account.balances_cover_inputs?
    assert_equal [ 8_000, 7_600 ], end_balances(account, rent.date, expense.date)
  end

  test "a sync cancelled while it materializes keeps the revision it covered and queues nothing" do
    account, expense = synced_cash_account
    rent = add_expense(account, date: 6.days.ago.to_date, amount: 2_000)
    sync = account.sync_later(window_start_date: expense.date)
    Holding::Materializer.any_instance.stubs(:materialize_holdings).with do
      Sync.find(sync.id).request_cancel!
      true
    end.returns([])

    assert_no_difference -> { account.syncs.count } do
      sync.perform
    end

    assert sync.reload.stale?
    assert account.balances_cover_inputs?
    assert_equal [ 8_000, 7_600 ], end_balances(account, rent.date, expense.date)
  end

  private
    # As a full sync leaves it: every input so far is covered.
    def cover_inputs(account)
      account.update_columns(balances_materialized_revision: account.reload.balance_inputs_revision)
    end

    # A manual account in its family's currency, fully synced: 10,000 opening
    # ten days ago and a 400 expense three days ago.
    def synced_cash_account
      Account::MarketDataImporter.any_instance.stubs(:import_all)
      family = families(:empty)
      account = family.accounts.create!(
        name: "Cash", balance: 10_000, cash_balance: 10_000, currency: family.currency, accountable: Depository.new
      )
      account.entries.create!(
        name: "Opening balance", date: 10.days.ago.to_date, amount: 10_000, currency: account.currency,
        entryable: Valuation.new(kind: "opening_anchor")
      )
      expense = add_expense(account, date: 3.days.ago.to_date, amount: 400)
      account.sync_later.perform
      assert account.balances_cover_inputs?
      [ account, expense ]
    end

    def add_expense(account, date:, amount:)
      account.entries.create!(name: "Expense", date: date, amount: amount, currency: account.currency, entryable: Transaction.new)
    end

    # Lowers the stored balance on the day before `before` by 1,000.
    def mark_seed(account, before:)
      account.balances.find_by!(date: before - 1).update_columns(cash_adjustments: -1_000)
    end

    def end_balances(account, *dates)
      dates.map { |date| account.balances.find_by!(date: date).end_balance }
    end

    def assert_balance_fields_persisted(expected_balances)
      expected_balances.each do |expected|
        persisted = @account.balances.find_by(date: expected.date)
        assert_not_nil persisted, "Balance for #{expected.date} should be persisted"

        # Check all balance component fields
        assert_equal expected.balance, persisted.balance
        assert_equal expected.cash_balance, persisted.cash_balance
        assert_equal expected.start_cash_balance, persisted.start_cash_balance
        assert_equal expected.start_non_cash_balance, persisted.start_non_cash_balance
        assert_equal expected.cash_inflows, persisted.cash_inflows
        assert_equal expected.cash_outflows, persisted.cash_outflows
        assert_equal expected.non_cash_inflows, persisted.non_cash_inflows
        assert_equal expected.non_cash_outflows, persisted.non_cash_outflows
        assert_equal expected.net_market_flows, persisted.net_market_flows
        assert_equal expected.cash_adjustments, persisted.cash_adjustments
        assert_equal expected.non_cash_adjustments, persisted.non_cash_adjustments
        assert_equal expected.flows_factor, persisted.flows_factor
      end
    end
end
