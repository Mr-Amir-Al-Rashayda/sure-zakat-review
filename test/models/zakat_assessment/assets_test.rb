require "test_helper"
require Rails.root.join("test/support/zakat_test_helper").to_s

# Assets added from the report's picker: gold and silver by weight, purity
# and purpose against their rulings and thresholds, livestock by purpose, and
# each one an account in Sure.
class ZakatAssessment::AssetsTest < ActiveSupport::TestCase
  include ZakatTestHelper

  GOLD_PER_GRAM = BigDecimal("7000") / 85

  setup do
    setup_zakat_clock
    seed_gold_for_nisab(7_000)
    @cash = zakat_account("Cash JOD", opening: 9_000)
    @report = zakat_report({ @cash => "all_mine" })
  end

  def add(kind, **attributes)
    asset = ZakatAssessment::NewAsset.new({ kind: kind, name: "#{kind} asset", valued_on: AS_OF, share_percent: 100 }.merge(attributes))
    asset.assessment = @report
    asset.user = zakat_user
    travel 1.second
    perform_enqueued_jobs(only: SyncJob) do
      assert asset.save, asset.errors.full_messages.to_sentence
    end
    asset.account
  end

  def line_for(evaluation, account)
    evaluation.asset_lines.find { |line| line.account == account }
  end

  test "gold kept as savings counts its pure grams at the day's gold price; customary jewelry does not" do
    saved = add("gold", purpose: "saving", metal_grams: 120, metal_purity: "0.875")
    worn = add("gold", purpose: "jewelry", metal_grams: 60, metal_purity: "0.75")
    evaluation = evaluate(@report)

    assert_equal [ "OtherAsset", zakat_user ], [ saved.accountable_type, saved.owner ]
    assert_in_delta (105 * GOLD_PER_GRAM).to_f, line_for(evaluation, saved).contribution_jod.to_f, 0.001
    assert line_for(evaluation, worn).excluded?
    refute line_for(evaluation, worn).needs_review?
    assert_in_delta (9_000 + 105 * GOLD_PER_GRAM).to_f, evaluation.result.base.to_f, 0.001
  end

  test "jewelry beyond what is customary needs review and adds nothing" do
    much = add("gold", purpose: "jewelry", metal_grams: 900, metal_purity: "0.875", beyond_custom: true)
    evaluation = evaluate(@report)

    assert line_for(evaluation, much).needs_review?
    assert_includes evaluation.result.conditions, :jewelry_needs_review
    assert_equal BigDecimal("9000"), evaluation.result.base
  end

  test "silver is valued at the user's dated price and checked against its own 595 g Nisab on both sides of it" do
    @report = zakat_report({ @cash => { share_percent: 1 } }) # 90 JOD of cash, far below the gold-based Nisab
    silver = add("silver", purpose: "saving", metal_grams: 600, metal_purity: "0.999", metal_price_per_gram: "0.6", metal_price_on: AS_OF)
    evaluation = evaluate(@report)

    assert_in_delta 599.4 * 0.6, line_for(evaluation, silver).contribution_jod.to_f, 0.0001
    assert_includes evaluation.result.conditions, :silver_own_nisab
    assert_includes evaluation.result.conditions, :metal_price_entered

    @report.reload.choice_for(silver).update!(metal_grams: 595) # 594.405 g pure: just under
    refute_includes evaluate(@report).result.conditions, :silver_own_nisab
    @report.reload.choice_for(silver).update!(metal_grams: 596, metal_purity: 1) # 596 g pure: over
    assert_includes evaluate(@report).result.conditions, :silver_own_nisab
  end

  test "a grazing herd needs review and adds nothing; a herd held for sale counts once, at its value" do
    grazing = add("sheep_goats", purpose: "grazing", head_count: 45, value: 9_000, currency: "JOD")
    for_sale = add("cattle", purpose: "trade", head_count: 4, value: 6_000, currency: "JOD")
    evaluation = evaluate(@report)

    assert line_for(evaluation, grazing).needs_review?
    assert_includes evaluation.result.conditions, :livestock_needs_review
    assert_equal BigDecimal("6000"), line_for(evaluation, for_sale).contribution_jod
    assert_equal BigDecimal("15000"), evaluation.result.base
  end

  test "each kind takes only its own purposes and the facts it needs" do
    build = ->(attributes) do
      ZakatAssessment::NewAsset.new({ name: "Asset", valued_on: AS_OF }.merge(attributes)).tap do |asset|
        asset.assessment = @report
        asset.user = zakat_user
      end
    end

    ring = build.(kind: "gold", purpose: "rental", metal_grams: 5, metal_purity: "0.875")
    refute ring.valid?
    assert_includes ring.errors.attribute_names, :purpose

    silver = build.(kind: "silver", purpose: "saving", metal_grams: 100, metal_purity: "0.925")
    refute silver.valid?
    assert silver.errors.of_kind?(:metal_price_per_gram, :blank)

    camels = build.(kind: "camels", purpose: "grazing", value: 10)
    refute camels.valid?
    assert_includes camels.errors.attribute_names, :head_count

    later = build.(kind: "land", purpose: "saving", value: 1_000, valued_on: AS_OF + 1)
    refute later.valid?
    assert later.errors.of_kind?(:valued_on, :after_report)
  end
end
