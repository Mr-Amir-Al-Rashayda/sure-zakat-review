require "test_helper"
require Rails.root.join("test/support/zakat_test_helper").to_s

# Reading verified cash from Sure's materialized balances (spec §15–§16).
# Balances come only from running the real sync; scenario ids refer to the
# research reference §20.
class ZakatAssessment::CashReaderTest < ActiveSupport::TestCase
  include ZakatTestHelper

  setup { setup_zakat_clock }

  def snapshot_for(accounts, as_of: Date.new(2026, 12, 4))
    zakat_assessment_for(accounts, as_of: as_of).evaluation.snapshot
  end

  test "T04 T53 pools two JOD accounts from their stored balances, whatever the family currency" do
    assert_equal "USD", zakat_user.family.currency
    a = zakat_account("Cash A", opening: 4_000, opened_on: Date.new(2026, 11, 1))
    b = zakat_account("Cash B", opening: 4_000, opened_on: Date.new(2026, 11, 1), subtype: "savings")

    snapshot = snapshot_for([ a, b ])

    assert_equal :ready, snapshot.data_status
    assert_empty snapshot.blocking_reasons
    assert_equal BigDecimal("8000"), snapshot.cash_total
    assert snapshot.readings.all?(&:ok?)
  end

  test "carries the last stored balance forward only when nothing happened after it" do
    account = zakat_account("Cash", opening: 9_000, opened_on: Date.new(2026, 11, 1))
    add_entry(account, date: Date.new(2026, 11, 20), amount: 500)
    run_syncs(account)

    reading = snapshot_for([ account ]).readings.first
    assert reading.ok?
    assert_equal BigDecimal("8500"), reading.balance
    assert_equal Date.new(2026, 11, 20), reading.balance_date
    assert reading.carried_forward?(Date.new(2026, 12, 4))
  end

  test "T51 a date before the first recorded balance has no basis, not a zero" do
    account = zakat_account("Late anchor", opening: 5_000, opened_on: Date.new(2026, 11, 10))
    add_entry(account, date: Date.new(2026, 11, 1), amount: 100) # Sure seeds rows before the anchor from zero
    run_syncs(account)
    assert account.balances.where(date: Date.new(2026, 11, 5)).exists?, "Sure stores a generated row before the anchor"

    snapshot = snapshot_for([ account ], as_of: Date.new(2026, 11, 5))
    assert_includes snapshot.blocking_reasons, :no_balance_basis
    assert_nil snapshot.cash_total

    # A reconciliation dated 3 November gives that period its own basis.
    Account::ReconciliationManager.new(account).reconcile_balance(balance: 6_000, date: Date.new(2026, 11, 3))
    run_syncs(account)
    snapshot = snapshot_for([ account ], as_of: Date.new(2026, 11, 5))
    assert_empty snapshot.blocking_reasons
    assert_equal BigDecimal("6000"), snapshot.cash_total
  end

  test "a recorded zero is a valid balance" do
    account = zakat_account("Empty", opening: 0, opened_on: Date.new(2026, 11, 1))

    snapshot = snapshot_for([ account ])
    assert_empty snapshot.blocking_reasons
    assert_equal BigDecimal("0"), snapshot.cash_total
  end

  test "T52 activity in another currency makes the account incomplete, a future one does not" do
    account = zakat_account("JOD with USD", opening: 9_000, opened_on: Date.new(2026, 11, 1))
    add_entry(account, date: Date.new(2026, 12, 8), amount: 50, currency: "USD") # after the assessment date
    run_syncs(account)

    assert_empty snapshot_for([ account ]).blocking_reasons

    add_entry(account, date: Date.new(2026, 11, 15), amount: 50, currency: "USD")
    run_syncs(account)
    snapshot = snapshot_for([ account ])
    assert_includes snapshot.blocking_reasons, :foreign_currency_activity
    assert_nil snapshot.readings.first.balance, "an unverified account adds nothing to the trusted part"
  end

  test "a negative balance needs review" do
    account = zakat_account("Overdrawn", opening: 100, opened_on: Date.new(2026, 11, 1))
    add_entry(account, date: Date.new(2026, 11, 5), amount: 300)
    run_syncs(account)

    assert_includes snapshot_for([ account ]).blocking_reasons, :negative_balance
  end

  test "T47 an account closed today still counts for a past date" do
    account = zakat_account("Closed later", opening: 8_000, opened_on: Date.new(2026, 11, 1))
    account.disable!

    snapshot = snapshot_for([ account ])
    assert_empty snapshot.blocking_reasons
    assert_equal BigDecimal("8000"), snapshot.cash_total
  end

  test "T31 a same-day transfer between selected accounts keeps the total" do
    a = zakat_account("From", opening: 8_000, opened_on: Date.new(2026, 11, 1))
    b = zakat_account("To", opening: 2_000, opened_on: Date.new(2026, 11, 1), subtype: "savings")
    confirmed_transfer(from: a, to: b, amount: 1_000, out_on: Date.new(2026, 11, 20), in_on: Date.new(2026, 11, 20))
    run_syncs(a, b)

    snapshot = snapshot_for([ a, b ])
    assert_empty snapshot.blocking_reasons
    assert_equal [ BigDecimal("7000"), BigDecimal("3000") ], snapshot.readings.sort_by(&:balance).reverse.map(&:balance)
    assert_equal BigDecimal("10000"), snapshot.cash_total
  end

  test "T32 a date between the two legs of a transfer is incomplete, the next day is not" do
    a = zakat_account("From", opening: 8_000, opened_on: Date.new(2026, 11, 1))
    b = zakat_account("To", opening: 2_000, opened_on: Date.new(2026, 11, 1), subtype: "savings")
    confirmed_transfer(from: a, to: b, amount: 1_000, out_on: Date.new(2026, 12, 2), in_on: Date.new(2026, 12, 3))
    run_syncs(a, b)

    gap = snapshot_for([ a, b ], as_of: Date.new(2026, 12, 2))
    assert_includes gap.blocking_reasons, :transfer_gap

    after = snapshot_for([ a, b ], as_of: Date.new(2026, 12, 3))
    assert_empty after.blocking_reasons
    assert_equal BigDecimal("10000"), after.cash_total
  end

  test "T42 T43 an id outside the user's scope is dropped and only counted as needing review" do
    mine = zakat_account("Mine", opening: 8_000, opened_on: Date.new(2026, 11, 1))
    assessment = zakat_assessment_for([ mine ])

    assessment.update_column(:account_ids, [ mine.id, SecureRandom.uuid ])

    snapshot = assessment.reload.evaluation.snapshot
    assert_includes snapshot.blocking_reasons, :selection_needs_review
    assert_equal [ mine.id ], snapshot.readings.map { |r| r.account.id }
  end

  test "T43 an account later excluded from reports leaves the selection" do
    mine = zakat_account("Mine", opening: 8_000, opened_on: Date.new(2026, 11, 1))
    assessment = zakat_assessment_for([ mine ])
    mine.update!(exclude_from_reports: true)

    snapshot = assessment.reload.evaluation.snapshot
    assert_includes snapshot.blocking_reasons, :selection_needs_review
    assert_empty snapshot.readings
    assert_nil snapshot.cash_total
  end

  # --- freshness: spec §15.2, T37, T46 ---------------------------------------

  test "T37 a write not yet in the balances is updating while a sync is queued" do
    account = zakat_account("Cash", opening: 9_000, opened_on: Date.new(2026, 11, 1))
    assessment = zakat_assessment_for([ account ])

    entry = add_entry(account, date: Date.new(2026, 11, 15), amount: 2_000)
    entry.sync_account_later # queued, not yet performed

    assert_equal :updating, assessment.reload.evaluation.result.data_status
    assert_nil assessment.evaluation.result.due_amount

    perform_enqueued_jobs(only: SyncJob)
    result = assessment.reload.evaluation.result
    assert_equal :ready, result.data_status
    assert_equal BigDecimal("7000"), result.cash_total
  end

  test "T37 a write with no sync coming is stale, and a failed sync is failed" do
    account = zakat_account("Cash", opening: 9_000, opened_on: Date.new(2026, 11, 1))
    assessment = zakat_assessment_for([ account ])

    add_entry(account, date: Date.new(2026, 11, 20), amount: 100) # no sync_account_later
    assert_equal :stale, assessment.reload.evaluation.result.data_status

    Balance::Materializer.any_instance.stubs(:materialize_balances).raises(StandardError, "boom")
    run_syncs(account)
    assert_equal "failed", account.syncs.ordered.first.status
    assert_equal :failed, assessment.reload.evaluation.result.data_status
  end

  test "T46 a write folded into a sync that missed it is synced again before the result is ready" do
    account = zakat_account("Cash", opening: 9_000, opened_on: Date.new(2026, 11, 1))
    assessment = zakat_assessment_for([ account ])

    # A sync is already running when the write arrives: sync_later folds the
    # write into it, and that run's materialization read the account before
    # the write (stubbed here as a run that records nothing new).
    running = account.sync_later
    running.start!
    entry = add_entry(account, date: Date.new(2026, 11, 20), amount: 2_000)
    assert_equal running, entry.account.sync_later, "the write folds into the running sync"

    Balance::Materializer.any_instance.stubs(:materialize_balances)
    running.perform rescue nil
    running.reload
    running.complete! if running.may_complete?
    running.finalize_if_all_children_finalized
    Balance::Materializer.any_instance.unstub(:materialize_balances)

    refute account.balances_cover_inputs?
    assert_not_equal :ready, assessment.reload.evaluation.result.data_status

    perform_enqueued_jobs(only: SyncJob)
    assert account.balances_cover_inputs?
    result = assessment.reload.evaluation.result
    assert_equal :ready, result.data_status
    assert_equal BigDecimal("7000"), result.cash_total
  end

  # --- updates through Sure's paths: T33, T34, T36, T54, T35, T55 -----------

  test "T33 T34 a backdated withdrawal lowers the amount, deleting it restores it, last entry included" do
    account = zakat_account("Cash", opening: 20_000, opened_on: Date.new(2025, 12, 1))
    assessment = zakat_assessment_for([ account ])
    assert_equal BigDecimal("500"), assessment.evaluation.result.due_amount

    entry = add_entry(account, date: Date.new(2026, 6, 1), amount: 4_000)
    run_syncs(account)
    result = assessment.reload.evaluation.result
    assert_equal BigDecimal("400"), result.due_amount
    assert_equal :due_under_policy, result.verdict, "the confirmations stay valid"

    entry.destroy!
    run_syncs(account)
    assert_equal BigDecimal("500"), assessment.reload.evaluation.result.due_amount
  end

  test "T36 editing an amount and moving a date both reach the result" do
    account = zakat_account("Cash", opening: 20_000, opened_on: Date.new(2025, 12, 1))
    assessment = zakat_assessment_for([ account ])
    entry = add_entry(account, date: Date.new(2026, 6, 1), amount: 4_000)
    run_syncs(account)

    entry.update!(amount: 2_000)
    entry.sync_account_later
    perform_enqueued_jobs(only: SyncJob)
    assert_equal BigDecimal("450"), assessment.reload.evaluation.result.due_amount

    entry.update!(date: Date.new(2026, 12, 6)) # moved after the assessment date
    entry.sync_account_later
    perform_enqueued_jobs(only: SyncJob)
    assert_equal BigDecimal("500"), assessment.reload.evaluation.result.due_amount
  end

  test "T54 an old reconciliation and its correction change the result after processing" do
    account = zakat_account("Cash", opening: 10_000, opened_on: Date.new(2025, 12, 1))
    assessment = zakat_assessment_for([ account ])
    assert_equal BigDecimal("250"), assessment.evaluation.result.due_amount

    manager = Account::ReconciliationManager.new(account)
    manager.reconcile_balance(balance: 12_000, date: Date.new(2026, 6, 1))
    run_syncs(account)
    assert_equal BigDecimal("300"), assessment.reload.evaluation.result.due_amount

    valuation_entry = account.entries.where(entryable_type: "Valuation", date: Date.new(2026, 6, 1)).first
    manager.reconcile_balance(balance: 11_000, date: Date.new(2026, 6, 1), existing_valuation_entry: valuation_entry)
    run_syncs(account)
    assert_equal BigDecimal("275"), assessment.reload.evaluation.result.due_amount
  end

  test "T35 a CSV import is updating until the balances are rebuilt, then matches manual entry" do
    account = zakat_account("Cash", opening: 20_000, opened_on: Date.new(2025, 12, 1))
    assessment = zakat_assessment_for([ account ])

    import = csv_import(account, "date,amount,name\n2026-06-01,4000,Rent\n")
    import.publish

    assert_not account.balances_cover_inputs?, "the import's write is marked in its own transaction"
    assert_equal :updating, assessment.reload.evaluation.result.data_status, "family sync queued, account not rebuilt yet"

    perform_enqueued_jobs(only: SyncJob)
    perform_enqueued_jobs(only: SyncJob) # the family sync schedules the account sync
    result = assessment.reload.evaluation.result
    assert_equal :ready, result.data_status
    assert_equal BigDecimal("400"), result.due_amount
  end

  test "T55 re-importing a matched entry counts once and keeps distinct equal entries" do
    account = zakat_account("Cash", opening: 20_000, opened_on: Date.new(2025, 12, 1))
    add_entry(account, date: Date.new(2026, 6, 1), amount: 1_000, name: "Rent")
    run_syncs(account)
    assessment = zakat_assessment_for([ account ])
    assert_equal BigDecimal("19000"), assessment.evaluation.result.cash_total

    # One row matches the existing entry; the second, equal row is distinct.
    csv_import(account, "date,amount,name\n2026-06-01,1000,Rent\n2026-06-01,1000,Rent\n").publish
    perform_enqueued_jobs(only: SyncJob)
    perform_enqueued_jobs(only: SyncJob)

    assert_equal 2, account.entries.where(name: "Rent").count
    assert_equal BigDecimal("18000"), assessment.reload.evaluation.result.cash_total
  end

  private
    def csv_import(account, csv)
      import = account.family.imports.create!(
        type: "TransactionImport", account: account, raw_file_str: csv,
        date_col_label: "date", amount_col_label: "amount", name_col_label: "name",
        date_format: "%Y-%m-%d", signage_convention: "inflows_negative"
      )
      import.generate_rows_from_csv
      import.reload
    end
end
