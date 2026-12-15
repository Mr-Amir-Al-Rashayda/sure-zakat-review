require "test_helper"
require Rails.root.join("test/support/zakat_test_helper").to_s

# Past Hawl years read from the records, each evaluated as of its own
# anniversary: its calculation status (never "nothing due" for want of a
# fact), the debts and rates of that day, and every chain of years.
class ZakatAssessment::PastYearsTest < ActiveSupport::TestCase
  include ZakatTestHelper

  # 23 Jumada al-Akhirah 1446: two Hijri years before AS_OF.
  START = ZakatAssessment::Hijri.new(1446, 6, 23).to_date

  setup do
    setup_zakat_clock
  end

  def cash_from_start(amount = 9_000)
    zakat_account("Cash JOD", opening: amount, opened_on: START, sync: false)
  end

  test "every completed year is read from the records, newest first, each with its own status" do
    with_test_publication(7_000, from: START - 10)
    cash = cash_from_start
    add_entry(cash, date: HAWL_START + 30, amount: 1_000)
    run_syncs(cash)
    years = evaluate(zakat_report({ cash => "all_mine" })).past_years

    assert_equal [ AS_OF, HAWL_START ], years.map(&:end_on)
    first, second = years.last, years.first
    assert_equal [ START, BigDecimal("9000"), BigDecimal("7000"), BigDecimal("225") ], [ first.start, first.wealth, first.nisab, first.due ]
    # The records begin on the first year's first day: its Hawl may have begun earlier.
    assert_equal :estimated, first.status
    assert_includes first.reasons, :opening_unknown
    assert_equal [ :due, BigDecimal("200") ], [ second.status, second.due ]
  end

  test "a year with no Nisab for its last day needs review and has no amount, never nothing due" do
    seed_series("XAU", rate: gold_per_ounce_for(7_000), from: START - 10, to: START + 3) # no gold price after that
    cash = cash_from_start
    run_syncs(cash)
    years = evaluate(zakat_report({ cash => "all_mine" })).past_years

    assert_equal 2, years.size
    years.each do |year|
      assert_equal :needs_review, year.status
      assert_nil year.due
      assert_includes year.reasons, :nisab_missing
    end
  end

  test "a card bill due and unpaid at an earlier anniversary stays in that year after it is paid" do
    with_test_publication(7_000, from: START - 10)
    cash = cash_from_start
    run_syncs(cash)
    card = zakat_card("Visa card")
    add_entry(card, date: Date.new(2025, 11, 2), amount: 100) # billed 5 Nov, due 25 Nov 2025
    add_entry(card, date: Date.new(2026, 1, 10), amount: -100, name: "Card payment") # paid after the anniversary
    run_syncs(card)
    report = zakat_report({ cash => "all_mine" })
    evaluation = evaluate(report)
    first, second = evaluation.past_years.last, evaluation.past_years.first

    assert_equal [ "Visa card" ], first.debts.map { |debt| debt.line.name }
    assert_equal [ BigDecimal("100"), BigDecimal("8900"), BigDecimal("222.5") ], [ first.debts_total, first.base, first.due ]
    assert_empty second.debts
    assert_empty evaluation.debt_lines.select { |line| line.status == :due }
  end

  test "a foreign-currency debt is converted at each anniversary's own rate" do
    with_test_publication(7_000, from: START - 10)
    cash = cash_from_start
    savings = zakat_account("Savings USD", opening: 1_000, currency: "USD", subtype: "savings", opened_on: START)
    run_syncs(cash)
    seed_series("USD", rate: "0.70", from: START - 10, to: Date.new(2026, 6, 1))
    seed_series("USD", rate: "0.72", from: Date.new(2026, 6, 2), to: TODAY)
    seed_quote("USD", on: AS_OF, rate: "0.72")
    report = zakat_report({ cash => "all_mine", savings => "all_mine" })
    report.debt_items.create!(kind: "manual", name: "Loan from a friend", amount: 100, currency: "USD", due_on: START + 100, share_percent: 100)
    years = evaluate(report).past_years

    assert_equal BigDecimal("70"), years.last.debts.sole.owed_jod
    assert_equal BigDecimal("72"), years.first.debts.sole.owed_jod
  end

  test "a year completed before a later depletion is kept" do
    with_test_publication(7_000, from: START - 10)
    cash = cash_from_start
    add_entry(cash, date: HAWL_START + 30, amount: 9_000) # all gone
    add_entry(cash, date: HAWL_START + 60, amount: -9_000) # back, a new Hawl begins
    run_syncs(cash)
    evaluation = evaluate(zakat_report({ cash => "all_mine" }))

    assert_equal HAWL_START + 60, evaluation.hawl_info.start
    assert_equal [ HAWL_START ], evaluation.past_years.map(&:end_on)
    assert_equal BigDecimal("225"), evaluation.past_years.sole.due
  end

  test "a year in which a grazing herd was held needs review before any amount" do
    with_test_publication(7_000, from: START - 10)
    cash = cash_from_start
    run_syncs(cash)
    report = zakat_report({ cash => "all_mine" })
    herd = ZakatAssessment::NewAsset.new(kind: "sheep_goats", name: "Flock", purpose: "grazing", head_count: 45, value: 9_000,
                                         currency: "JOD", valued_on: START, share_percent: 100)
    herd.assessment = report
    herd.user = zakat_user
    travel 1.second
    perform_enqueued_jobs(only: SyncJob) { assert herd.save, herd.errors.full_messages.to_sentence }

    years = evaluate(report).past_years

    assert_equal 2, years.size
    years.each do |year|
      assert_equal [ :needs_review, nil ], [ year.status, year.due ]
      assert_includes year.reasons, :asset_review
    end
  end

  test "the Hawl starts when eligible cash, without its bank interest, reaches Nisab, and says the interest timing needs review" do
    with_test_publication(7_000, from: START - 10)
    cash = cash_from_start(8_000) # 2,000 of it is interest: 6,000 is the owner's, below Nisab
    add_entry(cash, date: START + 40, amount: -1_500) # 7,500 of the owner's: Nisab reached
    run_syncs(cash)
    report = zakat_report({ cash => { share_percent: 100, interest_status: "present", interest_amount: 2_000 } })
    evaluation = evaluate(report)

    assert_equal START + 40, evaluation.hawl_info.start
    assert_includes evaluation.send(:conditions), :interest_history_unknown
    year = evaluation.past_years.last
    assert_equal [ START + 40, BigDecimal("7500") ], [ year.start, year.wealth ]
    assert_equal BigDecimal("7500"), year.holdings.sole.native
    assert_includes year.reasons, :interest_history_unknown
    assert_equal :estimated, year.status
  end

  test "a corrected completion date is the year's end in past years: it first appears on the corrected day" do
    with_test_publication(7_000, from: START - 10)
    cash = cash_from_start
    run_syncs(cash)
    report = zakat_report({ cash => "all_mine" }, as_of: HAWL_START)
    assert_equal [ HAWL_START ], evaluate(report).past_years.map(&:end_on)

    report.update!(hawl_start_date: START, hawl_due_date: HAWL_START + 1) # local sighting: one day later
    assert_empty evaluate(report).past_years
    assert_equal :in_progress, evaluate(report).result.hawl.status
    report.update!(as_of_date: HAWL_START + 1)
    evaluation = evaluate(report)
    assert_equal [ HAWL_START + 1 ], evaluation.past_years.map(&:end_on)
    assert_equal [ HAWL_START + 1, :complete ], [ evaluation.hawl_info.due, evaluation.result.hawl.status ]
  end

  test "a Hawl that begins right after days the records cannot value has an unknown opening, not a zero" do
    with_test_publication(7_000, from: START - 10)
    cash = cash_from_start
    run_syncs(cash)
    report = zakat_report({ cash => { share_percent: 100, ownership_effective_on: HAWL_START } })

    year = evaluate(report).past_years.sole

    assert_equal [ HAWL_START, AS_OF ], [ year.start, year.end_on ]
    assert_includes year.reasons, :opening_unknown
    assert_equal :estimated, year.status
  end

  # A running sync keeps the window it started with, so an expense dated
  # before that window can commit while it runs. The run must not certify
  # the new revision on balances that leave that expense out.
  test "a backdated expense committed during a dated sync is in the first rebuild that marks the report ready" do
    december = Date.new(2026, 12, 2)
    november = Date.new(2026, 11, 20)
    # A household currency unlike the account's would replay in full and hide this.
    zakat_user.family.update!(currency: "JOD")
    cash = zakat_account("Cash JOD", opening: 10_000)
    expense = add_entry(cash, date: december, amount: 400)
    run_syncs(cash)
    seed_gold_for_nisab(7_000)
    report = zakat_report({ cash => "all_mine" })
    assert_equal BigDecimal("9600"), evaluate(report).result.base

    seed = cash.balances.find_by!(currency: "JOD", date: december - 1)
    assert_equal [ BigDecimal("10000"), BigDecimal("0") ], [ seed.end_balance, seed.end_non_cash_balance ]
    assert_equal [ "JOD" ], cash.entries.distinct.pluck(:currency)

    travel 1.second
    expense.update!(amount: 500)
    expense.sync_account_later
    running = cash.syncs.visible.sole
    assert_equal december, running.window_start_date
    running.start!

    add_entry(cash, date: november, amount: 2_000).sync_account_later
    assert_equal december, running.reload.window_start_date, "a running sync's window does not widen"
    assert_not cash.balances_cover_inputs?
    assert_equal :updating, evaluate(report).history_status

    cash.perform_sync(running)
    running.finalize_if_all_children_finalized
    assert running.reload.completed?
    assert_equal running, cash.syncs.ordered.first, "the first rebuild is checked before any follow-up"
    first_rebuild = ledger_snapshot(cash, report, seed_date: december - 1)

    run_syncs(cash)
    full_rebuild = ledger_snapshot(cash, report, seed_date: december - 1)

    expected = {
      current: true, history_status: :ready, prior_balance: BigDecimal("8000"), balance: BigDecimal("7500"),
      report_base: BigDecimal("7500"), report_amount: BigDecimal("187.500"),
      annual_base: BigDecimal("7500"), annual_amount: BigDecimal("187.500")
    }
    assert_equal expected, full_rebuild, "the full-rebuild control"
    assert_equal full_rebuild, first_rebuild
  end

  private
    def ledger_snapshot(account, report, seed_date:)
      evaluation = evaluate(report)
      year = evaluation.past_years.find { |candidate| candidate.end_on == AS_OF }
      {
        current: account.balances_cover_inputs?,
        history_status: evaluation.history_status,
        prior_balance: account.balances.find_by!(currency: "JOD", date: seed_date).end_balance,
        balance: account.balances.where(currency: "JOD", date: ..AS_OF).order(date: :desc).first!.end_balance,
        report_base: evaluation.result.base, report_amount: evaluation.result.amount,
        annual_base: year&.base, annual_amount: year&.due
      }
    end
end
