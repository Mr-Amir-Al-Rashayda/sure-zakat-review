require "test_helper"
require Rails.root.join("test/support/zakat_test_helper").to_s

# Debts due on the date, read from the user's own liabilities in Sure, and the
# Hijri Hawl with its start, dips, depletion and suggestion (spec §6, §8).
class ZakatAssessment::DebtsAndHawlTest < ActiveSupport::TestCase
  include ZakatTestHelper

  setup do
    setup_zakat_clock
    with_test_publication(7_000)
    @cash = zakat_account("Cash JOD", opening: 9_000)
  end

  def report(**options)
    zakat_report({ @cash => "all_mine" }, **options)
  end

  def debt_line(evaluation, account)
    evaluation.debt_lines.find { |line| line.account == account }
  end

  # --- Debts --------------------------------------------------------------

  test "a card bill due and unpaid on the date is suggested from Sure with its due date" do
    card = zakat_card("Visa")
    add_entry(card, date: Date.new(2026, 10, 20), amount: 100) # billed 5 Nov, due 25 Nov
    run_syncs(card)
    evaluation = evaluate(report)
    line = debt_line(evaluation, card)

    assert_equal :due, line.status
    assert_equal :record, line.kind
    assert_equal BigDecimal("100"), line.amount
    assert_equal Date.new(2026, 11, 25), line.due_on
    assert_equal BigDecimal("8900"), evaluation.result.base
  end

  test "a bill not yet due, a paid bill and a partly paid bill are each read for the date" do
    card = zakat_card("Visa", close_day: 1, due_day: 20)
    add_entry(card, date: Date.new(2026, 11, 15), amount: 300) # billed 1 Dec, due 20 Dec
    run_syncs(card)
    assert_equal :not_due, debt_line(evaluate(report), card).status

    add_entry(card, date: Date.new(2026, 10, 10), amount: 200)   # billed 1 Nov, due 20 Nov
    add_entry(card, date: Date.new(2026, 11, 18), amount: -200)  # paid before the due date
    run_syncs(card)
    line = debt_line(evaluate(report(as_of: Date.new(2026, 11, 25))), card)
    assert_equal :paid, line.status

    add_entry(card, date: Date.new(2026, 11, 21), amount: 0.01) # keep the card syncing; no effect on the bill
    card2 = zakat_card("Mastercard")
    add_entry(card2, date: Date.new(2026, 10, 20), amount: 400) # billed 5 Nov, due 25 Nov
    add_entry(card2, date: Date.new(2026, 11, 10), amount: -150) # partly paid
    run_syncs(card, card2)
    partial = debt_line(evaluate(report), card2)
    assert_equal :due, partial.status
    assert_equal BigDecimal("250"), partial.amount
  end

  test "a payment after the date does not reduce what was due on it" do
    card = zakat_card("Visa")
    add_entry(card, date: Date.new(2026, 10, 20), amount: 100)
    add_entry(card, date: AS_OF + 2, amount: -100)
    run_syncs(card)

    assert_equal BigDecimal("100"), debt_line(evaluate(report), card).amount
  end

  test "excluding or correcting a suggestion is kept for that bill, and a correction counts as the user's figure" do
    card = zakat_card("Visa")
    add_entry(card, date: Date.new(2026, 10, 20), amount: 100)
    run_syncs(card)
    assessment = report
    item = assessment.debt_items.create!(kind: "record", account: card, due_on: Date.new(2026, 11, 25), included: false)

    assert_equal :excluded, debt_line(evaluate(assessment), card).status
    assert_equal BigDecimal("9000"), evaluate(assessment.tap { |a| confirm_debts(a) }).result.base

    item.update!(included: true, amount: 60, share_percent: 50)
    line = debt_line(evaluate(assessment), card)
    assert_equal :corrected, line.kind
    assert_equal BigDecimal("30"), line.owed
  end

  test "a changed debt asks for the debts confirmation again, and nothing else" do
    card = zakat_card("Visa")
    add_entry(card, date: Date.new(2026, 10, 20), amount: 100)
    run_syncs(card)
    assessment = report
    assert evaluate(assessment).debts_confirmed?

    add_entry(card, date: Date.new(2026, 11, 20), amount: -40)
    run_syncs(card)
    evaluation = evaluate(assessment)
    assert_equal [ :debts_changed ], evaluation.reasons.map(&:key)
  end

  test "a loan waits for the user: its balance is never deducted, only an installment they say was due" do
    loan = zakat_loan("Car loan", balance: 12_000)
    run_syncs(loan)
    assessment = report(debts: false)
    evaluation = evaluate(assessment)

    assert_equal :review, debt_line(evaluation, loan).status
    assert_includes evaluation.reasons.map(&:key), :debt_review
    assert_nil evaluation.result.base

    assessment.debt_items.create!(kind: "record", account: loan, due_on: AS_OF, amount: 250)
    confirm_debts(assessment)
    evaluation = evaluate(assessment)
    assert_equal :resolved, debt_line(evaluation, loan).kind
    assert_equal BigDecimal("8750"), evaluation.result.base
  end

  test "a debt the user adds in another currency is converted on the date, at their share" do
    seed_quote("USD", on: AS_OF, rate: "0.709")
    assessment = report(debts: false)
    assessment.debt_items.create!(kind: "manual", name: "Loan from a friend", amount: 1_000, currency: "USD", due_on: AS_OF - 10, share_percent: 50)
    confirm_debts(assessment)

    assert_equal BigDecimal("354.5"), evaluate(assessment).result.debt_total
  end

  test "a debt added for a later date is rejected" do
    assessment = report
    item = assessment.debt_items.build(kind: "manual", name: "Next month's rent", amount: 100, currency: "JOD", due_on: AS_OF + 1)

    refute item.valid?
    assert item.errors.added?(:due_on, :after_assessment)
  end

  test "debts of another member are never read into the user's report" do
    member_card = zakat_card("Member's card", owner: users(:family_member))
    shared = zakat_card("Shared card")
    add_entry(member_card, date: Date.new(2026, 10, 20), amount: 500)
    run_syncs(member_card, shared)

    assert_nil debt_line(evaluate(report), member_card)
  end

  # --- Hawl ---------------------------------------------------------------

  test "the Hawl completes one Hijri year after its start: on, before and after that date" do
    on_due = evaluate(report).result
    assert_equal :complete, on_due.hawl.status
    assert_equal AS_OF, on_due.hawl.due_date
    assert_equal :zakat_due, on_due.verdict

    before = evaluate(report(as_of: AS_OF - 1)).result
    assert_equal :hawl_in_progress, before.verdict

    after = evaluate(report(as_of: AS_OF + 2)).result
    assert_equal :past_due, after.hawl.status
    assert_equal :estimated, after.verdict
  end

  test "a dip below Nisab with cash remaining does not reset the Hawl" do
    add_entry(@cash, date: Date.new(2026, 5, 1), amount: 8_500) # 500 left
    add_entry(@cash, date: Date.new(2026, 9, 1), amount: -8_000)
    run_syncs(@cash)
    evaluation = evaluate(report)

    assert_equal :records, evaluation.continuity
    assert_equal :complete, evaluation.result.hawl.status
  end

  test "cash recorded at zero asks the user instead of assuming it all ran out" do
    add_entry(@cash, date: Date.new(2026, 5, 1), amount: 9_000)
    add_entry(@cash, date: Date.new(2026, 6, 1), amount: -9_500)
    run_syncs(@cash)
    evaluation = evaluate(report)

    assert_equal :zero_recorded, evaluation.continuity
    assert_equal Date.new(2026, 5, 1), evaluation.zero_day
    assert_equal :needs_confirmation, evaluation.result.hawl.status
    assert_equal :estimated, evaluation.result.verdict
  end

  test "the user's answer that cash never all ran out settles a recorded zero, until a later one appears" do
    add_entry(@cash, date: Date.new(2026, 5, 1), amount: 9_000)
    add_entry(@cash, date: Date.new(2026, 6, 1), amount: -9_500)
    run_syncs(@cash)
    assessment = report
    assessment.update!(hawl_depletion_status: "not_depleted", hawl_continuity_confirmed_through: AS_OF)

    assert_equal :complete, evaluate(assessment).result.hawl.status

    assessment.update!(hawl_continuity_confirmed_through: Date.new(2026, 4, 30))
    assert_equal :needs_confirmation, evaluate(assessment).result.hawl.status
  end

  test "Not sure whether cash ran out keeps the start on screen and asks only that" do
    assessment = report
    assessment.update!(hawl_depletion_status: "unknown")
    evaluation = evaluate(assessment)

    assert_equal :needs_confirmation, evaluation.result.hawl.status
    assert_equal HAWL_START, evaluation.result.hawl.start_date
    assert_equal :user, evaluation.continuity
  end

  test "a card bill paid on the statement close day is not deducted again" do
    card = zakat_card("Visa", close_day: 5, due_day: 25)
    add_entry(card, date: Date.new(2026, 9, 20), amount: 300)   # billed 5 Oct, due 25 Oct
    add_entry(card, date: Date.new(2026, 11, 5), amount: -300)  # paid on the next close day
    add_entry(card, date: Date.new(2026, 10, 20), amount: 50)   # billed 5 Nov, due 25 Nov
    run_syncs(card)
    line = debt_line(evaluate(report(as_of: Date.new(2026, 11, 10))), card)

    assert_equal :not_due, line.status
  end

  test "confirmed depletion starts a new Hawl from the day Nisab was reached again" do
    add_entry(@cash, date: Date.new(2026, 5, 1), amount: 9_000)
    add_entry(@cash, date: Date.new(2026, 6, 1), amount: -9_500)
    run_syncs(@cash)
    assessment = report
    assessment.update!(hawl_depletion_status: "depleted", hawl_restart_date: Date.new(2026, 6, 1))
    hawl = evaluate(assessment).result.hawl

    assert_equal Date.new(2026, 6, 1), hawl.start_date
    assert_equal ZakatAssessment::Hijri.from_date(Date.new(2026, 6, 1)).anniversary.to_date, hawl.due_date
    assert_equal :in_progress, hawl.status
  end

  test "a start before Sure's records needs the user's answer about the whole year" do
    late = zakat_account("Opened late", opening: 9_000, opened_on: Date.new(2026, 3, 1))
    assessment = zakat_report({ late => "all_mine", @cash => { included: false } })
    evaluation = evaluate(assessment)
    assert_equal :user, evaluation.continuity
    assert_equal :needs_confirmation, evaluation.result.hawl.status

    assessment.update!(hawl_depletion_status: "not_depleted")
    assert_equal :complete, evaluate(assessment).result.hawl.status
  end

  test "a correction to the balances on the start date asks for the start again" do
    assessment = report
    add_entry(@cash, date: HAWL_START - 5, amount: 1_000)
    run_syncs(@cash)

    assert_equal :needs_confirmation, evaluate(assessment).result.hawl.status
  end

  test "a later change to ending cash recomputes without asking about the start" do
    assessment = report
    add_entry(@cash, date: AS_OF - 1, amount: 1_000)
    run_syncs(@cash)
    result = evaluate(assessment).result

    assert_equal :complete, result.hawl.status
    assert_equal BigDecimal("8000"), result.base
  end

  test "a local Hijri correction moves the Hijri dates and how a Hijri start is read, not the length of the year" do
    assessment = report
    assessment.update!(hijri_offset_days: -1)

    assert_equal 22, assessment.hijri(HAWL_START).day
    assert_equal AS_OF, assessment.calculated_hawl_due_date

    hijri_start = ZakatAssessment::DateInput.new(
      { start_calendar: "hijri", start_hijri_year: "1447", start_hijri_month: "6", start_hijri_day: "23" },
      prefix: :start, offset: -1
    ).date
    assessment.update!(hawl_start_date: hijri_start)
    assert_equal HAWL_START + 1, hijri_start
    assert_equal AS_OF + 1, assessment.calculated_hawl_due_date
    assert_equal :hawl_in_progress, evaluate(assessment).result.verdict
  end

  test "a completion date the user corrects is used instead of the calculated one" do
    assessment = report
    assessment.update!(hawl_due_date: AS_OF + 1)

    assert_equal :hawl_in_progress, evaluate(assessment).result.verdict
  end

  test "a due date entered earlier is kept and shown beside the calculated one" do
    assessment = report
    assessment.update!(hawl_due_date: AS_OF - 1)

    assert_equal AS_OF - 1, assessment.hawl_due_date_in_use
    assert_equal AS_OF, assessment.calculated_hawl_due_date
  end

  test "without a start, Sure suggests the earliest day its records show cash at that day's Nisab" do
    ZakatAssessment::Nisab.unstub(:publications)
    ZakatAssessment::Nisab.stubs(:publications).returns([])
    ZakatAssessment::Rates.stubs(:series_fetched?).returns(true)
    cash = zakat_account("Late cash", opening: 2_000, opened_on: Date.new(2026, 1, 5))
    add_entry(cash, date: Date.new(2026, 2, 10), amount: -6_000)
    run_syncs(cash)
    (Date.new(2026, 1, 1)..AS_OF).step(3).each { |day| seed_gold_for_nisab(7_000, on: day) }
    assessment = zakat_report({ cash => "all_mine", @cash => { included: false } }, hawl_start: nil)
    suggestion = evaluate(assessment).hawl_suggestion

    assert_equal Date.new(2026, 2, 10), suggestion.date
    refute suggestion.earliest_in_records
    assert_equal :unknown, evaluate(assessment).result.hawl.status
  end

  test "the suggestion waits for day-by-day prices instead of trusting one cached quote" do
    ZakatAssessment::Nisab.unstub(:publications)
    ZakatAssessment::Nisab.stubs(:publications).returns([])
    seed_gold_for_nisab(7_000, on: AS_OF)
    evaluation = evaluate(report(hawl_start: nil))

    assert_nil evaluation.hawl_suggestion
    assert_equal :pending, evaluation.suggestion_status
    assert evaluation.needs_rate_series?

    ZakatAssessment::Rates.mark_series_fetched("XAU", *evaluation.suggestion_window)
    assert ZakatAssessment::Rates.series_fetched?("XAU", *evaluation.suggestion_window)
  end

  test "a suggestion on the first recorded day says history may start earlier" do
    ZakatAssessment::Nisab.unstub(:publications)
    ZakatAssessment::Nisab.stubs(:publications).returns([])
    ZakatAssessment::Rates.stubs(:series_fetched?).returns(true)
    (Date.new(2025, 11, 1)..AS_OF).step(3).each { |day| seed_gold_for_nisab(7_000, on: day) }
    suggestion = evaluate(report(hawl_start: nil)).hawl_suggestion

    assert_equal Date.new(2025, 11, 1), suggestion.date
    assert suggestion.earliest_in_records
  end
end
