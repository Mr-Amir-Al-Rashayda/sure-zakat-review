require "application_system_test_case"
require Rails.root.join("test/support/zakat_test_helper").to_s

# The report in a real browser: Reports → Zakat with cash accounts
# preselected, Account details with the share typed as a percentage and the
# JOD amount filled in by the server, the review list emptying as answers are
# saved, a property marked as held for sale, the estimate with ISO codes, and
# the phone layout. Balances come from the real sync and rates from the cache,
# dated today (the browser shares the clock).
class ZakatReportTest < ApplicationSystemTestCase
  include ZakatTestHelper

  setup do
    ensure_tailwind_build
    Account::MarketDataImporter.any_instance.stubs(:import_all)
    ZakatAssessment::Rates.stubs(:series_fetched?).returns(true)
    today = Date.current
    @cash = zakat_account("Cash JOD", opening: 6_000, opened_on: today - 400)
    @usd = zakat_account("Savings USD", opening: 4_000, currency: "USD", subtype: "savings", opened_on: today - 400)
    @land = zakat_asset("Land for sale", value: 2_000, opened_on: today - 400)
    seed_quote("USD", on: today, rate: "0.709")
    seed_series("USD", rate: "0.709", from: today - 410, to: today)
    seed_series("XAU", rate: gold_per_ounce_for(7_000), from: today - 410, to: today)
    seed_quote("XAU", on: today, rate: gold_per_ounce_for(7_000))
    sign_in zakat_user
  end

  test "answers account and property details on the report and reaches an estimate in JOD" do
    visit reports_path
    click_on "Zakat"

    within "[data-testid=zakat-result]" do
      assert_text "Review needed"
      assert_text "Set how much of Cash JOD is yours."
      find("summary", text: /more items to review/).click
      assert_text "Set how much of Savings USD is yours."
    end
    assert_selector "[data-testid=zakat-account-row]", count: 2

    click_on "Savings USD"
    within "[data-testid=zakat-account-form]" do
      fill_in "My share (%)", with: "40"
      assert_text "1,134.400 JOD"
      assert_field "Your share (JOD)", with: "1134.4"
      choose "zakat_account_choice_interest_status_none"
      click_on "Save"
    end
    assert_text "Savings USD updated."
    within "[data-testid=zakat-result]" do
      assert_no_text "Savings USD"
    end

    click_on "Cash JOD"
    within "[data-testid=zakat-account-form]" do
      fill_in "Your share (JOD)", with: "6000"
      assert_text "100%"
      assert_field "My share (%)", with: "100"
      choose "zakat_account_choice_interest_status_none"
      click_on "Save"
    end
    assert_text "Cash JOD updated."

    within "[data-testid=zakat-assets]" do
      click_on "Set purpose"
    end
    within "[data-testid=zakat-asset-form]" do
      choose "zakat_account_choice_purpose_trade"
      fill_in "My share (%)", with: "50"
      click_on "Save"
    end
    within "[data-testid=zakat-assets]" do
      assert_text "1,000.000 JOD"
    end

    within("#zakat-coverage") { click_on "Yes, it's all here" }
    assert_selector "#zakat-coverage", text: /You confirmed all your cash/
    within("[data-testid=zakat-debts-confirmation]") { click_on "Yes, that's all" }
    assert_selector "[data-testid=zakat-debts-confirmation]", text: /You confirmed these are all your debts/

    within "[data-testid=zakat-result]" do
      assert_text "Estimated Zakat"
      assert_text "203.360 JOD" # (6,000 + 1,134.4 + 1,000) × 2.5%
    end
    within "[data-testid=zakat-nisab]" do
      assert_text "Above Nisab"
      assert_selector "#zakat-nisab-help:not([open]) > summary", text: "Minimum wealth threshold for Zakat"
      find("summary", text: "How it works").click
      assert_selector "[data-testid=zakat-nisab-percent]", text: "116% of Nisab"
      assert_selector "[data-testid=zakat-nisab-eligible]", text: /Eligible wealth\s+8,134\.400 JOD/
      assert_selector "[data-testid=zakat-nisab-amount]", text: /Estimated Nisab\s+7,000\.000 JOD/
      assert_selector "[data-testid=zakat-nisab-difference]", text: /Above Nisab by\s+1,134\.400 JOD/
      assert_text "Gold-based estimate"
    end
    within "[data-testid=zakat-details]" do
      find("summary", text: "How this was calculated").click
      assert_selector "[data-testid=zakat-calc-cash]", text: /Cash\s+7,134\.400 JOD/
      assert_selector "[data-testid=zakat-calc-held]", text: /Assets held for sale\s+\+1,000\.000 JOD/
      assert_selector "[data-testid=zakat-calc-base]", text: /Eligible wealth\s+8,134\.400 JOD/
      assert_selector "[data-testid=zakat-calc-zakat]", text: /Zakat at 2\.5%\s+203\.360 JOD/
      assert_selector "[data-testid=zakat-inputs]", visible: :hidden # behind "See inputs and sources"
    end
    assert_selector "header [data-testid=zakat-past-years-link]", text: "Review past years", count: 1
    assert_no_text "PS-CASH-V1"

    # The day-by-day chart draws, and the keyboard moves its readout.
    find("#zakat-hawl-chart > summary").click
    chart = find("[data-zakat-hawl-chart-target=canvas] svg")
    assert_selector "[data-zakat-hawl-chart-target=canvas] svg path", minimum: 3
    # The report date (solid) and the Hawl's completion (dashed) read apart, each with its date.
    within("[data-zakat-hawl-chart-target=canvas]") do
      assert_selector "svg text", text: /\AReport date · \d{1,2} [A-Z][a-z]{2} \d{4}\z/
      assert_selector "svg text", text: /\AHawl completes · \d{1,2} [A-Z][a-z]{2} \d{4}\z/
      assert_selector "svg line[stroke-dasharray='4 3']", minimum: 1, visible: :all # a vertical hairline has no width
      assert_selector "svg path[stroke-dasharray='4 3']", count: 1
    end
    readout = "[data-testid=zakat-chart-readout]"
    assert_selector "#{readout} time[datetime='#{Date.current}']"
    chart.send_keys(:arrow_left)
    assert_selector "#{readout} time[datetime='#{Date.current - 1}']"
    within "[data-testid=zakat-hawl-chart]" do
      assert_selector readout, text: /Eligible wealth.*Above Nisab by/m
      assert_selector "[role=status]", text: "Above Nisab by", visible: :all
      assert_no_selector ".chart-tooltip"
    end
    chart.send_keys(:end)
    assert_selector "#{readout} time[datetime='#{Date.current}']"

    page.driver.browser.manage.window.resize_to(375, 812)
    visit zakat_report_path
    assert_text "Estimated Zakat"
    overflow = page.evaluate_script("document.documentElement.scrollWidth - document.documentElement.clientWidth")
    assert_operator overflow, :<=, 0, "the report must not scroll sideways on a phone"
    within("[data-testid=zakat-nisab]") do
      find("summary", text: "How it works").click
      assert_selector "[data-testid=zakat-nisab-percent]", text: "116% of Nisab"
      assert_selector "[data-testid=zakat-nisab-difference]", text: /Above Nisab by\s+1,134\.400 JOD/
    end
    browser = page.driver.browser
    if browser.respond_to?(:execute_cdp)
      browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: 320, height: 812, deviceScaleFactor: 1, mobile: true)
      assert_equal 320, page.evaluate_script("window.innerWidth")
    end
    zakat_user.update!(theme: "dark")
    visit zakat_report_path
    assert_selector "html[data-theme='dark']"
    within "#zakat-details" do
      find("#zakat-details > summary").send_keys(:enter)
      find("summary", text: "See inputs and sources").send_keys(:tab)
      question_link = find("a:focus-visible", text: "Ask a Zakat question")
      assert_selector "#zakat-question-context", text: "Palestinian Dar al-Ifta"
      assert page.evaluate_script(<<~JS, question_link), "the focused help link must fit a phone and have a visible outline"
        (() => {
          const link = arguments[0];
          const bounds = link.getBoundingClientRect();
          const style = getComputedStyle(link);
          return bounds.left >= 0 && bounds.right <= window.innerWidth && bounds.height >= 24 &&
                 style.outlineStyle === "solid" && parseFloat(style.outlineWidth) > 0;
        })()
      JS
    end
    find("#zakat-hawl-chart > summary").click
    within "#zakat-hawl-chart" do
      assert_selector "#{readout} [data-field=hijri]", text: "AH"
      assert page.evaluate_script(<<~JS), "chart labels must fit inside the mobile plot"
        (() => {
          const svg = document.querySelector("#zakat-hawl-chart svg[role=img]");
          return Array.from(svg.querySelectorAll("text")).every((label) => {
            const box = label.getBBox();
            return box.x >= -1 && box.x + box.width <= svg.width.baseVal.value + 1;
          });
        })()
      JS
      if browser.respond_to?(:execute_cdp)
        hit_area = find("svg[role=img] rect[fill='transparent']")
        page.execute_script("arguments[0].scrollIntoView({ block: 'center' })", hit_area)
        point = page.evaluate_script(<<~JS, hit_area)
          (() => {
            const rect = arguments[0].getBoundingClientRect();
            return { x: Math.round(rect.left + rect.width / 2), y: Math.round(rect.top + rect.height / 2) };
          })()
        JS
        browser.execute_cdp("Input.dispatchTouchEvent", type: "touchStart", touchPoints: [ point ])
        browser.execute_cdp("Input.dispatchTouchEvent", type: "touchEnd", touchPoints: [])
        assert_no_selector "#{readout} time[datetime='#{Date.current}']"
      end
      find("summary", text: "Show key dates as a table").click
      assert_selector "[data-testid=zakat-hawl-chart-table] tbody tr", minimum: 1
    end
  ensure
    browser.execute_cdp("Emulation.clearDeviceMetricsOverride") if browser&.respond_to?(:execute_cdp)
  end

  test "a Turbo refresh keeps the Nisab explanation open and updates its figures" do
    report = zakat_report({ @cash => "all_mine", @usd => "all_mine" }, as_of: Date.current)
    report.account_choices.create!(account: @land, included: false, purpose: "personal")
    visit zakat_report_path
    find("#zakat-nisab-help summary").send_keys(:enter)
    assert_selector "#zakat-nisab-help", text: "126% of Nisab"

    add_entry(@cash, date: Date.current - 1, amount: 100)
    run_syncs(@cash)
    page.execute_script("Turbo.visit(location.href, { action: 'replace' })")

    assert_selector "#zakat-nisab-status .privacy-sensitive", text: "1,736.000 JOD"
    assert_selector "#zakat-nisab-help[open] summary:focus"
    assert_selector "#zakat-nisab-help .privacy-sensitive", text: "124% of Nisab"
  end

  test "chart readout and table withhold the comparison while debts need review" do
    loan = zakat_loan("Car loan", balance: 12_000)
    run_syncs(loan)
    report = zakat_report({ @cash => "all_mine", @usd => "all_mine" }, as_of: Date.current)
    report.account_choices.create!(account: @land, included: false, purpose: "personal")

    browser = page.driver.browser
    viewports = browser.respond_to?(:execute_cdp) ? %i[desktop phone] : [ :desktop ]
    viewports.each do |viewport|
      if viewport == :phone
        browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: 320, height: 812, deviceScaleFactor: 1, mobile: true)
      end
      visit zakat_report_path
      assert_equal 320, page.evaluate_script("window.innerWidth") if viewport == :phone

      find("#zakat-hawl-chart > summary").click
      within "#zakat-hawl-chart" do
        assert_text "Review the missing details"
        assert_selector "[data-testid=zakat-chart-readout] [data-field=wealth]", text: "Not known for this day"
        assert_selector "[data-testid=zakat-chart-readout] [data-field=nisab]", text: "7,000.000 JOD"
        assert_selector "[data-testid=zakat-chart-readout] [data-field=comparison]", text: "Not known"
        find("summary", text: "Show key dates as a table").click
        assert_selector "tbody tr:last-child", text: /7,000\.000 JOD.*Not known/
        assert_no_text(/(?:Above|Below) Nisab by/)
      end
    end
  ensure
    browser.execute_cdp("Emulation.clearDeviceMetricsOverride") if browser&.respond_to?(:execute_cdp)
  end

  test "the Nisab card and How this was calculated read clearly below Nisab and when the report is incomplete" do
    @land_choice = ->(report) { report.account_choices.create!(account: @land, included: false, purpose: "personal") }
    shots = ENV["ZAKAT_SCREENSHOTS"].present?

    # Below Nisab: only 1% of the cash is the user's.
    report = zakat_report({ @cash => { share_percent: 1 }, @usd => { share_percent: 0 } }, as_of: Date.current)
    @land_choice.(report)
    [ [ 1400, 1000, "desktop" ], [ 375, 812, "phone" ] ].each do |width, height, name|
      page.driver.browser.manage.window.resize_to(width, height)
      visit zakat_report_path
      within "[data-testid=zakat-nisab]" do
        assert_text "Below Nisab"
        assert_no_selector "[data-testid=zakat-nisab-percent]"
        find("summary", text: "How it works").click
        assert_selector "[data-testid=zakat-nisab-percent]", text: "0% of Nisab"
        assert_selector "[data-testid=zakat-nisab-difference]", text: /Below Nisab by\s+6,940\.000 JOD/
      end
      within "[data-testid=zakat-details]" do
        find("summary", text: "How this was calculated").click
        assert_selector "[data-testid=zakat-calc-zakat]", text: /None \(below Nisab\)/
      end
      assert_operator page.evaluate_script("document.documentElement.scrollWidth - document.documentElement.clientWidth"), :<=, 0
      if shots
        page.execute_script("document.getElementById('zakat-nisab').scrollIntoView()")
        page.save_screenshot(Rails.root.join("tmp/screenshots/zakat_below_nisab_#{name}.png"))
      end
    end

    # Incomplete: the USD account's share isn't set.
    report = zakat_report({ @cash => "all_mine", @usd => { share_percent: nil } }, as_of: Date.current)
    @land_choice.(report)
    [ [ 1400, 1000, "desktop" ], [ 375, 812, "phone" ] ].each do |width, height, name|
      page.driver.browser.manage.window.resize_to(width, height)
      visit zakat_report_path
      within "[data-testid=zakat-nisab]" do
        assert_text "Comparison unavailable"
        assert_no_selector "[data-testid=zakat-nisab-percent]"
      end
      within "[data-testid=zakat-result]" do
        assert_text "Set how much of Savings USD is yours."
        assert_link "Set share"
      end
      within "[data-testid=zakat-details]" do
        find("summary", text: "How this was calculated").click
        assert_selector "[data-testid=zakat-calc-cash]", text: /Cash\s+Not known yet/
      end
      assert_operator page.evaluate_script("document.documentElement.scrollWidth - document.documentElement.clientWidth"), :<=, 0
      if shots
        page.execute_script("document.getElementById('zakat-nisab').scrollIntoView()")
        page.save_screenshot(Rails.root.join("tmp/screenshots/zakat_incomplete_#{name}.png"))
        page.execute_script("document.getElementById('zakat-details').scrollIntoView()")
        page.save_screenshot(Rails.root.join("tmp/screenshots/zakat_incomplete_details_#{name}.png"))
      end
    end
  end

  test "Past Years keeps the chosen year and payment while history is updating on a phone" do
    report = zakat_report({ @cash => "all_mine", @usd => "all_mine" }, as_of: Date.current)
    older = Date.current - 370
    newer = Date.current - 15
    report.payments.create!(hawl_end_on: older, paid_on: older, amount: 24, note: "Older saved payment")
    report.past_year_estimates.create!(hawl_end_on: newer, wealth: 8_000, basis: "Newer savings book")
    ZakatAssessment::Rates.stubs(:series_fetched?).returns(false)
    page.driver.browser.manage.window.resize_to(375, 812)

    older_path = zakat_report_past_years_path(year: older.iso8601)
    newer_path = zakat_report_past_years_path(year: newer.iso8601)
    visit older_path
    assert_selector "#zakat-past-years-status[role=status]"
    assert_selector "[data-testid=zakat-year-option][aria-current=true][href='#{older_path}']"
    within "[data-testid=zakat-year-panel]" do
      assert_text "Older saved payment"
      assert_text "24.000 JOD"
      assert_no_selector "[data-testid=zakat-past-year-due], [data-testid=zakat-payment-progress]"
    end

    find("[data-testid=zakat-year-option][href='#{newer_path}']").click
    assert_current_path newer_path
    assert_selector "[data-testid=zakat-year-panel]", text: "Newer savings book"
    find("[data-testid=zakat-year-option][href='#{older_path}']").click
    assert_current_path older_path
    assert_selector "[data-testid=zakat-year-panel]", text: "Older saved payment"
    assert_operator page.evaluate_script("document.documentElement.scrollWidth - document.documentElement.clientWidth"), :<=, 0
  end

  test "on a phone, the keyboard reaches the completed Hawl from a later report below Nisab, and the report date stays" do
    # 10,000 JOD held from the account's first day; the Hawl completes one
    # Hijri year later, then a 3,500 JOD expense leaves it below Nisab.
    completed_on = ZakatAssessment.new.hijri_anniversary(Date.current - 400, 1)
    report_on = completed_on + 3
    @cash.entries.find_by!(entryable_type: "Valuation").update!(amount: 10_000)
    add_entry(@cash, date: completed_on + 2, amount: 3_500, name: "Synthetic expense")
    run_syncs(@cash)
    seed_quote("USD", on: report_on, rate: "0.709")
    seed_quote("XAU", on: report_on, rate: gold_per_ounce_for(7_000))
    report = zakat_report({ @cash => "all_mine", @usd => "none_mine" }, as_of: report_on)
    report.account_choices.create!(account: @land, included: false, purpose: "personal")
    year_path = zakat_report_past_years_path(year: completed_on.iso8601)
    # A window resize stops at 500 CSS px in headless Chrome, so the 320 px
    # phone comes from device emulation.
    browser = page.driver.browser
    browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: 320, height: 812, deviceScaleFactor: 1, mobile: true) if browser.respond_to?(:execute_cdp)

    visit zakat_report_path
    assert_equal 320, page.evaluate_script("window.innerWidth") if browser.respond_to?(:execute_cdp)
    assert_selector "[data-testid=zakat-result][data-verdict=below_nisab]"
    assert_selector "[data-testid=zakat-completed-hawl-link][href='#{year_path}']",
                    text: "Review the Hawl ending #{completed_on.day} #{Date::MONTHNAMES[completed_on.month]} #{completed_on.year}"
    left, right, card_right = page.evaluate_script(<<~JS)
      (() => {
        const link = document.querySelector("[data-testid=zakat-completed-hawl-link]").getBoundingClientRect();
        const card = document.querySelector("[data-testid=zakat-result]").getBoundingClientRect();
        return [link.left, link.right, card.right];
      })()
    JS
    assert_operator left, :>=, 0
    assert_operator right, :<=, card_right, "the completed-Hawl link must wrap inside the result card"
    assert_operator page.evaluate_script("document.documentElement.scrollWidth - document.documentElement.clientWidth"), :<=, 0

    find("[data-testid=zakat-past-years-link]").send_keys(:tab)
    assert_equal "zakat-completed-hawl-link", page.evaluate_script("document.activeElement.dataset.testid")
    page.driver.browser.switch_to.active_element.send_keys(:enter)

    assert_current_path year_path
    assert_selector "[data-testid=zakat-year-option][aria-current=true][href='#{year_path}']"
    assert_selector "[data-testid=zakat-year-panel] [data-testid=zakat-past-year-due]", text: "250.000 JOD"
    assert_operator page.evaluate_script("document.documentElement.scrollWidth - document.documentElement.clientWidth"), :<=, 0
    assert_equal report_on, zakat_user.zakat_assessment.reload.as_of_date

    go_back
    assert_selector "[data-testid=zakat-as-of] time[datetime='#{report_on.iso8601}']"
    assert_selector "[data-testid=zakat-result][data-verdict=below_nisab]"
  ensure
    browser.execute_cdp("Emulation.clearDeviceMetricsOverride") if browser&.respond_to?(:execute_cdp)
  end

  test "Add cash held elsewhere saves through Sure's Add account flow and comes back to the report" do
    visit zakat_report_path
    within("#zakat-accounts") { click_on "Add cash held elsewhere", match: :first } # the section header's button
    within "#modal" do
      click_on "Cash"
      click_on "Enter account balance"
      fill_in "Account name", with: "Cash at home"
      fill_in "account[balance]", with: "750"
      find("form [type=submit]").click
    end

    assert_current_path zakat_report_path
    within "[data-testid=zakat-new-accounts]" do
      assert_text "Cash at home"
      click_on "Add"
    end
    within "[data-testid=zakat-account-rows]" do
      assert_text "Cash at home"
    end
    assert_no_selector "[data-testid=zakat-new-accounts]", text: "Cash at home"
    assert zakat_user.family.accounts.find_by!(name: "Cash at home").manual?
  end

  test "Add asset explains the Sure account before saving and keeps the Zakat inputs separate" do
    browser = page.driver.browser
    if browser.respond_to?(:execute_cdp)
      browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: 320, height: 812, deviceScaleFactor: 1, mobile: true)
    end
    visit zakat_report_path
    assert_equal 320, page.evaluate_script("window.innerWidth") if browser.respond_to?(:execute_cdp)
    within "#zakat-assets" do
      click_on "Add asset"
    end
    within "#drawer" do
      click_on "Gold"
      assert_text "contributes to net worth"
      assert_text "account-sharing settings apply"
      assert_text "your share of the pure metal using its dated price"
      assert_no_field "My share (%)"
      choose "Kept as savings"
      assert_field "My share (%)"
      choose "Jewelry I wear"
      assert_no_field "My share (%)"
      assert_field "It's more than is customary to own"
      choose "Kept as savings"
      fill_in "Name", with: "Synthetic gold"
      fill_in "Weight in grams (without stones)", with: "40"
      select "21k", from: "Karat"
      fill_in "Sure account value in JOD (optional)", with: "2600"
      fill_in "My share (%)", with: "50"
      click_on "Add asset"
    end

    assert_selector "[data-testid=zakat-asset-row]", text: "Synthetic gold"
    account = zakat_user.family.accounts.find_by!(name: "Synthetic gold")
    assert_equal [ zakat_user.id, "JOD", BigDecimal("2600") ], [ account.owner_id, account.currency, account.balance ]
    choice = zakat_user.zakat_assessment.account_choices.find_by!(account: account)
    assert_equal [ BigDecimal("35"), BigDecimal("50") ], [ choice.pure_grams, choice.share_percent ]
  ensure
    browser.execute_cdp("Emulation.clearDeviceMetricsOverride") if browser&.respond_to?(:execute_cdp)
  end

  test "editing in either calendar preserves the draft, including during a pending switch" do
    saved_date = Date.new(2026, 11, 10)
    draft_date = Date.new(2026, 11, 9)
    assessment = zakat_report({ @cash => "all_mine" }, as_of: saved_date)
    browser = page.driver.browser
    if browser.respond_to?(:execute_cdp)
      browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: 320, height: 812, deviceScaleFactor: 1, mobile: true)
      zakat_user.update!(theme: "dark")
    end

    visit zakat_report_path
    assert_equal 320, page.evaluate_script("window.innerWidth") if browser.respond_to?(:execute_cdp)
    click_on "Change date"
    within "[data-testid=zakat-date-form]" do
      choose "Hijri"
      assert_field "Day", with: "29"
      assert page.evaluate_script(<<~JS), "the selected month must fit at the narrow viewport"
        (() => {
          const month = document.querySelector("[data-date-part=date_hijri_month]");
          const style = getComputedStyle(month);
          const canvas = document.createElement("canvas").getContext("2d");
          canvas.font = style.font;
          return canvas.measureText(month.selectedOptions[0].text).width + 36 < month.clientWidth;
        })()
      JS
      fill_in "Day", with: "28"
      assert_selector "[role=status][data-testid=zakat-date-preview]", text: "9 November 2026"
      find("input[type=radio][value=gregorian]").send_keys(:space)
      assert_field "Date", with: draft_date.iso8601
      assert_selector "input[type=radio][value=gregorian]:focus"
      assert_equal saved_date, assessment.reload.as_of_date

      page.execute_script(<<~JS)
        const fetchPreview = window.fetch;
        window.pendingPreviews = [];
        window.fetch = (...args) => String(args[0]).includes("/date_preview") ?
          new Promise((resolve) => window.pendingPreviews.push(() => resolve(fetchPreview(...args)))) :
          fetchPreview(...args);
        window.flushPreviews = () => {
          window.fetch = fetchPreview;
          window.pendingPreviews.forEach((send) => send());
        };
      JS
      date = find_field("Date")
      page.execute_script("arguments[0].value = '2026-11-08'; arguments[0].dispatchEvent(new Event('input', { bubbles: true }));", date)
      choose "Hijri"
      choose "Gregorian"
      choose "Hijri"
      assert_field "Date", with: "2026-11-08"
      click_on "Save"
      assert_selector "[data-testid=zakat-date-preview]", text: "Checking the date"
      assert_equal saved_date, assessment.reload.as_of_date
      page.execute_script("window.flushPreviews()")
      assert_field "Day", with: "27"
      assert_selector "[data-testid=zakat-date-preview]", text: "8 November 2026"
      assert_equal saved_date, assessment.reload.as_of_date

      fill_in "Day", with: ""
      choose "Gregorian"
      assert_selector "[data-testid=zakat-date-preview]", text: "That isn't a valid date"
      assert_field "Day", with: ""
      assert_no_field "Date"
      fill_in "Day", with: "28"
      assert_selector "[data-testid=zakat-date-preview]", text: "9 November 2026"
      click_on "Save"
    end
    assert_selector "[data-testid=zakat-as-of] time[datetime='#{draft_date}']"
    assert_equal draft_date, assessment.reload.as_of_date
  ensure
    browser.execute_cdp("Emulation.clearDeviceMetricsOverride") if browser&.respond_to?(:execute_cdp)
  end
end
