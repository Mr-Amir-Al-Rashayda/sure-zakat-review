require "test_helper"

# The household history for the Zakat demo family, over a short window so it
# stays quick: the partner's accounts shared into the user's finances, never
# into the user's Zakat report, with Sure's transfer kinds and categories.
class Demo::ZakatHistoryGeneratorTest < ActiveSupport::TestCase
  setup do
    Account::MarketDataImporter.any_instance.stubs(:import_all)
    @base = Demo::ZakatGenerator.new
    @base.generate!
  end

  def generate(today: Date.new(2020, 4, 30))
    Demo::ZakatHistoryGenerator.new(family: @base.family, user: @base.user, partner: @base.partner, today: today).generate!
  end

  test "adds the partner's household accounts to the user's finances, never to their Zakat report" do
    accounts = generate.select { |account| account.owner == @base.partner }
    user = @base.user

    assert_equal [ "Car loan", "Household Mastercard", "Household checking", "Household savings", "Investment portfolio" ], accounts.map(&:name).sort
    assert accounts.all? { |account| user.finance_accounts.include?(account) }
    assert_empty ZakatAssessment.eligible_accounts_for(user).where(id: accounts.map(&:id))
  end

  test "money moves between the accounts as Sure's own transfers, and everything spent has a category" do
    accounts = generate.index_by(&:name)
    checking = accounts.fetch("Household checking")

    outflows = Transaction.joins(:entry).where(entries: { account_id: checking.id }).where("entries.amount > 0")
    assert_includes outflows.distinct.pluck(:kind), "investment_contribution"
    assert_includes outflows.distinct.pluck(:kind), "cc_payment"
    assert_equal 0, outflows.where(kind: %w[standard investment_contribution], category_id: nil).count
    assert Entry.where(account_id: checking.id).maximum(:date) <= Date.new(2020, 4, 30)
  end

  test "the home and car are valued from January 2020 and keep the walkthrough's values from its opening date" do
    generate
    home = @base.family.accounts.find_by!(name: "Home", owner: @base.user)
    car = @base.family.accounts.find_by!(name: "Family car", owner: @base.user)

    assert_equal Demo::ZakatHistoryGenerator::START, Account::OpeningBalanceManager.new(home).opening_date
    assert_equal BigDecimal("76000"), Account::OpeningBalanceManager.new(home).opening_balance
    assert_equal BigDecimal("85000"), home.entries.valuations.find_by!(date: Demo::ZakatGenerator::OPENING_DATE).amount
    assert_equal BigDecimal("9000"), car.entries.valuations.find_by!(date: Demo::ZakatGenerator::OPENING_DATE).amount
    assert_equal 7, car.entries.valuations.count
  end

  test "a second run adds nothing" do
    accounts = generate
    count = Entry.where(account_id: accounts.map(&:id)).count

    generate
    assert_equal count, Entry.where(account_id: accounts.map(&:id)).count
  end
end
