require "test_helper"
require Rails.root.join("test/support/zakat_test_helper").to_s

# The synthetic Zakat demo family with its seeded report: the report itself
# is left with only the debts to confirm, and Review past years has a case of
# each kind from January 2023 on.
class Demo::ZakatGeneratorTest < ActiveSupport::TestCase
  include ZakatTestHelper

  setup do
    setup_zakat_clock
    from = Demo::ZakatGenerator::SAVINGS_OPENED - 10
    { "XAU" => gold_per_ounce_for(4_000), "USD" => "0.709", "ILS" => "0.21335" }.each do |base, rate|
      seed_series(base, rate: rate, from: from, to: TODAY)
      seed_quote(base, on: Demo::ZakatGenerator::REPORT_DATE, rate: rate)
    end
  end

  test "the seeded report keeps its walkthrough and has paid, partly paid, unpaid, below-Nisab and open years" do
    travel 1.second
    perform_enqueued_jobs(only: SyncJob) { Demo::ZakatGenerator.new.generate!(with_report: true) }
    assessment = User.find_by!(email: Demo::ZakatGenerator::EMAIL).zakat_assessment
    evaluation = assessment.evaluation(today: TODAY)

    # The walkthrough is unchanged: the old account is empty on the report date
    # and the current Hawl still starts when the 2025 accounts reach Nisab.
    assert_equal [ :debts_unconfirmed ], evaluation.reasons.map(&:key)
    assert_equal [ Date.new(2025, 11, 20), :reached ], [ evaluation.hawl_info.start, evaluation.hawl_info.start_kind ]

    years = evaluation.past_years
    assert_equal [ Date.new(2026, 11, 10), Date.new(2024, 12, 24), Date.new(2024, 1, 4) ], years.map(&:end_on)
    assert years.all? { |year| year.status == :estimated }
    assert_equal [ BigDecimal("190"), BigDecimal("220") ], years.last(2).reverse.map(&:due)
    assert_includes years.last.reasons, :opening_unknown # the records start on its first day

    paid = assessment.payments.group(:hawl_end_on).sum(:amount)
    assert_equal({ Date.new(2024, 1, 4) => BigDecimal("190"), Date.new(2024, 12, 24) => BigDecimal("100") }, paid) # in full, in part; 2026 unpaid

    estimates = assessment.past_year_estimates.order(:hawl_end_on)
    assert_equal [ :needs_review, :below_nisab ], estimates.map(&:status)
    assert_equal [ nil, BigDecimal("0") ], estimates.map(&:due)
  end
end
