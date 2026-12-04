require "test_helper"
require Rails.root.join("test/support/zakat_test_helper").to_s

# The report's requests: who can read and change what (spec §16), the first
# report, account details, debts, thresholds, rates, dates and the Hawl, and
# what the English and Arabic pages show.
class ZakatReportsControllerTest < ActionDispatch::IntegrationTest
  include ZakatTestHelper

  setup do
    setup_zakat_clock
    @cash = zakat_account("Cash JOD", opening: 6_000)
    @usd = zakat_account("Savings USD", opening: 4_000, currency: "USD", subtype: "savings")
    seed_quote("USD", on: AS_OF, rate: "0.709")
    seed_gold_for_nisab(7_000)
    sign_in zakat_user
  end

  def report_section
    Nokogiri::HTML(response.body).at_css("[data-testid='zakat-report']")
  end

  test "the Reports page links to the Zakat report" do
    get reports_path
    assert_response :success
    assert_select "a[href=?]", zakat_report_path
  end

  test "the first visit starts a report with every eligible account included and nothing declared" do
    seed_quote("USD", on: TODAY, rate: "0.709")
    seed_gold_for_nisab(7_000, on: TODAY)

    assert_difference -> { ZakatAssessment.count }, 1 do
      get zakat_report_path
    end
    assert_response :success

    assessment = zakat_user.reload.zakat_assessment
    assert_equal [ @cash.id, @usd.id ].sort, assessment.included_account_ids.sort
    assert assessment.account_choices.all? { |choice| choice.ownership.nil? }
    assert_select "[data-testid='zakat-account-row']", 2
    assert_select "[data-testid='zakat-state']", text: /Review needed/
  end

  test "missing quotes are fetched in the background, never while rendering" do
    ZakatAssessment.start_for!(zakat_user).update!(as_of_date: AS_OF + 1)

    assert_enqueued_with(job: ZakatRatesJob) do
      get zakat_report_path
    end
    assert_response :success
    assert_select "[data-testid='zakat-state']", text: /Updating balances/
  end

  test "English amounts always carry ISO codes with the currency's own decimals, never symbols" do
    zakat_report({ @cash => "all_mine", @usd => { ownership: "partly_mine", share_percent: 40 } })
    get zakat_report_path
    text = report_section.text

    assert_includes text, "6,000.000 JOD"
    assert_includes text, "4,000.00 USD"
    assert_includes text, "1,600.00 USD"
    assert_includes text, "7,134.400 JOD"
    refute_includes text, "د.ا"
    refute_match(/\$\s?\d/, text)
    refute_includes text, "PS-CASH-V1"
    assert_select "[data-testid='zakat-comparison']", text: /Above Nisab/
    assert_select "[data-testid='zakat-nisab-source']", text: /Estimated from 85 g of 24k gold/
    assert_select "[data-testid='zakat-as-of']", text: /4 December 2026 \(23 Jumada al-Akhirah 1448 AH\)/
  end

  test "the Arabic page reads right to left with Arabic dates and isolated ISO amounts" do
    zakat_report({ @cash => "all_mine", @usd => { ownership: "partly_mine", share_percent: 40 } })
    get zakat_report_path(locale: "ar")
    section = report_section

    assert_equal "rtl", section["dir"]
    assert_includes section.text, "الزكاة"
    assert_includes section.text, "٤ كانون الأول ٢٠٢٦ (٢٣ جمادى الآخرة ١٤٤٨ هـ)"
    assert section.css("bdi[dir='ltr']").any? { |node| node.text == "7,134.400 JOD" }
  end

  test "account details are reachable only for the user's own eligible accounts" do
    sibling = zakat_user.family.users.create!(email: "sibling@example.com", first_name: "Sib", last_name: "Ling", role: "member",
                                              password: user_password_test, onboarded_at: Time.current)
    member_cash = zakat_account("Member cash", opening: 9_000, owner: sibling)
    shared = zakat_account("Shared cash", opening: 9_000, owner: sibling)
    shared.account_shares.find_or_initialize_by(user: zakat_user).update!(permission: "full_control")
    other_family = accounts(:depository)

    get edit_zakat_report_account_path(@cash)
    assert_response :success

    [ member_cash, shared, other_family ].each do |account|
      get edit_zakat_report_account_path(account)
      assert_response :not_found
      patch zakat_report_account_path(account), params: { zakat_account_choice: { included: "1", ownership: "all_mine" } }
      assert_response :not_found
    end
    refute ZakatAccountChoice.exists?(account: [ member_cash, shared, other_family ])
  end

  test "partial ownership is saved from the drawer, and an invalid share is shown in place" do
    ZakatAssessment.start_for!(zakat_user).update!(as_of_date: AS_OF)

    patch zakat_report_account_path(@usd), params: { zakat_account_choice: { ownership: "partly_mine", share_percent: "140", restricted_status: "none", interest_status: "none" } }
    assert_response :unprocessable_entity
    assert_select "[data-testid='zakat-account-form']"

    patch zakat_report_account_path(@usd), params: { zakat_account_choice: { ownership: "partly_mine", share_percent: "40", restricted_status: "none", interest_status: "none" } }
    assert_redirected_to zakat_report_path(anchor: "zakat-accounts")
    assert_equal BigDecimal("40"), ZakatAccountChoice.find_by!(account: @usd).share_percent
  end

  test "the share preview is server-rendered in the account and report currencies" do
    zakat_report({ @cash => "all_mine", @usd => "all_mine" })

    get preview_zakat_report_account_path(@usd, share_percent: "40")
    assert_response :success
    assert_includes response.body, "1,600.00 USD"
    assert_includes response.body, "1,134.400 JOD"

    get preview_zakat_report_account_path(@usd, share_percent: "40.123456")
    assert_select "[data-testid='zakat-share-preview'] .text-destructive"
  end

  test "leaving an account out is remembered, and adding it back keeps its answers" do
    zakat_report({ @cash => "all_mine", @usd => { ownership: "partly_mine", share_percent: 40 } })

    patch zakat_report_account_path(@usd), params: { zakat_account_choice: { included: "0" } }
    refute ZakatAccountChoice.find_by!(account: @usd).included?

    patch zakat_report_account_path(@usd), params: { zakat_account_choice: { included: "1" } }
    choice = ZakatAccountChoice.find_by!(account: @usd)
    assert choice.included?
    assert_equal BigDecimal("40"), choice.share_percent
  end

  test "coverage and debts are confirmed for the report date only, as they were shown" do
    assessment = zakat_report({ @cash => "all_mine", @usd => "all_mine" }, coverage: false, debts: false)

    patch zakat_report_path(confirm: "coverage", fingerprint: assessment.coverage_fingerprint)
    patch zakat_report_path(confirm: "debts", fingerprint: evaluate(assessment).debts_fingerprint)

    assessment.reload
    assert_equal AS_OF, assessment.coverage_confirmed_on
    assert_equal AS_OF, assessment.debts_confirmed_on
    assert assessment.debts_confirmed_fingerprint.present?
  end

  test "a confirmation of something that changed after the page was shown confirms nothing" do
    assessment = zakat_report({ @cash => "all_mine", @usd => "all_mine" }, coverage: false, debts: false)
    shown_coverage = assessment.coverage_fingerprint
    shown_debts = evaluate(assessment).debts_fingerprint
    assessment.debt_items.create!(kind: "manual", name: "Added elsewhere", amount: 50, currency: "JOD", due_on: AS_OF)
    assessment.account_choices.find_by!(account: @usd).update!(included: false)

    patch zakat_report_path(confirm: "coverage", fingerprint: shown_coverage)
    patch zakat_report_path(confirm: "debts", fingerprint: shown_debts)

    assessment.reload
    assert_nil assessment.coverage_confirmed_on
    assert_nil assessment.debts_confirmed_on
  end

  test "leaving out every account keeps the report, with a way to add them back" do
    zakat_report({ @cash => { included: false }, @usd => { included: false } })
    get zakat_report_path

    assert_response :success
    assert_select "[data-testid='zakat-empty']", 0
    assert_select "form[action=?]", zakat_report_account_path(@cash)
    assert_select "[data-testid='zakat-reasons']", text: /No accounts are included/
  end

  test "a threshold with no amount or outside its date window is refused, not saved or crashed" do
    zakat_report({ @cash => "all_mine", @usd => "all_mine" })

    patch zakat_report_threshold_path, params: { zakat_assessment: { nisab_override_basis: "amount", nisab_override_amount: "", nisab_override_on: AS_OF.iso8601, nisab_override_source_title: "Board" } }
    assert_response :unprocessable_entity

    patch zakat_report_threshold_path, params: { zakat_assessment: { nisab_override_basis: "amount", nisab_override_amount: "7000", nisab_override_on: (AS_OF - 10).iso8601, nisab_override_source_title: "Board" } }
    assert_response :unprocessable_entity
    assert_nil zakat_user.zakat_assessment.reload.nisab_override_basis
  end

  test "moving the Hawl start drops the completion date the form shows again" do
    assessment = zakat_report({ @cash => "all_mine", @usd => "all_mine" })
    assessment.update!(hawl_due_date: AS_OF + 3)

    patch zakat_report_hawl_path, params: { zakat_assessment: {
      hawl_start_date: (HAWL_START + 2).iso8601,
      hawl_due_date: (AS_OF + 3).iso8601, hawl_due_date_shown: (AS_OF + 3).iso8601
    } }

    assessment.reload
    assert_nil assessment.hawl_due_date
    assert_equal AS_OF + 2, assessment.calculated_hawl_due_date
  end

  test "a mistyped year is refused instead of breaking the report" do
    zakat_report({ @cash => "all_mine", @usd => "all_mine" })

    patch zakat_report_date_path, params: { zakat_assessment: { as_of_date: "0202-12-04" } }
    assert_response :unprocessable_entity
    get zakat_report_path
    assert_response :success
  end

  test "debts the user adds are their own; another user's debt ids are not reachable" do
    zakat_report({ @cash => "all_mine", @usd => "all_mine" })

    post zakat_report_debts_path, params: { zakat_debt_item: { name: "Rent owed", amount: "100", currency: "jod", due_on: AS_OF.iso8601, share_percent: "100" } }
    debt = zakat_user.zakat_assessment.debt_items.sole
    assert_equal [ "Rent owed", BigDecimal("100"), "JOD" ], [ debt.name, debt.amount, debt.currency ]

    other = ZakatAssessment.create!(user: users(:family_admin), as_of_date: AS_OF)
    other_debt = other.debt_items.create!(kind: "manual", name: "Theirs", amount: 1, currency: "JOD", due_on: AS_OF)
    get edit_zakat_report_debt_path(other_debt)
    assert_response :not_found
    delete zakat_report_debt_path(other_debt)
    assert_response :not_found
    assert ZakatDebtItem.exists?(other_debt.id)
  end

  test "a debt decision is only possible for a line the report shows for the user's own liability" do
    card = zakat_card("Visa")
    add_entry(card, date: Date.new(2026, 10, 20), amount: 100)
    member_card = zakat_card("Member card", owner: users(:family_member))
    run_syncs(card, member_card)
    zakat_report({ @cash => "all_mine", @usd => "all_mine" })

    patch zakat_report_debt_decision_path(account_id: card.id, due_on: "2026-11-25"), params: { decision: "exclude" }
    assert_redirected_to zakat_report_path(anchor: "zakat-debts")
    refute ZakatDebtItem.find_by!(account: card).included?

    get edit_zakat_report_debt_decision_path(account_id: member_card.id, due_on: "2026-11-25")
    assert_response :not_found
    get edit_zakat_report_debt_decision_path(account_id: card.id, due_on: "2026-11-20")
    assert_response :not_found
  end

  test "a rate can be entered only for a currency the report uses" do
    zakat_report({ @cash => "all_mine", @usd => "all_mine" })

    get edit_zakat_report_rate_path("USD")
    assert_response :success
    get edit_zakat_report_rate_path("EUR")
    assert_response :not_found

    patch zakat_report_rate_path("USD"), params: { rate: { rate: "0.71", on: AS_OF.iso8601, source_title: "" } }
    assert_response :unprocessable_entity
    patch zakat_report_rate_path("USD"), params: { rate: { rate: "0.71", on: AS_OF.iso8601, source_title: "Bank board" } }
    assert_equal "0.71", zakat_user.zakat_assessment.reload.rate_overrides.dig("USD", "rate")
  end

  test "the user's threshold is validated and saved with its source" do
    zakat_report({ @cash => "all_mine", @usd => "all_mine" })

    patch zakat_report_threshold_path, params: { zakat_assessment: { nisab_override_basis: "amount", nisab_override_amount: "7000", nisab_override_on: AS_OF.iso8601 } }
    assert_response :unprocessable_entity

    patch zakat_report_threshold_path, params: { zakat_assessment: { nisab_override_basis: "amount", nisab_override_amount: "7000", nisab_override_on: AS_OF.iso8601, nisab_override_source_title: "Synthetic test source" } }
    assert_redirected_to zakat_report_path(anchor: "zakat-nisab")
    assert_equal BigDecimal("7000"), zakat_user.zakat_assessment.reload.nisab_override_amount
  end

  test "the report date can be set in the Hijri calendar and is saved as one date" do
    zakat_report({ @cash => "all_mine", @usd => "all_mine" })

    patch zakat_report_date_path, params: { zakat_assessment: { as_of_date_calendar: "hijri", as_of_date_hijri_year: "1448", as_of_date_hijri_month: "6", as_of_date_hijri_day: "20" } }
    assert_equal Date.new(2026, 12, 1), zakat_user.zakat_assessment.reload.as_of_date

    patch zakat_report_date_path, params: { zakat_assessment: { as_of_date_calendar: "hijri", as_of_date_hijri_year: "1448", as_of_date_hijri_month: "2", as_of_date_hijri_day: "30" } }
    assert_response :unprocessable_entity

    get zakat_report_date_preview_path(frame: "p", date_calendar: "gregorian", date: "2026-12-04")
    assert_includes response.body, "4 December 2026 (23 Jumada al-Akhirah 1448 AH)"
  end

  test "saving a Hawl start records the balances it rests on" do
    assessment = zakat_report({ @cash => "all_mine", @usd => "all_mine" }, hawl_start: nil)

    patch zakat_report_hawl_path, params: { zakat_assessment: { hawl_start_date: HAWL_START.iso8601, start_source: "suggested" } }
    assessment.reload
    assert_equal HAWL_START, assessment.hawl_start_date
    assert_equal "suggested", assessment.hawl_start_source
    assert_equal "6000.0", assessment.hawl_start_evidence[@cash.id.to_s]
  end

  test "a report saved by the earlier version is converted on the next visit" do
    assessment = ZakatAssessment.create!(user: zakat_user, as_of_date: AS_OF)
    assessment.update_columns(inputs_version: 1, currency: "JOD", account_ids: [ @cash.id ])

    get zakat_report_path
    assert_response :success
    assert_equal 2, assessment.reload.inputs_version
    assert_equal [ @cash.id ], assessment.included_account_ids
  end

  test "the old setup addresses lead to the report" do
    get "/reports/zakat/edit"
    assert_redirected_to "/reports/zakat"
  end
end
