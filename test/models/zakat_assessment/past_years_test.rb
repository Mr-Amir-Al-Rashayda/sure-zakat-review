require "test_helper"
require Rails.root.join("test/support/zakat_test_helper").to_s

# Past Hawl years read from the records: every Hijri year completed since the
# money reached Nisab, each with what was held and its own Zakat.
class ZakatAssessment::PastYearsTest < ActiveSupport::TestCase
  include ZakatTestHelper

  # 23 Jumada al-Akhirah 1446: two Hijri years before AS_OF.
  START = ZakatAssessment::Hijri.new(1446, 6, 23).to_date

  setup do
    setup_zakat_clock
    with_test_publication(7_000, from: START - 10)
  end

  test "every Hawl year completed since Nisab was reached is read from the records, newest first" do
    cash = zakat_account("Cash JOD", opening: 9_000, opened_on: START, sync: false)
    add_entry(cash, date: HAWL_START + 30, amount: 1_000)
    run_syncs(cash)
    years = evaluate(zakat_report({ cash => "all_mine" })).past_years

    assert_equal [ AS_OF, HAWL_START ], years.map(&:end_on)
    first = years.last
    assert_equal START, first.start
    assert_equal [ BigDecimal("9000"), BigDecimal("7000"), BigDecimal("225") ], [ first.wealth, first.nisab, first.due ]
    assert_equal [ "Cash JOD" ], first.holdings.map { |holding| holding.account.name }
    assert_equal BigDecimal("200"), years.first.due # 8,000 x 2.5% for the second year
  end

  test "with incomplete records the past years stay empty rather than guessed" do
    cash = zakat_account("Cash JOD", opening: 9_000, opened_on: START)
    report = zakat_report({ cash => { share_percent: 100, ownership_effective_on: HAWL_START } }) # no share before HAWL_START

    assert_empty evaluate(report).past_years
  end
end
