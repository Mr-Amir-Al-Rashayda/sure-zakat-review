require "test_helper"
require Rails.root.join("test/support/zakat_test_helper").to_s

# The report's requests: who can read and change what (spec §16), the first
# report, account details, debts, rates, dates and the Hawl, and what the
# pages show.
class ZakatReportsControllerTest < ActionDispatch::IntegrationTest
  include ZakatTestHelper

  setup do
    setup_zakat_clock
    @cash = zakat_account("Cash JOD", opening: 6_000)
    @usd = zakat_account("Savings USD", opening: 4_000, currency: "USD", subtype: "savings")
    seed_quote("USD", on: AS_OF, rate: "0.709")
    seed_series("USD", rate: "0.709")
    seed_gold_for_nisab(7_000)
    sign_in zakat_user
  end

  def report_section
    Nokogiri::HTML(response.body).at_css("[data-testid='zakat-report']")
  end

  # The confirmation form the last response rendered in `testid`, as a
  # browser would send it: method, target and every field, plus what the
  # target carries.
  def rendered_confirmation(testid)
    form = Nokogiri::HTML(response.body).at_css("[data-testid='#{testid}'] form")
    assert form, "expected a confirmation form in #{testid}"
    query = Rack::Utils.parse_query(URI.parse(form["action"]).query)
    { method: form["method"], action: form["action"], fields: form.css("input[name]").to_h { |input| [ input["name"], input["value"].to_s ] },
      fingerprint: query["fingerprint"], as_of_date: query["as_of_date"] }
  end

  def submit_rendered(form)
    public_send(form[:method].downcase, form[:action], params: form[:fields])
  end

  def later_report_date
    AS_OF + 3
  end

  # Moves the saved report date through the date form's own route, with the
  # rates for the new date in place, and shows the report that tab lands on.
  def change_report_date(to:)
    seed_quote("USD", on: to, rate: "0.709")
    seed_gold_for_nisab(7_000, on: to)
    patch zakat_report_date_path, params: { zakat_assessment: { as_of_date_calendar: "gregorian", as_of_date: to.iso8601 } }
    assert_redirected_to zakat_report_path
    follow_redirect!
    assert_response :success
    assert_equal to, zakat_user.zakat_assessment.reload.as_of_date
  end

  test "the Reports page links to the Zakat report" do
    get reports_path
    assert_response :success
    assert_select "a[href=?]", zakat_report_path
  end

  test "the Zakat report can be turned off in Settings and back on, keeping the answers" do
    zakat_report({ @cash => "all_mine", @usd => "all_mine" })

    patch user_path(zakat_user), params: { user: { zakat_enabled: "false", redirect_to: "preferences" } }
    refute zakat_user.reload.zakat_enabled?

    get reports_path
    assert_select "[data-testid='zakat-report-link']", count: 0
    get zakat_report_path
    assert_redirected_to reports_path
    assert_equal "The Zakat report is turned off. Turn it on in Settings → Preferences.", flash[:alert]

    patch user_path(zakat_user), params: { user: { zakat_enabled: "true", redirect_to: "preferences" } }
    get zakat_report_path
    assert_response :success
    assert_equal 2, zakat_user.zakat_assessment.account_choices.count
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
    assert_select "[data-testid='zakat-result'][data-verdict='updating']", text: /gathering the exchange rates/
  end

  test "Nisab distinguishes equality from a gap and keeps the published threshold positive" do
    with_test_publication(8_836)
    zakat_report({ @cash => "all_mine", @usd => "all_mine" })
    get zakat_report_path

    assert_select "[data-testid='zakat-nisab-amount']", text: /Nisab threshold\s+8,836\.000 JOD/
    assert_select "#zakat-nisab-status[role=status]", text: /At Nisab\s+Exact match/
    assert_select "#zakat-nisab-status", text: /0\.000 JOD/, count: 0
    assert_select "#zakat-nisab [data-testid='zakat-nisab-source'] a[href=?]", "https://example.com/test-publication"
  end

  test "Nisab shows the direction when the gap rounds to zero" do
    zakat_report({ @cash => "all_mine", @usd => "all_mine" })
    gold_quote = ZakatRateQuote.find_by!(provider: PMA, base: "XAU", requested_on: AS_OF)

    { "Above" => "8835.9997", "Below" => "8836.0003" }.each do |direction, threshold|
      gold_quote.update!(rate: gold_per_ounce_for(threshold))
      get zakat_report_path

      assert_select "[data-testid='zakat-nisab-eligible']", text: /8,836\.000 JOD/
      assert_select "[data-testid='zakat-nisab-amount']", text: /8,836\.000 JOD/
      assert_select "#zakat-nisab-status", text: /#{direction} Nisab by\s+less than 0\.001 JOD/
    end
  end

  test "a missing gold quote never uses the seasonal reference as the threshold" do
    date = Date.new(2026, 3, 1)
    zakat_report({ @cash => "all_mine", @usd => "all_mine" }, as_of: date)
    seed_quote("USD", on: date, rate: "0.709")
    get zakat_report_path
    assert_select "#zakat-nisab-status", text: /Fetching the gold price for 1 March 2026/
    assert_select "#zakat-nisab [data-testid='zakat-nisab-reference']", text: /7,000\.000 JOD/
    assert_select "#zakat-nisab [data-testid='zakat-nisab-figures'], [data-testid='zakat-nisab-difference']", count: 0

    ZakatAssessment::RateSource.source_keys.each do |provider|
      ZakatRateQuote.create!(provider: provider, base: "XAU", quote: "JOD", requested_on: date, status: "error", retrieved_at: Time.current)
    end
    get zakat_report_path
    assert_select "#zakat-nisab-status", text: /No gold price is available/
    assert_select "#zakat-nisab [data-testid='zakat-nisab-figures'], [data-testid='zakat-nisab-difference']", count: 0
  end

  test "a missing currency quote keeps the dated gold threshold but hides the difference" do
    date = AS_OF + 1
    seed_gold_for_nisab(7_000, on: date, quoted_on: AS_OF)
    zakat_report({ @cash => "all_mine", @usd => "all_mine" }, as_of: date)
    get zakat_report_path
    assert_select "#zakat-nisab-status", text: /Waiting for the exchange rates for 5 December 2026/
    assert_select "[data-testid='zakat-nisab-source']", text: /85 g of fine gold · 4 December 2026/
    assert_select "[data-testid='zakat-nisab-eligible'], [data-testid='zakat-nisab-difference']", count: 0
  end

  test "a verified gold threshold stays visible while the comparison waits for history or a balance repair" do
    zakat_user.family.update!(auto_sync_on_login: false)
    zakat_report({ @cash => "all_mine", @usd => "all_mine" })
    ZakatAssessment::Rates.stubs(:series_fetched?).returns(false)
    get zakat_report_path
    assert_select "#zakat-nisab-status", text: /Waiting for historical rates/
    assert_select "[data-testid='zakat-nisab-source']", text: /85 g of fine gold/
    assert_select "[data-testid='zakat-nisab-eligible'], [data-testid='zakat-nisab-difference']", count: 0

    add_entry(@cash, date: AS_OF - 1, amount: 150)
    travel 1.second
    @cash.syncs.create!(status: :failed)
    get zakat_report_path
    assert_select "#zakat-nisab-status", text: /Balances are out of date/
    assert_select "[data-testid='zakat-nisab-amount']", text: /7,000\.000 JOD/
    assert_select "[data-testid='zakat-nisab-eligible'], [data-testid='zakat-nisab-difference']", count: 0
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
    assert_select "[data-testid='zakat-nisab-source']", text: /85 g of fine gold · 4 December 2026/
    assert_select "#zakat-nisab-help", text: /Gold-based estimate · 4 Dec 2026 · 85 g × 82\.353 JOD per gram/
    assert_select "[data-testid='zakat-as-of']", text: /4 December 2026 \(23 Jumada al-Akhirah 1448 AH\)/
  end

  test "the report explains why each account and asset counts or not, and why the amount is an estimate" do
    land = zakat_asset("Land for sale", value: 2_000)
    car = zakat_asset("Family car", value: 9_000, type: "Vehicle")
    report = zakat_report({ @cash => "all_mine", @usd => { share_percent: 40 } })
    report.account_choices.create!(account: land, included: false, purpose: "trade", share_percent: 50)
    report.account_choices.create!(account: car, included: false, purpose: "personal")
    get zakat_report_path

    assert_select "#zakat-explanation", 0 # no separate "How we got this amount" section
    assert_select "[data-testid='zakat-calc-zakat']", text: /Estimated Zakat at 2\.5%\s+203\.360 JOD/
    assert_select "#zakat-result [data-testid='zakat-conditions']", text: /estimated/

    items = css_select("#zakat-details [data-testid='zakat-inputs'] [data-testid='zakat-explain-item']").map { |item| item.text.squish }
    assert items.any? { |item| item.start_with?("Savings USD USD") && item.include?("You own 40% of this.") && item.include?("1 USD = 0.709 JOD") && item.end_with?("1,134.400 JOD") }, items.inspect
    assert items.any? { |item| item.start_with?("Land for sale JOD") && item.include?("Included because you hold it for resale. You own 50% of this.") && item.end_with?("1,000.000 JOD") }, items.inspect
    assert items.any? { |item| item.start_with?("Family car JOD") && item.include?("Excluded because you use it personally.") && item.end_with?("Not counted") }, items.inspect
  end

  test "an account with something missing says Not known yet, never zero, with its fix, under See inputs and sources" do
    zakat_report({ @cash => "all_mine", @usd => { share_percent: nil } })
    get zakat_report_path

    assert_select "[data-testid='zakat-calc-cash']", text: /Cash\s+Not known yet/
    assert_select "[data-testid='zakat-calc-base']", text: /Eligible wealth\s+Not worked out yet/
    assert_select "[data-testid='zakat-inputs'] [data-testid='zakat-explain-item']", text: /Savings USD/ do
      assert_select "[data-testid='zakat-explain-contribution']", text: "Not known yet"
      assert_select "a[href=?]", edit_zakat_report_account_path(@usd), text: "Set share"
    end
  end

  test "the Nisab card and the day-by-day chart show how far the base is from Nisab over the Hawl year" do
    zakat_report({ @cash => "all_mine", @usd => { share_percent: 40 } })
    get zakat_report_path

    assert_select "[data-testid='zakat-comparison']", text: /Above Nisab/
    assert_select "[data-testid='zakat-nisab-percent']", text: "101% of Nisab"
    assert_select "[data-testid='zakat-nisab-eligible']", text: /Eligible wealth\s+7,134\.400 JOD/
    assert_select "[data-testid='zakat-nisab-amount']", text: /Estimated Nisab\s+7,000\.000 JOD/
    assert_select "[data-testid='zakat-nisab-difference']", text: /Above Nisab by\s+134\.400 JOD/
    assert_select "[data-testid='zakat-nisab-formula']", text: /Gold-based estimate · 4 Dec 2026/
    assert_select "header [data-testid='zakat-past-years-link'][href=?]", zakat_report_past_years_path, text: "Review past years", count: 1
    assert_select "[data-testid='zakat-hawl-progress']", text: /355 of 355 days elapsed by the report date/
    assert_select "#zakat-hawl a[href=?]", edit_zakat_report_hawl_path, count: 0 # no "Correct dates" button

    chart = JSON.parse(css_select("[data-controller='zakat-hawl-chart']").first["data-zakat-hawl-chart-data-value"])
    assert_equal HAWL_START.iso8601, chart["points"].first["d"]
    assert_equal AS_OF.iso8601, chart["points"].last["d"]
    assert_equal (AS_OF - HAWL_START).to_i + 1, chart["points"].size
    assert_equal [ 7134.4, 7000.0 ], chart["points"].last.values_at("w", "n")
    assert_equal "Above Nisab by 134.400 JOD", chart["points"].last["c"]
    assert_equal({ "start" => HAWL_START.iso8601, "due" => AS_OF.iso8601, "days" => 355 }, chart["hawl"])
    # The Hawl completes on the report date: one marker for both, with its date.
    assert_equal [ [ "start", "Reached Nisab", "14 Dec 2025" ], [ "as_of_due", "Report date · Hawl completes", "4 Dec 2026" ] ],
                 chart["markers"].map { |marker| marker.values_at("kind", "label", "when") }
    assert_equal "Jumada al-Akhirah 1447", chart["hijri_months"].first["name"]
    assert_select "[data-testid='zakat-hawl-chart-table'] tbody tr", minimum: 12
    assert_select "[data-testid='zakat-hawl-chart-table'] tbody tr:first-child td", text: /14 December 2025/
  end

  test "the report stays in English, whatever locale is asked for" do
    zakat_report({ @cash => "all_mine", @usd => { share_percent: 40 } })
    get zakat_report_path(locale: "ar")

    assert_includes report_section.text, "4 December 2026 (23 Jumada al-Akhirah 1448 AH)"
    refute report_section["dir"]
    refute_match(/[؀-ۿ]/, report_section.text)
  end

  test "an unresolved debt with fresh balances withholds chart and table comparisons" do
    loan = zakat_loan("Car loan", balance: 12_000)
    run_syncs(loan)
    assessment = zakat_report({ @cash => "all_mine", @usd => "all_mine" })
    assert_equal :ready, evaluate(assessment).data_status

    get zakat_report_path
    assert_select "[data-testid='zakat-comparison']", text: /Comparison unavailable/
    assert_select "[data-testid='zakat-chart-evidence']", text: /Review the missing details/
    chart = JSON.parse(css_select("[data-controller='zakat-hawl-chart']").first["data-zakat-hawl-chart-data-value"])
    assert_equal [ AS_OF.iso8601, 7_000.0 ], chart["points"].last.values_at("d", "n")
    assert chart["points"].all? { |point| point.values_at("w", "b", "c") == [ nil, nil, "Not known" ] }
    assert_select "#zakat-hawl-chart tbody tr:last-child", text: /4 December 2026.*7,000\.000 JOD.*Not known/m
    assert_select "#zakat-hawl-chart", text: /(?:Above|Below) Nisab by/, count: 0

    get zakat_report_past_years_path(year: AS_OF.iso8601)
    assert_select "[data-testid='zakat-past-year'][data-status=needs_review]"
    chart = JSON.parse(css_select("[data-controller='zakat-hawl-chart']").first["data-zakat-hawl-chart-data-value"])
    assert chart["points"].all? { |point| point.values_at("w", "b", "c") == [ nil, nil, "Not known" ] }
  end

  test "a completed year's dated comparison is available even while report coverage is unconfirmed" do
    zakat_report({ @cash => "all_mine", @usd => "all_mine" }, coverage: false)
    get zakat_report_past_years_path(year: AS_OF.iso8601)

    assert_select "[data-testid='zakat-chart-evidence']", text: /wealth is available for the year’s end date/
    chart = JSON.parse(css_select("[data-controller='zakat-hawl-chart']").first["data-zakat-hawl-chart-data-value"])
    assert chart["points"][0...-1].all? { |point| point["w"].nil? }
    assert_equal [ AS_OF.iso8601, 8_836.0, 7_000.0, "Above Nisab by 1,836.000 JOD" ], chart["points"].last.values_at("d", "w", "n", "c")
  end

  test "JOD is shown with a Latin symbol across Sure" do
    assert_equal "JD6,000.000", Money.new(6_000, "JOD").format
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
      patch zakat_report_account_path(account), params: { zakat_account_choice: { share_basis: "percent", share_percent: "100", interest_status: "none" } }
      assert_response :not_found
    end
    refute ZakatAccountChoice.exists?(account: [ member_cash, shared, other_family ])
  end

  test "the drawer saves a share and the interest answer together, and refuses an incomplete answer in place" do
    ZakatAssessment.start_for!(zakat_user).update!(as_of_date: AS_OF)

    patch zakat_report_account_path(@usd), params: { zakat_account_choice: { share_basis: "percent", share_percent: "140", interest_status: "none" } }
    assert_response :unprocessable_entity
    assert_select "[data-testid='zakat-account-form']"

    patch zakat_report_account_path(@usd), params: { zakat_account_choice: { share_basis: "percent", share_percent: "40" } }
    assert_response :unprocessable_entity

    patch zakat_report_account_path(@usd), params: { zakat_account_choice: { share_basis: "percent", share_percent: "40", interest_status: "none" } }
    assert_redirected_to zakat_report_path(anchor: "zakat-accounts")
    choice = ZakatAccountChoice.find_by!(account: @usd)
    assert_equal BigDecimal("40"), choice.share_percent
    assert_equal "partly_mine", choice.ownership
  end

  test "a share typed as a JOD amount is saved as the percentage it is of the value" do
    ZakatAssessment.start_for!(zakat_user).update!(as_of_date: AS_OF)

    patch zakat_report_account_path(@usd), params: { zakat_account_choice: { share_basis: "amount", share_amount: "1134.4", interest_status: "none" } }
    assert_equal BigDecimal("40"), ZakatAccountChoice.find_by!(account: @usd).share_percent

    patch zakat_report_account_path(@usd), params: { zakat_account_choice: { share_basis: "amount", share_amount: "5000", interest_status: "none" } }
    assert_response :unprocessable_entity
  end

  test "the share calculator works both ways on the server" do
    zakat_report({ @cash => "all_mine", @usd => "all_mine" })

    get preview_zakat_report_account_path(@usd, share_basis: "percent", share_percent: "40")
    assert_response :success
    assert_includes response.body, "1,134.400 JOD"
    assert_includes response.body, "(1,600.00 USD)"
    assert_select "[data-testid='zakat-share-preview'][data-amount='1134.4']"

    get preview_zakat_report_account_path(@usd, share_basis: "amount", share_amount: "709")
    assert_includes response.body, "25%"
    assert_select "[data-testid='zakat-share-preview'][data-percent='25']"

    get preview_zakat_report_account_path(@usd, share_basis: "percent", share_percent: "140")
    assert_select "[data-testid='zakat-share-preview'] .text-destructive"
  end

  test "a property's purpose and share are saved from its drawer; other people's properties are not reachable" do
    land = zakat_asset("Land for sale", value: 10_000)
    sibling = zakat_user.family.users.create!(email: "sibling2@example.com", first_name: "Sib", last_name: "Ling", role: "member",
                                              password: user_password_test, onboarded_at: Time.current)
    theirs = zakat_asset("Their land", value: 10_000, owner: sibling)
    zakat_report({ @cash => "all_mine", @usd => "all_mine" })

    patch zakat_report_asset_path(land), params: { zakat_account_choice: { purpose: "trade", share_basis: "percent", share_percent: "" } }
    assert_response :unprocessable_entity

    patch zakat_report_asset_path(land), params: { zakat_account_choice: { purpose: "trade", share_basis: "percent", share_percent: "50" } }
    assert_redirected_to zakat_report_path(anchor: "zakat-assets")
    choice = ZakatAccountChoice.find_by!(account: land)
    assert_equal [ "trade", BigDecimal("50") ], [ choice.purpose, choice.share_percent ]

    get zakat_report_path
    assert_select "[data-testid='zakat-asset-row']", text: /Land for sale/
    assert_select "[data-testid='zakat-asset-contribution']", text: "5,000.000 JOD"

    get edit_zakat_report_asset_path(theirs)
    assert_response :not_found
    patch zakat_report_asset_path(theirs), params: { zakat_account_choice: { purpose: "personal" } }
    assert_response :not_found
    get edit_zakat_report_asset_path(@cash)
    assert_response :not_found
  end

  test "a completed account leaves the review list" do
    zakat_report({ @cash => "all_mine", @usd => { share_percent: nil } })
    get zakat_report_path
    assert_select "[data-testid='zakat-result']", text: /Set how much of Savings USD is yours/

    patch zakat_report_account_path(@usd), params: { zakat_account_choice: { share_basis: "percent", share_percent: "40", interest_status: "none" } }
    get zakat_report_path
    assert_select "[data-testid='zakat-result']", text: /Set how much of Savings USD is yours/, count: 0
  end

  test "leaving an account out is remembered, and adding it back keeps its answers" do
    zakat_report({ @cash => "all_mine", @usd => { share_percent: 40 } })

    patch zakat_report_account_path(@usd), params: { zakat_account_choice: { included: "0" } }
    refute ZakatAccountChoice.find_by!(account: @usd).included?

    patch zakat_report_account_path(@usd), params: { zakat_account_choice: { included: "1" } }
    choice = ZakatAccountChoice.find_by!(account: @usd)
    assert choice.included?
    assert_equal BigDecimal("40"), choice.share_percent
  end

  test "coverage and debts are confirmed for the report date only, as they were shown" do
    assessment = zakat_report({ @cash => "all_mine", @usd => "all_mine" }, coverage: false, debts: false)

    patch zakat_report_path(confirm: "coverage", fingerprint: assessment.coverage_fingerprint, as_of_date: AS_OF.iso8601)
    patch zakat_report_path(confirm: "debts", fingerprint: evaluate(assessment).debts_fingerprint, as_of_date: AS_OF.iso8601)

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

    patch zakat_report_path(confirm: "coverage", fingerprint: shown_coverage, as_of_date: AS_OF.iso8601)
    patch zakat_report_path(confirm: "debts", fingerprint: shown_debts, as_of_date: AS_OF.iso8601)

    assessment.reload
    assert_nil assessment.coverage_confirmed_on
    assert_nil assessment.debts_confirmed_on
  end

  # Two tabs of the same user: the first shows the report on one date, the
  # second moves the report to another. The included accounts and the (empty)
  # debts are the same on both dates, so only the date tells them apart.
  test "a coverage confirmation from a tab showing an earlier report date confirms nothing" do
    assessment = zakat_report({ @cash => "all_mine", @usd => "all_mine" }, coverage: false, debts: false)
    get zakat_report_path
    old_tab = rendered_confirmation("zakat-coverage")

    change_report_date(to: later_report_date)
    assert_equal old_tab[:fingerprint], assessment.reload.coverage_fingerprint

    submit_rendered(old_tab)

    assert_redirected_to zakat_report_path(anchor: "zakat-accounts")
    assert_equal I18n.t("zakat_reports.update.changed_since_shown"), flash[:alert]
    assert_nil flash[:notice]
    assessment.reload
    assert_equal later_report_date, assessment.as_of_date
    assert_nil assessment.coverage_confirmed_on
    refute assessment.coverage_confirmed?
  end

  test "a debts confirmation from a tab showing an earlier report date confirms nothing" do
    assessment = zakat_report({ @cash => "all_mine", @usd => "all_mine" }, coverage: false, debts: false)
    get zakat_report_path
    old_tab = rendered_confirmation("zakat-debts-confirmation")

    change_report_date(to: later_report_date)
    assert_equal old_tab[:fingerprint], evaluate(assessment).debts_fingerprint

    submit_rendered(old_tab)

    assert_redirected_to zakat_report_path(anchor: "zakat-debts")
    assert_equal I18n.t("zakat_reports.update.changed_since_shown"), flash[:alert]
    assert_nil flash[:notice]
    assessment.reload
    assert_equal later_report_date, assessment.as_of_date
    assert_nil assessment.debts_confirmed_on
    refute evaluate(assessment).debts_confirmed?
  end

  test "forms shown for the new report date confirm coverage and debts for that date" do
    assessment = zakat_report({ @cash => "all_mine", @usd => "all_mine" }, coverage: false, debts: false)
    change_report_date(to: later_report_date)
    get zakat_report_path
    coverage = rendered_confirmation("zakat-coverage")
    debts = rendered_confirmation("zakat-debts-confirmation")
    assert_equal later_report_date.iso8601, coverage[:as_of_date]
    assert_equal later_report_date.iso8601, debts[:as_of_date]

    submit_rendered(coverage)
    assert_redirected_to zakat_report_path(anchor: "zakat-accounts")
    assert_equal I18n.t("zakat_reports.update.coverage_confirmed"), flash[:notice]
    submit_rendered(debts)
    assert_redirected_to zakat_report_path(anchor: "zakat-debts")
    assert_equal I18n.t("zakat_reports.update.debts_confirmed"), flash[:notice]

    assessment.reload
    assert_equal later_report_date, assessment.coverage_confirmed_on
    assert_equal later_report_date, assessment.debts_confirmed_on
    assert assessment.coverage_confirmed?
    assert evaluate(assessment).debts_confirmed?
  end

  test "a confirmation without the report date it was shown for confirms nothing and keeps saved answers" do
    [ nil, "", "2026-12-4", "20261204", "2026-12-04T00:00:00", "04/12/2026", "2026-W49-5", "not a date", [ AS_OF.iso8601 ] ].each do |sent|
      assessment = zakat_report({ @cash => "all_mine", @usd => "all_mine" }, coverage: true, debts: false)
      confirmed_coverage = [ assessment.coverage_confirmed_on, assessment.coverage_confirmed_account_ids ]
      patch zakat_report_path(confirm: "debts", fingerprint: evaluate(assessment).debts_fingerprint, as_of_date: sent)

      assert_redirected_to zakat_report_path(anchor: "zakat-debts")
      assert_equal I18n.t("zakat_reports.update.changed_since_shown"), flash[:alert], "debts with #{sent.inspect}"
      assessment.reload
      assert_nil assessment.debts_confirmed_on, "debts with #{sent.inspect}"
      assert_equal confirmed_coverage, [ assessment.coverage_confirmed_on, assessment.coverage_confirmed_account_ids ]
      assert_equal AS_OF, assessment.as_of_date

      assessment = zakat_report({ @cash => "all_mine", @usd => "all_mine" }, coverage: false, debts: true)
      confirmed_debts = [ assessment.debts_confirmed_on, assessment.debts_confirmed_fingerprint ]
      patch zakat_report_path(confirm: "coverage", fingerprint: assessment.coverage_fingerprint, as_of_date: sent)

      assert_redirected_to zakat_report_path(anchor: "zakat-accounts")
      assert_equal I18n.t("zakat_reports.update.changed_since_shown"), flash[:alert], "coverage with #{sent.inspect}"
      assessment.reload
      assert_nil assessment.coverage_confirmed_on, "coverage with #{sent.inspect}"
      assert_equal confirmed_debts, [ assessment.debts_confirmed_on, assessment.debts_confirmed_fingerprint ]
      assert_equal AS_OF, assessment.as_of_date
    end
  end

  test "leaving out every account keeps the report, with a way to add them back" do
    zakat_report({ @cash => { included: false }, @usd => { included: false } })
    get zakat_report_path

    assert_response :success
    assert_select "[data-testid='zakat-empty']", 0
    assert_select "form[action=?]", zakat_report_account_path(@cash)
    assert_select "[data-testid='zakat-result']", text: /No accounts are included/
  end

  test "a corrected completion date is kept with the Hawl year it corrects, and can be dropped again" do
    seed_series("USD", rate: "0.709")
    assessment = zakat_report({ @cash => "all_mine", @usd => "all_mine" })
    payment = assessment.payments.create!(hawl_end_on: AS_OF, amount: 50, paid_on: AS_OF)

    patch zakat_report_hawl_path, params: { zakat_assessment: { hawl_due_date: (AS_OF + 1).iso8601, hawl_due_date_shown: "" } }
    assessment.reload
    assert_equal [ HAWL_START, AS_OF + 1 ], [ assessment.hawl_start_date, assessment.hawl_due_date ]
    # The year now completes the day after the report date: not a past year
    # yet, and its payment moved with it and is still shown.
    assert_equal AS_OF + 1, payment.reload.hawl_end_on
    get zakat_report_past_years_path
    assert_select "[data-testid='zakat-year-option']", 0
    assert_select "[data-testid='zakat-unmatched-payments']", text: /For the year to 5 December 2026.+50\.000 JOD/m

    patch zakat_report_hawl_path, params: { zakat_assessment: { use_calculated_due_date: "1" } }
    assert_nil assessment.reload.hawl_due_date
    assert_equal AS_OF, payment.reload.hawl_end_on
    get zakat_report_past_years_path
    assert_select "[data-testid='zakat-year-option'][aria-current=true]", text: /Year to 4 December 2026.+Recorded payments 50\.000 JOD/m
    assert_select "[data-testid='zakat-year-panel'] [data-testid='zakat-payment-status']", text: "Partly paid"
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

  test "the calculation marks the unanswered asset and keeps the verified cash amount" do
    zakat_asset("Land plot", value: 2_000) # its purpose isn't answered yet
    zakat_report({ @cash => "all_mine", @usd => { share_percent: 40 } })
    get zakat_report_path

    assert_select "[data-testid='zakat-calc-cash']", text: /Cash\s+7,134\.400 JOD/
    assert_select "[data-testid='zakat-calc-held']", text: /Assets held for sale\s+Not known yet/
    assert_select "[data-testid='zakat-calc-metals']", 0
  end

  test "How this was calculated starts with the arithmetic, dates it, and keeps inputs and sources behind a disclosure" do
    seed_quote("USD", on: AS_OF + 3, rate: "0.709")
    seed_gold_for_nisab(7_000, on: AS_OF + 3, series: false)
    zakat_report({ @cash => "all_mine", @usd => { share_percent: 40 } }, as_of: AS_OF + 3)
    get zakat_report_path

    assert_select "details#zakat-details > summary", text: "How this was calculated"
    assert_select "[data-testid='zakat-calculation'] tr", 4 # cash, debts, eligible wealth, Zakat
    assert_select "[data-testid='zakat-calc-cash']", text: /Cash\s+7,134\.400 JOD/
    assert_select "[data-testid='zakat-calc-debts']", text: /Eligible debts deducted\s+0\.000 JOD/
    assert_select "[data-testid='zakat-calc-base']", text: /Eligible wealth\s+7,134\.400 JOD/
    assert_select "[data-testid='zakat-calc-zakat']", text: /Estimated Zakat at 2\.5%\s+178\.360 JOD/
    assert_select "[data-testid='zakat-calc-dates']", text: /Report date\s+7 December 2026/
    assert_select "[data-testid='zakat-calc-hawl-date']", text: /Hawl completed\s+4 December 2026/
    assert_select "[data-testid='zakat-calc-dates']", text: /These figures are for the report date, 7 Dec 2026; .+ on 4 Dec 2026, when the Hawl completed, can differ/
    assert_select "#zakat-details details [data-testid='zakat-inputs']", text: /Each account, asset and debt.+Exchange rates and gold price.+Method/m
    question_url = "https://www.darifta.ps/callfatwa/contact.php"
    assert_select "a[href=?]", question_url, 1
    assert_select "#zakat-details details + div a[href=?][target='_blank'][rel~='noopener'][rel~='noreferrer'][data-turbo='false'][aria-describedby='zakat-question-context']",
                  question_url, text: /Ask a Zakat question/ do
      assert_select "span.sr-only", text: "(opens in new tab)"
    end
    assert_select "#zakat-question-context", text: "Use the official Palestinian Dar al-Ifta form for questions about your specific situation."
    assert_select "[data-testid='zakat-calc-missing']", 0
  end

  test "a report dated after the Hawl completed marks the completion and the report date apart, each with its date" do
    seed_quote("USD", on: AS_OF + 3, rate: "0.709")
    seed_gold_for_nisab(7_000, on: AS_OF + 3, series: false)
    zakat_report({ @cash => "all_mine", @usd => { share_percent: 40 } }, as_of: AS_OF + 3)
    get zakat_report_path

    chart = JSON.parse(css_select("[data-controller='zakat-hawl-chart']").first["data-zakat-hawl-chart-data-value"])
    assert_equal [ [ "start", "Reached Nisab", "14 Dec 2025" ], [ "as_of", "Report date", "7 Dec 2026" ], [ "due", "Hawl completes", "4 Dec 2026" ] ],
                 chart["markers"].map { |marker| marker.values_at("kind", "label", "when") }
  end

  # 10,000 JOD held from HAWL_START, so the Hawl completes on AS_OF
  # (4 December 2026), then a 3,500 JOD expense on 6 December.
  def completed_hawl_ledger
    @cash.entries.find_by!(entryable_type: "Valuation").update!(amount: 10_000)
    expense = add_entry(@cash, date: AS_OF + 2, amount: 3_500, name: "Synthetic expense")
    run_syncs(@cash)
    expense
  end

  # The same ledger reported on `as_of` (7 December by default, when 6,500
  # JOD is below the 7,000 JOD Nisab), with the USD account at a 0% share.
  def completed_hawl_report(as_of: AS_OF + 3, shares: { @cash => "all_mine", @usd => "none_mine" }, **attributes)
    unless ZakatRateQuote.exists?(provider: PMA, base: "USD", requested_on: as_of)
      seed_quote("USD", on: as_of, rate: "0.709")
      seed_gold_for_nisab(7_000, on: as_of, series: false)
    end
    zakat_report(shares, as_of: as_of, **attributes)
  end

  def completed_hawl_link
    css_select("[data-testid='zakat-completed-hawl-link']").first
  end

  test "a report dated after its Hawl completed links to that year in Past Years and keeps the report date" do
    expense = completed_hawl_ledger
    assessment = completed_hawl_report
    year_path = zakat_report_past_years_path(year: AS_OF.iso8601)

    get zakat_report_path
    assert_select "[data-testid='zakat-result'][data-verdict='below_nisab']"
    assert_select "[data-testid='zakat-completed-hawl'] #zakat-completed-hawl-context",
                  text: /\AYour Hawl completed on 4 December 2026 \(.+\), before this report date\./
    assert_select "[data-testid='zakat-completed-hawl-link'][href=?][aria-describedby='zakat-completed-hawl-context']", year_path,
                  text: "Review the Hawl ending 4 December 2026"
    assert_select "[data-testid='zakat-past-years-link'][href=?]", zakat_report_past_years_path

    get completed_hawl_link["href"]
    assert_response :success
    assert_select "[data-testid='zakat-year-option'][aria-current=true][href=?]", year_path
    assert_select "[data-testid='zakat-past-year'][data-status='estimated'] [data-testid='zakat-past-year-due']", text: /250\.000 JOD/
    assert_equal AS_OF + 3, assessment.reload.as_of_date

    get zakat_report_path
    assert_select "[data-testid='zakat-as-of'] time[datetime=?]", (AS_OF + 3).iso8601
    assert_select "[data-testid='zakat-result'][data-verdict='below_nisab']"

    # Moved before the completion with Sure's own transaction edit, the
    # expense falls inside the completed year, which is then below Nisab too.
    patch transaction_path(expense), params: { entry: { date: (AS_OF - 1).iso8601, entryable_type: "Transaction" } }
    perform_enqueued_jobs(only: SyncJob)
    assert_equal AS_OF - 1, expense.reload.date

    get zakat_report_path
    assert_select "[data-testid='zakat-completed-hawl-link'][href=?]", year_path
    get year_path
    assert_select "[data-testid='zakat-year-option'][aria-current=true][href=?]", year_path
    assert_select "[data-testid='zakat-past-year'][data-status='below_nisab'] [data-testid='zakat-past-year-due']", text: /0\.000 JOD/
    assert_no_match(/250\.000 JOD/, response.body)
    assert_equal AS_OF + 3, assessment.reload.as_of_date
  end

  test "an estimate dated after the Hawl completed keeps its own completion note and adds only the link" do
    completed_hawl_ledger
    completed_hawl_report(as_of: AS_OF + 1)

    get zakat_report_path
    assert_select "[data-testid='zakat-result'][data-verdict='estimated']"
    assert_select "[data-testid='zakat-conditions']", text: /\AYour Hawl completed on 4 December 2026 \(.+\); this figure is for a later date\.\z/
    assert_select "#zakat-completed-hawl-context", count: 0
    assert_select "[data-testid='zakat-completed-hawl-link'][href=?]:not([aria-describedby])", zakat_report_past_years_path(year: AS_OF.iso8601),
                  text: "Review the Hawl ending 4 December 2026"
  end

  test "a corrected completion date is the year the link opens, and only while it is before the report date" do
    completed_hawl_ledger
    assessment = completed_hawl_report
    get zakat_report_path
    patch zakat_report_hawl_path, params: { zakat_assessment: { hawl_due_date: (AS_OF + 1).iso8601, hawl_due_date_shown: "" } }
    assessment.reload
    assert_equal [ HAWL_START, AS_OF + 1 ], [ assessment.hawl_start_date, assessment.hawl_due_date ]

    year_path = zakat_report_past_years_path(year: (AS_OF + 1).iso8601)
    get zakat_report_path
    assert_select "[data-testid='zakat-completed-hawl-link'][href=?]", year_path, text: "Review the Hawl ending 5 December 2026"
    get year_path
    assert_select "[data-testid='zakat-year-option'][aria-current=true][href=?]", year_path
    assert_select "[data-testid='zakat-past-year'] [data-testid='zakat-past-year-due']", text: /250\.000 JOD/

    [ AS_OF + 3, AS_OF + 4 ].each do |corrected|
      patch zakat_report_hawl_path, params: { zakat_assessment: { hawl_due_date: corrected.iso8601, hawl_due_date_shown: "" } }
      assert_equal corrected, assessment.reload.hawl_due_date
      get zakat_report_path
      assert_nil completed_hawl_link, "a completion on #{corrected} is not before the report date"
      assert_select "[data-testid='zakat-past-years-link'][href=?]", zakat_report_past_years_path
    end
  end

  test "without a known completion before the report date, or with figures updating or incomplete, only the generic link is offered" do
    completed_hawl_ledger
    # [verdict shown, how the report is set up]; the balance update comes
    # last, because its sync is left queued.
    cases = {
      "on the completion day" => [ "estimated", -> { completed_hawl_report(as_of: AS_OF) } ],
      "before the completion" => [ "hawl_in_progress", -> { completed_hawl_report(as_of: AS_OF - 1) } ],
      "never at Nisab, so no completion" => [ "below_nisab", -> { completed_hawl_report(shares: { @cash => "none_mine", @usd => "all_mine" }) } ],
      "coverage not confirmed" => [ "review_needed", -> { completed_hawl_report(coverage: false) } ],
      "prices for the Hawl still being gathered" => [ "updating", -> {
        completed_hawl_report.tap { ZakatAssessment::Rates.stubs(:series_fetched?).returns(false) }
      } ],
      "balances updating" => [ "updating", -> {
        completed_hawl_report.tap { travel 1.second; add_entry(@cash, date: AS_OF - 20, amount: 100).sync_account_later }
      } ]
    }

    cases.each do |label, (verdict, prepare)|
      ZakatAssessment::Rates.stubs(:series_fetched?).returns(true)
      prepare.call
      get zakat_report_path
      assert_select "[data-testid='zakat-result'][data-verdict='#{verdict}']", { count: 1 }, label
      assert_nil completed_hawl_link, label
      assert_select "[data-testid='zakat-completed-hawl']", { count: 0 }, label
      assert_select "[data-testid='zakat-past-years-link'][href=?]", zakat_report_past_years_path
    end
  end

  test "the year the link named stays selected, in the existing unavailable state, while its calculation is updating" do
    completed_hawl_ledger
    completed_hawl_report
    get zakat_report_path
    year_path = completed_hawl_link["href"]

    travel 1.second
    add_entry(@cash, date: AS_OF - 20, amount: 100).sync_account_later
    get year_path
    assert_response :success
    assert_select "#zakat-past-years-status[role=status]", text: /Updating past years/
    assert_select "[data-testid='zakat-year-option'][aria-current=true][href=?]", year_path
    assert_select "[data-testid='zakat-unavailable-year']", text: /Hawl year ending 4 December 2026.+Sure does not have a current calculation for this date\./m
    assert_select "[data-testid='zakat-past-year-due'], [data-testid='zakat-payment-form']", count: 0
  end

  test "the user cannot set their own Nisab: no threshold page, and the card offers no way to change it" do
    zakat_report({ @cash => "all_mine", @usd => "all_mine" })
    get zakat_report_path

    assert_select "[data-testid='zakat-nisab']", text: /Gold-based estimate/
    assert_select "a[href*='/reports/zakat/threshold']", count: 0
    refute_respond_to self, :edit_zakat_report_threshold_path

    get "/reports/zakat/threshold/edit"
    assert_response :not_found
  end

  test "sections offer their actions as buttons: Sure's own Add account flow back to the report, and Add asset" do
    zakat_report({ @cash => "all_mine", @usd => "all_mine" }, coverage: false, debts: false)
    get zakat_report_path

    assert_select "#zakat-accounts a[href=?][data-turbo-frame=modal]", new_account_path(step: "method_select", classification: "asset", return_to: zakat_report_path), text: "Add cash held elsewhere"
    assert_select "#zakat-assets a[href=?][data-turbo-frame=drawer]", new_zakat_report_asset_path, text: "Add asset"
    assert_select "#zakat-debts a[href=?]", new_zakat_report_debt_path, text: "Add other debt due"
    # Accept and confirm actions are green.
    assert_select "[data-testid='zakat-coverage'] button.bg-success", text: "Yes, it's all here"
    assert_select "[data-testid='zakat-debts-confirmation'] button.bg-success", text: "Yes, that's all"
    assert_select "header a[href=?]", edit_zakat_report_date_path, text: "Change date"
    # None of them is an underlined text link any more.
    [ new_account_path(step: "method_select", classification: "asset", return_to: zakat_report_path), new_zakat_report_debt_path, edit_zakat_report_date_path ].each do |href|
      assert_select "a.underline[href=?]", href, count: 0
    end
  end

  test "Add asset lists every kind, shows only that kind's fields, and adds the asset to Sure and the report" do
    zakat_report({ @cash => "all_mine", @usd => "all_mine" })

    get new_zakat_report_asset_path
    assert_select "[data-testid='zakat-asset-kinds'] a", 10
    get new_zakat_report_asset_path(kind: "gold")
    assert_select "[data-testid='zakat-asset-account-impact']", text: /Sure account that contributes to net worth.*account-sharing settings/
    assert_select "[data-testid='zakat-asset-metal-account-value']", text: /opening value for net worth.*your share of the pure metal/
    assert_select "label", text: "Sure account value in JOD (optional)"
    assert_select "input[name='zakat_assessment_new_asset[metal_grams]']"
    assert_select "input[name='zakat_assessment_new_asset[head_count]']", count: 0
    assert_select "input[type=radio][name='zakat_assessment_new_asset[purpose]']", 3
    get new_zakat_report_asset_path(kind: "land")
    assert_select "label", text: /Your estimated price/
    assert_select "[data-testid='zakat-asset-value-hint']", text: /Sure never estimates the price for you/
    get new_zakat_report_asset_path(kind: "silver")
    assert_select "input[name='zakat_assessment_new_asset[metal_price_per_gram]'][required]"
    assert_select "input[name='zakat_assessment_new_asset[metal_price_on]'][required]"
    get new_zakat_report_asset_path(kind: "home")
    assert_select "input[type=radio][name='zakat_assessment_new_asset[purpose]'][value=operating]"
    assert_select "label", text: /Used for work.+A shop, office, workshop or other property you use to run your business/m
    get new_zakat_report_asset_path(kind: "camels")
    assert_select "input[name='zakat_assessment_new_asset[head_count]']"
    assert_select "input[name='zakat_assessment_new_asset[metal_grams]']", count: 0

    assert_difference -> { zakat_user.family.accounts.where(owner: zakat_user).count }, 1 do
      post zakat_report_assets_path, params: { zakat_assessment_new_asset: {
        kind: "gold", name: "Bracelets", valued_on: AS_OF.iso8601, purpose: "saving", share_percent: 100, metal_grams: 40, metal_purity: "0.875"
      } }
    end
    assert_redirected_to zakat_report_path(anchor: "zakat-assets")
    account = zakat_user.family.accounts.find_by!(name: "Bracelets")
    choice = zakat_user.zakat_assessment.choice_for(account)
    assert_equal [ "OtherAsset", "gold", "saving", BigDecimal("35") ], [ account.accountable_type, choice.asset_kind, choice.purpose, choice.pure_grams ]

    post zakat_report_assets_path, params: { zakat_assessment_new_asset: { kind: "silver", name: "Set", valued_on: AS_OF.iso8601, purpose: "saving", metal_grams: 100, metal_purity: "0.925" } }
    assert_response :unprocessable_entity
  end

  test "a grazing herd comes before the headline: Review needed names the herd and opens its details" do
    zakat_report({ @cash => "all_mine", @usd => "all_mine" })
    travel 1.second
    perform_enqueued_jobs(only: SyncJob) do
      post zakat_report_assets_path, params: { zakat_assessment_new_asset: {
        kind: "sheep_goats", name: "Hill flock", valued_on: AS_OF.iso8601, purpose: "grazing", share_percent: 100, head_count: 45, value: 9_000, currency: "JOD"
      } }
    end
    flock = zakat_user.family.accounts.find_by!(name: "Hill flock")

    get zakat_report_path
    assert_select "[data-testid='zakat-result'][data-verdict='review_needed']"
    assert_select "[data-testid='zakat-result']", text: /Hill flock is a grazing herd/ do
      assert_select "a[href=?][data-turbo-frame=drawer]", edit_zakat_report_asset_path(flock), text: "Review asset"
    end
    assert_select "#zakat-asset-#{flock.id} [data-testid='zakat-asset-contribution']", text: "Needs review"
  end

  test "past years list each completed year with its payments kept apart, and earlier years take a labelled estimate" do
    zakat_report({ @cash => "all_mine", @usd => "all_mine" })
    get zakat_report_path
    assert_select "a[href=?]", zakat_report_past_years_path, text: "Review past years"

    get zakat_report_past_years_path
    assert_response :success
    assert_select "[data-testid='zakat-past-year']", 1
    assert_select "[data-testid='zakat-past-year-due']", text: /220\.900 JOD/ # (6,000 + 2,836) x 2.5%
    assert_select "[data-testid='zakat-past-year'] [data-testid='zakat-calculation-status']", text: /Estimated/ # gold-based Nisab
    assert_select "[data-testid='zakat-past-year'] [data-testid='zakat-payment-status']", text: /Unpaid/
    # One list of years, the newest chosen; one year shown at a time.
    assert_select "[data-testid='zakat-year-switcher'] a[data-testid='zakat-year-option']", 1 do |options|
      assert_equal zakat_report_past_years_path(year: AS_OF.iso8601), options.first["href"]
      assert_equal "true", options.first["aria-current"]
      assert_match(/Estimated.*220\.900 JOD/m, options.first.text)
      refute_match(/\bDue\s+220\.900 JOD/, options.first.text)
    end
    assert_select "turbo-frame#zakat-past-years-browser[data-turbo-action=advance] [data-testid='zakat-year-panel'] [data-testid='zakat-past-year']", 1
    chart = JSON.parse(css_select("[data-testid='zakat-past-year-chart'] [data-controller='zakat-hawl-chart']").first["data-zakat-hawl-chart-data-value"])
    assert_equal [ AS_OF.iso8601, AS_OF.iso8601 ], [ chart["to"], chart["points"].last["d"] ]
    assert_equal [ [ "start", "Hawl began", "14 Dec 2025" ], [ "due", "Year completed", "4 Dec 2026" ] ], chart["markers"].map { |marker| marker.values_at("kind", "label", "when") }

    post zakat_report_payments_path, params: { zakat_payment: { hawl_end_on: AS_OF.iso8601, amount: 50, paid_on: TODAY.iso8601 } }
    assert_redirected_to zakat_report_past_years_path(year: AS_OF.iso8601, anchor: "zakat-past-years-browser")
    follow_redirect!
    assert_select "[data-testid='zakat-past-year'] [data-testid='zakat-payment-status']", text: /Partly paid/
    assert_select "[data-testid='zakat-past-year'] [data-testid='zakat-payment-progress'] [role=progressbar][aria-valuenow='22']" # 50 of 220.900

    post zakat_report_past_year_estimates_path, params: { zakat_past_year: { hawl_end_on: (HAWL_START - 10).iso8601, wealth: 8_000, basis: "Savings book" } }
    assert_redirected_to zakat_report_past_years_path(year: (HAWL_START - 10).iso8601, anchor: "zakat-past-years-browser")
    follow_redirect!
    # The new estimate is the year shown; the record year waits in the list.
    assert_select "[data-testid='zakat-year-option']", 2
    assert_select "[data-testid='zakat-year-option'][aria-current=true]", text: /Year to 4 December 2025.*Your estimate.*Needs review/m
    assert_select "[data-testid='zakat-past-year']", 0
    assert_select "[data-testid='zakat-estimated-year']", text: /Estimate/
    assert_select "[data-testid='zakat-estimated-year'] [data-testid='zakat-calculation-status']", text: /Needs review/ # no Nisab given
    assert_select "[data-testid='zakat-estimated-year'] [data-testid='zakat-payment-status']", count: 0

    get zakat_report_past_years_path(year: AS_OF.iso8601)
    assert_select "[data-testid='zakat-past-year'] [data-testid='zakat-payment-status']", text: /Partly paid/
    assert_select "[data-testid='zakat-estimated-year']", 0

    other = ZakatAssessment.create!(user: users(:family_admin), as_of_date: AS_OF)
    payment = other.payments.create!(hawl_end_on: AS_OF, amount: 10, paid_on: AS_OF)
    delete zakat_report_payment_path(payment)
    assert_response :not_found
    assert ZakatPayment.exists?(payment.id)
  end

  test "a past year missing its Nisab shows Needs review and offers an estimate, never Nothing due" do
    ZakatRateQuote.where(base: "XAU").where("requested_on > ?", HAWL_START + 3).delete_all # no gold price after the Hawl began
    zakat_report({ @cash => "all_mine", @usd => "all_mine" })
    get zakat_report_past_years_path

    assert_select "[data-testid='zakat-past-year'][data-status=needs_review]", 1
    assert_select "[data-testid='zakat-past-year'] [data-testid='zakat-calculation-status']", text: /Needs review/
    assert_select "[data-testid='zakat-past-year'] [data-testid='zakat-payment-status']", count: 0
    assert_select "[data-testid='zakat-past-year-due']", text: /Not worked out/
    assert_select "[data-testid='zakat-estimate-this-year']"
    assert_no_match /Nothing due/, response.body
  end

  test "a selected older year keeps its payment while the ledger evidence is updating" do
    start = ZakatAssessment::Hijri.new(1446, 6, 23).to_date
    with_test_publication(7_000, from: start - 10)
    @cash.entries.find_by!(entryable_type: "Valuation").update!(date: start, amount: 9_000)
    run_syncs(@cash)
    assessment = zakat_report({ @cash => "all_mine", @usd => "all_mine" })
    assessment.payments.create!(hawl_end_on: HAWL_START, amount: 17, paid_on: HAWL_START, note: "Older year receipt")
    path = zakat_report_past_years_path(year: HAWL_START.iso8601)

    get path
    assert_select "[data-testid='zakat-year-option']", 2
    assert_select "[data-testid='zakat-past-year-due']", text: /295\.900 JOD/

    entry = add_entry(@cash, date: HAWL_START - 5, amount: 1_000)
    travel 1.second
    entry.sync_account_later
    assert_equal :updating, evaluate(assessment).data_status

    get zakat_report_path
    assert_select "[data-testid='zakat-result'][data-verdict='updating']"
    assert_select "[data-testid='zakat-amount'], [data-testid='zakat-hawl-progress'], [data-controller='zakat-hawl-chart']", count: 0
    assert_select "#zakat-nisab-status", text: /Updating account balances/
    assert_select "[data-testid='zakat-nisab-eligible'], [data-testid='zakat-nisab-difference']", count: 0
    assert_select "#zakat-account-#{@cash.id}", text: /9,000\.000 JOD/, count: 0

    get path
    assert_response :success
    assert_select "#zakat-past-years-status[role=status]", text: /Updating past years/
    assert_select "[data-testid='zakat-year-option'][aria-current=true][href=?]", path
    assert_select "[data-testid='zakat-year-panel']", text: /Older year receipt.*17\.000 JOD/m
    assert_select "[data-testid='zakat-past-year-due'], [data-testid='zakat-payment-progress'], [data-testid='zakat-payment-status'], [data-testid='zakat-past-year-chart'], [data-testid='zakat-payment-form']", count: 0
    assert_no_match(/295\.900 JOD|Nothing due/, response.body)

    perform_enqueued_jobs(only: SyncJob)
    get path
    assert_select "[data-testid='zakat-year-option'][aria-current=true][href=?]", path
    assert_select "[data-testid='zakat-past-year-due']", text: /270\.900 JOD/
  end

  test "past years requests cold historical rates and keeps the explicit estimate target" do
    assessment = zakat_report({ @cash => "all_mine", @usd => "all_mine" })
    old_year = HAWL_START - 10
    assessment.past_year_estimates.create!(hawl_end_on: old_year, wealth: 8_000, basis: "Older savings book")
    assessment.past_year_estimates.create!(hawl_end_on: AS_OF, wealth: 9_000, basis: "Newer savings book")
    assessment.payments.create!(hawl_end_on: old_year, amount: 24, paid_on: AS_OF, note: "Older saved payment")
    ZakatAssessment::Rates.stubs(:series_fetched?).returns(false)

    assert_enqueued_with(job: ZakatRatesJob, args: [ assessment ]) do
      get zakat_report_past_years_path(estimate_for: old_year.iso8601)
    end

    assert_response :success
    assert_select "#zakat-past-years-status[role=status]", text: /Updating past years/
    assert_select "[data-testid='zakat-no-record-years']", count: 0
    assert_select "[data-testid='zakat-year-option'][aria-current=true][href=?]", zakat_report_past_years_path(year: old_year.iso8601)
    assert_select "[data-testid='zakat-year-panel']", text: /Older savings book.*Older saved payment/m
    assert_select "[data-testid='zakat-year-panel']", text: /Newer savings book/, count: 0
    assert_select "form[data-testid='zakat-estimate-form'] input[name='zakat_past_year[hawl_end_on]'][value=?]", old_year.iso8601
    assert_select "[data-testid='zakat-past-year-due'], [data-testid='zakat-past-year-chart']", count: 0
  end

  test "invalid past year forms keep the selected year, submitted values and recorded payments" do
    assessment = zakat_report({ @cash => "all_mine", @usd => "all_mine" })
    old_year = HAWL_START - 10
    assessment.past_year_estimates.create!(hawl_end_on: old_year, wealth: 8_000, basis: "Older savings book")
    assessment.payments.create!(hawl_end_on: old_year, amount: 24, paid_on: AS_OF, note: "Saved receipt")
    path = zakat_report_past_years_path(year: old_year.iso8601)
    ZakatAssessment::Rates.stubs(:series_fetched?).returns(false)

    get path
    form = css_select("form[data-testid='zakat-estimate-form']").sole
    form_year = form.at_css("input[name=year]")["value"]
    assert_equal old_year.iso8601, form_year

    assert_no_difference -> { assessment.past_year_estimates.count } do
      post form["action"], params: {
        year: form_year, zakat_past_year: { hawl_end_on: "bad-date", wealth: 7_321, basis: "Draft savings notes" }
      }
    end
    assert_response :unprocessable_entity
    assert_select "[data-testid='zakat-year-option'][aria-current=true][href=?]", path
    assert_select "form[data-testid='zakat-estimate-form'] input[name='zakat_past_year[wealth]'][value='7321']"
    assert_select "form[data-testid='zakat-estimate-form'] textarea[name='zakat_past_year[basis]']", text: "Draft savings notes"
    assert_select "[data-testid='zakat-year-panel']", text: /Saved receipt.*24\.000 JOD/m

    assert_no_difference -> { assessment.payments.count } do
      post zakat_report_payments_path, params: {
        zakat_payment: { hawl_end_on: old_year.iso8601, amount: -9, paid_on: TODAY.iso8601, note: "Draft receipt" }
      }
    end
    assert_response :unprocessable_entity
    assert_select "[data-testid='zakat-year-option'][aria-current=true][href=?]", path
    assert_select "form[data-testid='zakat-payment-form'] input[name='zakat_payment[amount]'][value='-9']"
    assert_select "form[data-testid='zakat-payment-form'] input[name='zakat_payment[note]'][value='Draft receipt']"
    assert_select "[data-testid='zakat-year-panel']", text: /Saved receipt.*24\.000 JOD/m
  end

  test "a requested date stays selected when a rebuild removes its anniversary" do
    assessment = zakat_report({ @cash => "all_mine", @usd => "all_mine" })
    assessment.past_year_estimates.create!(hawl_end_on: HAWL_START, wealth: 8_000, basis: "Another saved year")
    path = zakat_report_past_years_path(year: AS_OF.iso8601)
    get path
    assert_select "[data-testid='zakat-past-year-due']", text: /220\.900 JOD/

    @cash.entries.find_by!(entryable_type: "Valuation").update!(amount: 1_000)
    run_syncs(@cash)

    get path
    assert_select "[data-testid='zakat-year-option'][aria-current=true][href=?]", path
    assert_select "[data-testid='zakat-unavailable-year']"
    assert_select "[data-testid='zakat-payment-form']", count: 0
    assert_no_difference -> { assessment.payments.count } do
      post zakat_report_payments_path, params: { zakat_payment: { hawl_end_on: AS_OF.iso8601, amount: 12, paid_on: AS_OF.iso8601 } }
    end
    assert_response :unprocessable_entity
    assert_equal "Sure does not have a current calculation for this date.", flash[:alert]
    assert_select "[data-testid='zakat-year-option'][aria-current=true][href=?]", path

    [ "2026-02-30", (AS_OF + 1).iso8601 ].each do |invalid_year|
      get zakat_report_past_years_path(year: invalid_year)
      assert_response :success
      assert_select "[data-testid='zakat-year-option'][aria-current=true][href=?]", zakat_report_past_years_path(year: HAWL_START.iso8601)
    end
  end

  test "a recovered calculation and a saved estimate are both visible with the payment" do
    @cash.entries.find_by!(entryable_type: "Valuation").update!(amount: 9_000)
    run_syncs(@cash)
    assessment = zakat_report({ @cash => "all_mine", @usd => "none_mine" })
    assessment.past_year_estimates.create!(hawl_end_on: AS_OF, wealth: 10_000, nisab: 7_000, basis: "Manual savings estimate")
    assessment.payments.create!(hawl_end_on: AS_OF, amount: 200, paid_on: AS_OF, note: "Recorded receipt")
    path = zakat_report_past_years_path(year: AS_OF.iso8601)
    entry = add_entry(@cash, date: AS_OF - 5, amount: 1_500)
    travel 1.second
    entry.sync_account_later

    get path
    assert_select "[data-testid='zakat-estimate-figures']", text: /250\.000 JOD.*Manual savings estimate/m
    assert_select "[data-testid='zakat-year-panel']", text: /Recorded receipt.*200\.000 JOD/m
    assert_select "[data-testid='zakat-past-year-due'], [data-testid='zakat-past-year-chart']", count: 0

    perform_enqueued_jobs(only: SyncJob)
    get path
    assert_select "[data-testid='zakat-estimate-figures']", text: /250\.000 JOD.*Manual savings estimate/m
    assert_select "[data-testid='zakat-past-year']", text: /187\.500 JOD/
    assert_select "[data-testid='zakat-year-panel']", text: /Recorded receipt.*200\.000 JOD/m
    assert_select "[data-testid='zakat-year-panel']", text: /Remaining 50\.000 JOD.*Payment progress and remaining balance use your personal estimate/m
    assert_select "[data-testid='zakat-payment-progress'] [role=progressbar][aria-valuenow='80']"
  end

  test "the result offers one next action and keeps other review items and verified cash accessible" do
    zakat_report({ @cash => "all_mine", @usd => {} }, coverage: false)
    get zakat_report_path

    assert_select "#zakat-result-status", text: /Set how much of Savings USD is yours/
    actions = css_select("#zakat-result a").select do |link|
      link["href"] == edit_zakat_report_account_path(@usd) && link.ancestors("details").empty?
    end
    assert_equal [ "Set share" ], actions.map { |link| link.text.strip }
    assert_select "details [data-testid='zakat-reason'] a", text: "Review cash coverage"
    assert_select "#zakat-result [data-testid='zakat-partial']", text: /Verified so far\s+6,000\.000 JOD/
  end

  test "the report date can be set in the Hijri calendar and is saved as one date" do
    zakat_report({ @cash => "all_mine", @usd => "all_mine" })

    patch zakat_report_date_path, params: { zakat_assessment: { as_of_date_calendar: "hijri", as_of_date_hijri_year: "1448", as_of_date_hijri_month: "6", as_of_date_hijri_day: "20" } }
    assert_equal Date.new(2026, 12, 1), zakat_user.zakat_assessment.reload.as_of_date

    patch zakat_report_date_path, params: { zakat_assessment: { as_of_date_calendar: "hijri", as_of_date_hijri_year: "1448", as_of_date_hijri_month: "2", as_of_date_hijri_day: "30" } }
    assert_response :unprocessable_entity
    assert_select "#zakat_assessment_as_of_date_calendar_hijri[checked]"
    assert_select "#zakat_assessment_as_of_date_hijri_day[value='30']"
    assert_equal Date.new(2026, 12, 1), zakat_user.zakat_assessment.reload.as_of_date

    get zakat_report_date_preview_path(frame: "p", date_calendar: "gregorian", date: "2026-12-04")
    assert_includes response.body, "4 December 2026 (23 Jumada al-Akhirah 1448 AH)"
  end

  test "date preview converts both ways using an unsaved Hawl offset" do
    assessment = zakat_report({ @cash => "all_mine", @usd => "all_mine" })
    date = Date.new(2026, 11, 9)
    hijri = ZakatAssessment::Hijri.from_date(date, offset: 1)

    get zakat_report_date_preview_path(format: :json), params: { date: date.iso8601, offset: "1" }
    preview = response.parsed_body
    assert_equal [ date.iso8601, hijri.day, hijri.month, hijri.year ],
                 preview.values_at("date", "date_hijri_day", "date_hijri_month", "date_hijri_year")

    get zakat_report_date_preview_path(format: :json), params: {
      date_calendar: "hijri", offset: "1", date_hijri_day: hijri.day, date_hijri_month: hijri.month, date_hijri_year: hijri.year
    }
    assert_equal preview, response.parsed_body

    get zakat_report_date_preview_path(format: :json), params: { date_calendar: "hijri" }
    assert_equal [ nil, false, nil ], response.parsed_body.values_at("date", "invalid", "text")
    assert_equal [ AS_OF, 0 ], assessment.reload.attributes.values_at("as_of_date", "hijri_offset_days")

    corrected = ZakatAssessment::Hijri.from_date(AS_OF - 1, offset: 1)
    patch zakat_report_hawl_path, params: { zakat_assessment: {
      hijri_offset_days: "1", hawl_due_date_calendar: "hijri", hawl_due_date_hijri_year: corrected.year,
      hawl_due_date_hijri_month: corrected.month, hawl_due_date_hijri_day: corrected.day
    } }
    assert_equal [ AS_OF - 1, 1 ], assessment.reload.attributes.values_at("hawl_due_date", "hijri_offset_days")

    patch zakat_report_hawl_path, params: { zakat_assessment: {
      hijri_offset_days: "1", use_calculated_due_date: "1", hawl_due_date_calendar: "hijri"
    } }
    assert_nil assessment.reload.hawl_due_date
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
