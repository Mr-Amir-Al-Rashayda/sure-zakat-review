require "test_helper"
require Rails.root.join("test/support/zakat_test_helper").to_s

# A whole report read from Sure's real balances: shares, adjustments, dated
# conversion to JOD, the Nisab and the result. Balances come only from the
# real sync; rates come from the cache the job fills.
class ZakatAssessment::EvaluationTest < ActiveSupport::TestCase
  include ZakatTestHelper

  setup do
    setup_zakat_clock
    @jod = zakat_account("Cash JOD", opening: 6_000)
    @usd = zakat_account("Savings USD", opening: 4_000, currency: "USD", subtype: "savings")
    seed_quote("USD", on: AS_OF, rate: "0.709")
  end

  def fixture_report(usd_answers = { ownership: "partly_mine", share_percent: 40 }, **options)
    assessment = zakat_report({ @jod => "all_mine", @usd => usd_answers }, debts: false, **options)
    assessment.debt_items.create!(kind: "manual", name: "Rent owed", amount: 100, currency: "JOD", due_on: AS_OF - 3)
    confirm_debts(assessment)
    assessment.reload
  end

  test "the arithmetic fixture end to end: 6,000 JOD + 40% × 4,000 USD × 0.709 − 100 JOD = 7,034.400, Zakat 175.860 JOD" do
    with_test_publication(7_000)
    evaluation = evaluate(fixture_report)
    result = evaluation.result

    assert_equal BigDecimal("7134.4"), result.cash_total
    assert_equal BigDecimal("100"), result.debt_total
    assert_equal BigDecimal("7034.4"), result.base
    assert_equal :above, result.comparison
    assert_equal :zakat_due, result.verdict
    assert_equal BigDecimal("175.86"), result.amount
    assert_equal BigDecimal("1600"), evaluation.account_lines.find { |line| line.account == @usd }.owned
  end

  test "the same fixture against a gold-based estimate is an estimated Zakat, never a due one" do
    seed_gold_for_nisab(7_000)
    result = evaluate(fixture_report).result

    assert_equal :estimated, result.verdict
    assert_equal BigDecimal("175.86"), result.amount
    assert_includes result.conditions, :nisab_estimated
  end

  test "a base equal to Nisab is At Nisab" do
    with_test_publication(7_000)

    jod = zakat_account("Exact JOD", opening: BigDecimal("5965.6"))
    assessment = zakat_report({ jod => "all_mine", @usd => { ownership: "partly_mine", share_percent: 40 }, @jod => { included: false } }, debts: false)
    assessment.debt_items.create!(kind: "manual", name: "Rent owed", amount: 100, currency: "JOD", due_on: AS_OF)
    confirm_debts(assessment)
    result = evaluate(assessment).result

    assert_equal BigDecimal("7000"), result.base
    assert_equal :at, result.comparison
    assert_equal BigDecimal("175"), result.amount
  end

  test "unknown ownership stops the result and never becomes 0% or 100%" do
    with_test_publication(7_000)
    evaluation = evaluate(fixture_report({ ownership: "not_sure" }))

    assert_equal :review_needed, evaluation.result.verdict
    assert_includes evaluation.reasons.map(&:key), :ownership_unknown
    line = evaluation.account_lines.find { |l| l.account == @usd }
    assert_nil line.share
    assert_nil line.eligible_jod
    assert_equal BigDecimal("6000"), evaluation.known_cash_total
  end

  test "None is mine and 0% leave the account out without a reason; 100% partly counts in full" do
    with_test_publication(1_000)
    none = evaluate(fixture_report({ ownership: "none_mine", restricted_status: nil, interest_status: nil }))
    zero = evaluate(fixture_report({ ownership: "partly_mine", share_percent: 0 }))
    full = evaluate(fixture_report({ ownership: "partly_mine", share_percent: 100 }))

    assert_equal BigDecimal("6000"), none.result.cash_total
    assert_equal BigDecimal("6000"), zero.result.cash_total
    assert_equal BigDecimal("8836"), full.result.cash_total
  end

  test "the first report includes every eligible account and declares nothing" do
    seed_gold_for_nisab(7_000)
    ZakatAssessment.where(user: zakat_user).delete_all
    assessment = ZakatAssessment.start_for!(zakat_user)
    assessment.update!(as_of_date: AS_OF)
    evaluation = evaluate(assessment)

    assert_equal [ @jod.id, @usd.id ].sort, assessment.included_account_ids.sort
    assert assessment.account_choices.all? { |choice| choice.ownership.nil? && choice.restricted_status.nil? }
    assert_equal :review_needed, evaluation.result.verdict
    assert_equal 2, evaluation.reasons.count { |reason| reason.key == :ownership_unanswered }
  end

  test "a new eligible account is shown as new, never added silently" do
    with_test_publication(7_000)
    assessment = fixture_report
    later = zakat_account("Opened later", opening: 50)

    evaluation = evaluate(assessment)
    assert_equal [ later ], evaluation.undecided_accounts
    refute_includes assessment.reload.included_account_ids, later.id
    assert_includes evaluation.reasons.map(&:key), :new_accounts
    assert_equal :review_needed, evaluation.result.verdict
  end

  test "restricted funds and interest in the user's share are left out once, in the account currency" do
    with_test_publication(1_000)
    assessment = fixture_report({ ownership: "partly_mine", share_percent: 40, restricted_status: "present", restricted_amount: 300, interest_status: "present", interest_amount: 100 })
    line = evaluate(assessment).account_lines.find { |l| l.account == @usd }

    assert_equal BigDecimal("1200"), line.eligible # 1,600 owned − 300 − 100
    assert_equal BigDecimal("850.8"), line.eligible_jod
  end

  test "amounts set aside that exceed the user's share need review instead of going negative" do
    with_test_publication(1_000)
    assessment = fixture_report({ ownership: "partly_mine", share_percent: 40, restricted_status: "present", restricted_amount: 1_500, interest_status: "present", interest_amount: 200 })
    evaluation = evaluate(assessment)

    assert_includes evaluation.reasons.map(&:key), :adjustments_exceed_share
    assert_equal :review_needed, evaluation.result.verdict
  end

  test "an unanswered restricted funds or interest question stops the result" do
    with_test_publication(1_000)
    evaluation = evaluate(fixture_report({ ownership: "all_mine", restricted_status: "unknown", interest_status: "none" }))

    assert_includes evaluation.reasons.map(&:key), :restricted_unknown
  end

  test "a share recorded from a later date does not apply to an earlier report date" do
    with_test_publication(1_000)
    evaluation = evaluate(fixture_report({ ownership: "partly_mine", share_percent: 40, ownership_effective_on: AS_OF + 1 }))

    assert_includes evaluation.reasons.map(&:key), :ownership_not_for_date
  end

  test "a missing rate waits; a stale or unsupported one stops the result with a fix, and none is ever 1" do
    with_test_publication(1_000)
    ZakatRateQuote.where(base: "USD").delete_all
    assert_equal :updating, evaluate(fixture_report).result.verdict

    seed_quote("USD", on: AS_OF, rate: "0.709", quoted_on: AS_OF - 9)
    evaluation = evaluate(fixture_report)
    assert_equal :review_needed, evaluation.result.verdict
    assert_includes evaluation.reasons.map(&:key), :rate_stale
  end

  test "a rate from an earlier day makes the result an estimate" do
    with_test_publication(7_000)
    ZakatRateQuote.where(base: "USD").delete_all
    seed_quote("USD", on: AS_OF, rate: "0.709", quoted_on: AS_OF - 2)
    result = evaluate(fixture_report).result

    assert_equal :estimated, result.verdict
    assert_includes result.conditions, :rate_estimated
  end

  test "an old threshold in USD never becomes the same number in JOD" do
    seed_gold_for_nisab(7_000)
    assessment = fixture_report
    assessment.update_columns(currency: "USD", nisab_amount: 9_000, inputs_version: 1)
    assessment.reload.upgrade_legacy_inputs!
    nisab = evaluate(assessment).nisab

    assert_nil assessment.reload.nisab_override_amount
    assert_equal :gold_estimate, nisab.kind
    assert_equal BigDecimal("7000"), nisab.amount.round(6)
  end

  test "the published figure applies only inside its own season" do
    publication = ZakatAssessment::Nisab::PUBLICATIONS.first
    assessment = ZakatAssessment.create!(user: zakat_user, as_of_date: Date.new(2026, 3, 1))
    rates = ZakatAssessment::Rates.new(assessment, today: TODAY)

    inside = ZakatAssessment::Nisab.new(assessment, rates: rates).resolve(on: Date.new(2026, 3, 1))
    outside = ZakatAssessment::Nisab.new(assessment, rates: rates).resolve(on: Date.new(2026, 12, 4))

    assert_equal :published, inside.kind
    assert_equal BigDecimal("7000"), inside.amount
    assert_equal publication, inside.publication
    refute_equal :published, outside.kind
  end

  test "without a publication or a gold price the Nisab needs a dated price, and the user's sourced threshold fills it as an estimate" do
    ZakatRateQuote.create!(provider: PMA, base: "XAU", quote: "JOD", requested_on: AS_OF, status: "not_found", retrieved_at: Time.current)
    ZakatRateQuote.create!(provider: "frankfurter", base: "XAU", quote: "JOD", requested_on: AS_OF, status: "not_found", retrieved_at: Time.current)
    assessment = fixture_report
    evaluation = evaluate(assessment)
    assert_includes evaluation.reasons.map(&:key), :nisab_missing

    assessment.update!(nisab_override_basis: "gold_price", nisab_override_gold_price: BigDecimal("82.5"), nisab_override_on: AS_OF - 1,
                       nisab_override_source_title: "Local jeweller board, Ramallah")
    evaluation = evaluate(assessment)
    assert_equal :override_gold_price, evaluation.nisab.kind
    assert_equal BigDecimal("7012.5"), evaluation.nisab.amount
    assert_equal :estimated, evaluation.result.verdict
  end

  test "a backdated entry shows updating until the real sync covers it, then recalculates" do
    with_test_publication(7_000)
    assessment = fixture_report
    add_entry(@jod, date: Date.new(2026, 6, 1), amount: 1_000)
    @jod.sync_later # a sync is queued, not yet run

    assert_equal :updating, evaluate(assessment).result.verdict

    perform_enqueued_jobs(only: SyncJob)
    result = evaluate(assessment).result
    assert_equal BigDecimal("6134.4"), result.cash_total
    assert_equal :below_nisab, result.verdict
  end

  test "multi-currency conversion never makes a stale balance look ready" do
    with_test_publication(1_000)
    assessment = fixture_report
    add_entry(@usd, date: Date.new(2026, 11, 1), amount: 500)
    Sync.where(syncable: @usd).delete_all # nothing coming

    evaluation = evaluate(assessment)
    assert_equal :review_needed, evaluation.result.verdict
    assert_includes evaluation.reasons.map(&:key), :balances_behind
    assert_includes evaluation.stale_accounts, @usd
    line = evaluation.account_lines.find { |l| l.account == @usd }
    assert_equal :balance_not_current, line.reason
    assert_nil line.eligible_jod
    assert_equal BigDecimal("6000"), evaluation.known_cash_total
  end

  test "amounts once set aside do not block an account that is no longer the user's" do
    with_test_publication(1_000)
    assessment = fixture_report({ ownership: "partly_mine", share_percent: 40, restricted_status: "present", restricted_amount: 200, interest_status: "none" })
    assessment.account_choices.find_by!(account: @usd).update_columns(ownership: "none_mine", share_percent: nil)

    evaluation = evaluate(assessment)
    refute_includes evaluation.reasons.map(&:key), :adjustments_exceed_share
    assert_equal BigDecimal("6000"), evaluation.result.cash_total
  end

  test "money in transit between two included accounts on the date stops the result" do
    with_test_publication(1_000)
    assessment = fixture_report
    confirmed_transfer(from: @jod, to: zakat_account("Other JOD", opening: 0), amount: 500, out_on: AS_OF - 1, in_on: AS_OF + 1)
    assessment.account_choices.create!(account: Account.find_by(name: "Other JOD"), included: true, ownership: "all_mine", restricted_status: "none", interest_status: "none")
    run_syncs(@jod, Account.find_by(name: "Other JOD"))

    assert_includes evaluate(assessment).reasons.map(&:key), :transfer_gap
  end

  test "an account another member shares with the user is never part of the user's report" do
    partner = users(:family_member)
    shared = zakat_account("Partner savings", opening: 9_000, owner: partner)
    shared.account_shares.find_or_initialize_by(user: users(:family_admin)).update!(permission: "full_control")

    refute_includes ZakatAssessment.eligible_accounts_for(users(:family_admin)).pluck(:id), shared.id
    refute_includes ZakatAssessment.eligible_accounts_for(zakat_user).pluck(:id), shared.id
  end

  test "coverage and debts confirmed for one date are asked again for another, and only those" do
    with_test_publication(7_000)
    seed_quote("USD", on: AS_OF - 1, rate: "0.709")
    assessment = fixture_report
    assessment.update!(as_of_date: AS_OF - 1)
    keys = evaluate(assessment).reasons.map(&:key)

    assert_includes keys, :coverage_unconfirmed
    assert_includes keys, :debts_unconfirmed
    refute_includes keys, :ownership_unanswered
  end
end
