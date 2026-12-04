require "test_helper"

# PS-CASH-V1 numeric rules and result states (spec §11–§13). Scenario ids
# (T01…) refer to docs/zakat/PS_Sure_Zakat_Research_AR_v0.4.md §20.2. The
# 7,000 JOD Nisab is a synthetic test value, as the spec's samples use it.
class ZakatAssessment::PolicyTest < ActiveSupport::TestCase
  Hawl = ZakatAssessment::Policy::Hawl

  DUE_DAY = Date.new(2026, 12, 4)

  def result(cash: "10000", nisab: "7000", nisab_kind: "published", debt_status: "none", debt_amount: nil,
             hawl: Hawl.new(status: :confirmed, due_date: DUE_DAY), data_status: :ready, reasons: [], currency: "JOD")
    ZakatAssessment::Policy.new(
      ZakatAssessment::Policy::Input.new(
        as_of: DUE_DAY, currency: currency, data_status: data_status,
        cash_total: cash && BigDecimal(cash), blocking_reasons: reasons,
        nisab_amount: nisab && BigDecimal(nisab), nisab_kind: nisab_kind,
        debt_status: debt_status, debt_amount: debt_amount && BigDecimal(debt_amount),
        hawl: hawl
      )
    ).result
  end

  test "T01 one unit below a published Nisab is a verified zero" do
    r = result(cash: "6999")
    assert_equal :below_nisab, r.verdict
    assert_equal :ready, r.data_status
    assert_equal BigDecimal("0"), r.due_amount
    assert_nil r.estimated_amount
  end

  test "T45 a single fils below Nisab is compared before rounding" do
    r = result(cash: "6999.999")
    assert_equal :below_nisab, r.verdict
    assert_equal BigDecimal("0"), r.due_amount
  end

  test "T02 equality meets Nisab" do
    r = result(cash: "7000")
    assert_equal :due_under_policy, r.verdict
    assert_equal BigDecimal("175"), r.due_amount
  end

  test "T03 2.5 percent of the whole base" do
    r = result(cash: "10000")
    assert_equal BigDecimal("250"), r.due_amount
    assert_equal BigDecimal("10000"), r.zakatable_base
    assert_equal %w[R01 R02 R03 R15], r.rule_refs
    assert_equal "PS-CASH-V1", r.methodology_version
  end

  test "T04 two accounts are pooled before the rules apply" do
    r = result(cash: (BigDecimal("4000") + BigDecimal("4000")).to_s)
    assert_equal BigDecimal("8000"), r.zakatable_base
    assert_equal BigDecimal("200"), r.due_amount
  end

  test "T45 JOD amounts keep three decimals and round after multiplying" do
    r = result(cash: "7123.457")
    assert_equal BigDecimal("178.086"), r.due_amount # 7123.457 × 0.025 = 178.086425
  end

  test "a currency with two decimals rounds to two" do
    r = result(cash: "7123.457", currency: "USD")
    assert_equal BigDecimal("178.09"), r.due_amount
  end

  test "T08 a confirmed due debt is deducted once" do
    r = result(cash: "10000", debt_status: "confirmed", debt_amount: "3000")
    assert_equal BigDecimal("3000"), r.eligible_due_debt
    assert_equal BigDecimal("7000"), r.zakatable_base
    assert_equal BigDecimal("175"), r.due_amount
  end

  test "T09 a debt that takes the base below Nisab" do
    r = result(cash: "10000", debt_status: "confirmed", debt_amount: "4000")
    assert_equal BigDecimal("6000"), r.zakatable_base
    assert_equal :below_nisab, r.verdict
    assert_equal BigDecimal("0"), r.due_amount
  end

  test "the base never goes below zero" do
    r = result(cash: "1000", debt_status: "confirmed", debt_amount: "4000")
    assert_equal BigDecimal("0"), r.zakatable_base
    assert_equal :below_nisab, r.verdict
  end

  test "T07 T10 T11 no debt confirmed means nothing is deducted automatically" do
    r = result(cash: "10000", debt_status: "none")
    assert_equal BigDecimal("0"), r.eligible_due_debt
    assert_equal BigDecimal("250"), r.due_amount
  end

  test "unknown debt leaves the result incomplete with no amount" do
    r = result(debt_status: "unknown")
    assert_equal :unavailable, r.verdict
    assert_equal :incomplete, r.data_status
    assert_includes r.reasons, :debt_unknown
    assert_nil r.due_amount
    assert_nil r.estimated_amount
    assert_nil r.zakatable_base
    # The verified cash is still shown as the trustworthy part.
    assert_equal BigDecimal("10000"), r.cash_total
  end

  test "an unanswered debt question is not assumed to be no debt" do
    r = result(debt_status: nil)
    assert_equal :unavailable, r.verdict
    assert_includes r.reasons, :debt_unanswered
  end

  test "T48 no Nisab for the date gives no verdict on eligibility" do
    r = result(nisab: nil, nisab_kind: nil)
    assert_equal :unavailable, r.verdict
    assert_includes r.reasons, :nisab_missing
    assert_nil r.meets_nisab
    assert_equal BigDecimal("10000"), r.cash_total
  end

  test "an estimated Nisab that is met gives an estimate only" do
    r = result(nisab_kind: "estimated")
    assert_equal :conditional_estimate, r.verdict
    assert_nil r.due_amount
    assert_equal BigDecimal("250"), r.estimated_amount
    assert_includes r.conditions, :nisab_estimated
  end

  test "below an estimated Nisab there is no amount and no prominent zero" do
    r = result(cash: "6999", nisab_kind: "estimated")
    assert_equal :conditional_estimate, r.verdict
    assert_nil r.due_amount
    assert_nil r.estimated_amount
    assert_equal false, r.meets_nisab
  end

  test "T28 an unknown Hawl with the base above Nisab is a conditional estimate" do
    r = result(hawl: Hawl.unknown)
    assert_equal :conditional_estimate, r.verdict
    assert_equal :unknown, r.hawl_status
    assert_nil r.due_amount
    assert_equal BigDecimal("250"), r.estimated_amount
    assert_includes r.conditions, :hawl_unknown
  end

  test "T30 the day before the due date: Hawl not elapsed, no amount" do
    r = result(hawl: Hawl.new(status: :not_elapsed, due_date: DUE_DAY + 1))
    assert_equal :hawl_not_elapsed, r.verdict
    assert_nil r.due_amount
    assert_nil r.estimated_amount
    assert_equal DUE_DAY + 1, r.hawl_due_date
  end

  test "T30 on the due date with every confirmation: due under the method" do
    r = result(hawl: Hawl.new(status: :confirmed, due_date: DUE_DAY))
    assert_equal :due_under_policy, r.verdict
    assert_equal BigDecimal("250"), r.due_amount
  end

  test "below Nisab does not depend on the Hawl" do
    r = result(cash: "100", hawl: Hawl.unknown)
    assert_equal :below_nisab, r.verdict
    assert_equal BigDecimal("0"), r.due_amount
  end

  test "a date after the due date points back to the due date as an estimate" do
    r = result(hawl: Hawl.new(status: :past_due, due_date: DUE_DAY - 10))
    assert_equal :conditional_estimate, r.verdict
    assert_includes r.conditions, :hawl_past_due
    assert_equal BigDecimal("250"), r.estimated_amount
    assert_nil r.due_amount
  end

  test "T29 a Hawl confirmation that needs confirming again is an estimate" do
    r = result(hawl: Hawl.new(status: :needs_reconfirmation, due_date: DUE_DAY))
    assert_equal :conditional_estimate, r.verdict
    assert_equal :needs_reconfirmation, r.hawl_status
    assert_includes r.conditions, :hawl_needs_reconfirmation
  end

  test "T49 a confirmed partial dip keeps the original due date" do
    # The dip itself lives in the user's confirmation (not_depleted); the
    # Evaluation passes a confirmed Hawl, and the end-of-Hawl cash decides.
    r = result(cash: "10000", hawl: Hawl.new(status: :confirmed, due_date: DUE_DAY))
    assert_equal :due_under_policy, r.verdict
    assert_equal BigDecimal("250"), r.due_amount
  end

  T37_STATUSES = %i[updating stale failed].freeze

  test "T37 balances that are not ready show no amount at all" do
    T37_STATUSES.each do |status|
      r = result(data_status: status)
      assert_equal :unavailable, r.verdict
      assert_equal status, r.data_status
      assert_nil r.due_amount
      assert_nil r.estimated_amount
      assert_nil r.cash_total, "#{status} must not present the previous figure as current"
    end
  end

  test "data readiness wins over every other reason" do
    r = result(data_status: :updating, debt_status: "unknown", reasons: [ :coverage_incomplete ])
    assert_equal :updating, r.data_status
    assert_empty r.reasons
  end

  test "a data gap blocks the result and keeps the reason" do
    r = result(cash: nil, reasons: [ :transfer_gap ])
    assert_equal :unavailable, r.verdict
    assert_equal :incomplete, r.data_status
    assert_equal [ :transfer_gap ], r.reasons
    assert_nil r.cash_total
  end
end
