require "test_helper"
require Rails.root.join("test/support/zakat_test_helper").to_s

# Saved inputs, eligibility and the Hawl/confirmation rules of the
# evaluation (spec §6, §10, §14, §16).
class ZakatAssessmentTest < ActiveSupport::TestCase
  include ZakatTestHelper

  setup do
    setup_zakat_clock
    @cash = zakat_account("Cash", opening: 10_000, opened_on: Date.new(2025, 12, 1))
  end

  # --- eligibility and validation ---------------------------------------------

  test "only the user's own manual checking and savings accounts in reports are eligible" do
    eligible = ZakatAssessment.eligible_accounts_for(zakat_user)
    assert_includes eligible, @cash
    assert_nil accounts(:depository).subtype
    assert_not_includes eligible, accounts(:depository), "an unknown subtype is outside the method"

    cd = zakat_account("Term deposit", opening: 1_000, opened_on: Date.new(2026, 1, 1), subtype: "cd")
    hsa = zakat_account("HSA", opening: 1_000, opened_on: Date.new(2026, 1, 1), subtype: "hsa")
    excluded = zakat_account("Hidden", opening: 1_000, opened_on: Date.new(2026, 1, 1))
    excluded.update!(exclude_from_reports: true)

    [ cd, hsa, excluded, accounts(:connected) ].each { |account| assert_not_includes eligible, account }
  end

  test "T41 T06 an account shared with the user is not eligible, nor is another member's account" do
    other = zakat_account("Partner cash", opening: 6_000, opened_on: Date.new(2026, 1, 1), owner: users(:family_member))
    other.account_shares.find_or_initialize_by(user: zakat_user).update!(permission: "full_control", include_in_finances: true)
    assert_includes zakat_user.finance_accounts, other, "it counts in the user's finances"

    assert_not_includes ZakatAssessment.eligible_accounts_for(zakat_user), other
    assert_includes ZakatAssessment.eligible_accounts_for(users(:family_member)), other
  end

  test "T56 a CD, an HSA or an unknown subtype is listed as wealth the method cannot read" do
    cd = zakat_account("Term deposit", opening: 1_000, opened_on: Date.new(2026, 1, 1), subtype: "cd")
    assert_includes ZakatAssessment.unsupported_owned_accounts_for(zakat_user), cd
  end

  test "rejects a future date, an empty selection and an id outside the scope, without naming it" do
    other_family_account = Account.create!(
      family: families(:empty), owner: users(:empty), name: "Elsewhere", balance: 1, currency: "JOD",
      accountable: Depository.new(subtype: "checking")
    )

    assessment = ZakatAssessment.new(user: zakat_user, as_of_date: ZakatTestHelper::TODAY + 1, account_ids: [])
    assert_not assessment.valid?
    assert assessment.errors.of_kind?(:as_of_date, :in_future)
    assert assessment.errors.of_kind?(:account_ids, :blank)

    assessment.account_ids = [ @cash.id, other_family_account.id ]
    assert_not assessment.valid?
    assert assessment.errors.of_kind?(:account_ids, :not_selectable)
    assert_no_match "Elsewhere", assessment.errors.full_messages.join
  end

  test "accounts in two currencies cannot be combined" do
    usd = zakat_account("Dollars", opening: 1_000, opened_on: Date.new(2026, 1, 1), currency: "USD")
    assessment = ZakatAssessment.new(user: zakat_user, as_of_date: Date.new(2026, 12, 4), account_ids: [ @cash.id, usd.id ])

    assert_not assessment.valid?
    assert assessment.errors.of_kind?(:account_ids, :mixed_currencies)
  end

  test "derives the currency from the accounts and keeps values that belong to the answer" do
    assessment = zakat_assessment_for([ @cash ], debt_status: "none", debt_amount: 500, hawl_depletion_status: "not_depleted",
                                      hawl_restart_date: Date.new(2026, 3, 1), hawl_restart_due_date: Date.new(2027, 2, 18))
    assert_equal "JOD", assessment.currency
    assert_nil assessment.debt_amount
    assert_nil assessment.hawl_restart_date
    assert_equal "PS-CASH-V1", assessment.methodology_version
  end

  test "checks Hawl chronology and the Nisab source link" do
    assessment = ZakatAssessment.new(
      user: zakat_user, as_of_date: Date.new(2026, 12, 4), account_ids: [ @cash.id ],
      hawl_start_date: Date.new(2026, 12, 5), hawl_due_date: Date.new(2026, 12, 1),
      nisab_source_url: "javascript:alert(1)", nisab_source_date: ZakatTestHelper::TODAY + 2
    )
    assert_not assessment.valid?
    assert assessment.errors.of_kind?(:hawl_start_date, :after_as_of)
    assert assessment.errors.of_kind?(:hawl_due_date, :not_after_start)
    assert assessment.errors.of_kind?(:nisab_source_url, :invalid)
    assert assessment.errors.of_kind?(:nisab_source_date, :in_future)
  end

  test "a confirmed debt needs a positive amount" do
    assessment = ZakatAssessment.new(user: zakat_user, as_of_date: Date.new(2026, 12, 4), account_ids: [ @cash.id ], debt_status: "confirmed")
    assert_not assessment.valid?
    assert assessment.errors.of_kind?(:debt_amount, :blank)
  end

  test "one set of inputs per user, enforced by the database" do
    zakat_assessment_for([ @cash ])
    duplicate = ZakatAssessment.new(user: zakat_user, as_of_date: Date.new(2026, 12, 4), account_ids: [ @cash.id ], currency: "JOD")

    assert_raises(ActiveRecord::RecordNotUnique) { duplicate.save!(validate: false) }
  end

  test "is deleted with its user" do
    zakat_assessment_for([ @cash ])
    assert_difference -> { ZakatAssessment.count }, -1 do
      zakat_user.zakat_assessment.destroy!
    end
  end

  # --- the full evaluation ------------------------------------------------------

  test "T03 T30 due on the Hawl date, not elapsed the day before" do
    assert_equal BigDecimal("250"), zakat_assessment_for([ @cash ]).evaluation.result.due_amount

    day_before = zakat_assessment_for([ @cash ], as_of: Date.new(2026, 12, 3), hawl_due_date: Date.new(2026, 12, 4))
    result = day_before.evaluation.result
    assert_equal :hawl_not_elapsed, result.verdict
    assert_nil result.due_amount
  end

  test "a date after the Hawl date points back to it as a conditional estimate" do
    result = zakat_assessment_for([ @cash ], as_of: Date.new(2026, 12, 9), hawl_due_date: Date.new(2026, 12, 4)).evaluation.result
    assert_equal :conditional_estimate, result.verdict
    assert_includes result.conditions, :hawl_past_due
  end

  test "T28 a Hawl answered I don't know gives a conditional estimate" do
    result = zakat_assessment_for([ @cash ], hawl_start_status: "unknown").evaluation.result
    assert_equal :conditional_estimate, result.verdict
    assert_equal :unknown, result.hawl_status
    assert_equal BigDecimal("250"), result.estimated_amount
  end

  test "T49 a confirmed dip below Nisab keeps the original due date" do
    account = zakat_account("Dipping", opening: 8_000, opened_on: Date.new(2025, 12, 1))
    add_entry(account, date: Date.new(2026, 5, 10), amount: 1_500)  # 6,500: below Nisab, cash remains
    add_entry(account, date: Date.new(2026, 11, 1), amount: -3_500) # 10,000 at the due date
    run_syncs(account)

    result = zakat_assessment_for([ account ]).evaluation.result
    assert_equal :due_under_policy, result.verdict
    assert_equal BigDecimal("250"), result.due_amount
  end

  test "T50 after cash ran out, the new cycle's own due date decides" do
    restarted = zakat_assessment_for([ @cash ], hawl_depletion_status: "depleted",
                                     hawl_restart_date: Date.new(2026, 3, 1), hawl_restart_due_date: Date.new(2027, 2, 18))
    result = restarted.evaluation.result
    assert_equal :hawl_not_elapsed, result.verdict
    assert_equal Date.new(2027, 2, 18), result.hawl_due_date

    unknown_restart = zakat_assessment_for([ @cash ], hawl_depletion_status: "depleted")
    result = unknown_restart.evaluation.result
    assert_equal :conditional_estimate, result.verdict
    assert_equal :unknown, result.hawl_status
  end

  test "T29 records showing the pool at zero conflict with 'some always remained'" do
    account = zakat_account("Emptied", opening: 8_000, opened_on: Date.new(2025, 12, 1))
    add_entry(account, date: Date.new(2026, 4, 1), amount: 8_000)   # zero
    add_entry(account, date: Date.new(2026, 6, 1), amount: -10_000) # back to 10,000
    run_syncs(account)

    result = zakat_assessment_for([ account ]).evaluation.result
    assert_equal :conditional_estimate, result.verdict
    assert_equal :needs_reconfirmation, result.hawl_status
  end

  test "T29 T54 a correction to the start-date balance asks for the Hawl again; a later change does not" do
    assessment = zakat_assessment_for([ @cash ])

    add_entry(@cash, date: Date.new(2026, 8, 1), amount: 1_000) # ending cash only
    run_syncs(@cash)
    assert_equal :due_under_policy, assessment.reload.evaluation.result.verdict

    Account::ReconciliationManager.new(@cash).reconcile_balance(balance: 9_000, date: Date.new(2025, 12, 10))
    run_syncs(@cash)
    result = assessment.reload.evaluation.result
    assert_equal :needs_reconfirmation, result.hawl_status
    assert_equal :conditional_estimate, result.verdict
  end

  test "T12 a new date or account scope needs the confirmations again" do
    assessment = zakat_assessment_for([ @cash ])
    assessment.update!(as_of_date: Date.new(2026, 12, 1))

    result = assessment.evaluation.result
    assert_equal :unavailable, result.verdict
    assert_includes result.reasons, :attestations_need_reconfirmation
  end

  test "T56 restricted money or unseparated interest needs review; unknowns stay incomplete" do
    %w[present unknown].each do |answer|
      result = zakat_assessment_for([ @cash ], restricted_funds_status: answer).evaluation.result
      assert_equal :incomplete, result.data_status
      assert_nil result.due_amount
    end

    result = zakat_assessment_for([ @cash ], interest_status: "present").evaluation.result
    assert_includes result.reasons, :interest_review
  end

  test "coverage the user reports as incomplete never produces an amount" do
    result = zakat_assessment_for([ @cash ], coverage_status: "incomplete").evaluation.result
    assert_equal :unavailable, result.verdict
    assert_includes result.reasons, :coverage_incomplete
    assert_equal BigDecimal("10000"), result.cash_total
  end

  test "T48 a Nisab without its confirmation is not used" do
    result = zakat_assessment_for([ @cash ], nisab_applicability_confirmed: false).evaluation.result
    assert_includes result.reasons, :nisab_unconfirmed
    assert_nil result.due_amount
  end
end
