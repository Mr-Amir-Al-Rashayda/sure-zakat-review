# Years of everyday household finances, January 2020 to today, added to the
# Zakat demo family so Sure's own pages (net worth, cash flow, spending,
# budgets, recurring, the account charts) have a real history to show.
# Every name and figure is synthetic; none is a person's financial record.
#
# The accounts belong to the demo partner and are shared with the demo user
# with full control and included in their finances: they appear in the
# user's dashboards, but the user's Zakat report never reads them (sharing is
# not ownership), so the Zakat walkthrough in docs/zakat/demo-runbook.md
# keeps its figures. Everything is in USD, the family currency, so no past
# exchange rate is needed.
#
# A month brings the partner's salary (and some freelance work and a
# year-end bonus), bills, groceries, fuel, health, charity and school fees
# from the checking account; dining, shopping, subscriptions and trips on
# the credit card, paid in full the next month; a savings sweep; a monthly
# contribution to an investment portfolio valued at month end; and, from
# 2022, a car loan repaid on its schedule. Eid spending, a yearly Zakat
# payment in Ramadan, school terms, a few large purchases and the 2020
# lockdown shape the years.
#
# Deterministic (fixed seed) and idempotent: a second run adds nothing.
class Demo::ZakatHistoryGenerator
  START = Date.new(2020, 1, 1)
  SEED = 2020
  CURRENCY = "USD".freeze

  SALARY = { 2020 => 3_800, 2021 => 3_950, 2022 => 4_150, 2023 => 4_350, 2024 => 4_550, 2025 => 4_750, 2026 => 4_950 }.freeze
  PRICES = { 2020 => 1.0, 2021 => 1.03, 2022 => 1.10, 2023 => 1.16, 2024 => 1.20, 2025 => 1.23, 2026 => 1.26 }.freeze
  # Yearly market return of the portfolio, spread over the months with noise.
  RETURNS = { 2020 => 0.14, 2021 => 0.18, 2022 => -0.15, 2023 => 0.17, 2024 => 0.15, 2025 => 0.10, 2026 => 0.07 }.freeze
  # Eid al-Fitr and Eid al-Adha (approximate civil dates).
  EIDS = {
    2020 => [ Date.new(2020, 5, 24), Date.new(2020, 7, 31) ], 2021 => [ Date.new(2021, 5, 13), Date.new(2021, 7, 20) ],
    2022 => [ Date.new(2022, 5, 2), Date.new(2022, 7, 9) ], 2023 => [ Date.new(2023, 4, 21), Date.new(2023, 6, 28) ],
    2024 => [ Date.new(2024, 4, 10), Date.new(2024, 6, 16) ], 2025 => [ Date.new(2025, 3, 30), Date.new(2025, 6, 6) ],
    2026 => [ Date.new(2026, 3, 20), Date.new(2026, 5, 27) ]
  }.freeze
  # One-off purchases: [date, account, amount, name, category, merchant].
  LARGE = [
    [ Date.new(2021, 3, 14), :card, 1_100, "Laptop", :electronics, "Electronics store" ],
    [ Date.new(2021, 8, 3), :card, 1_250, "Flights for the summer trip", :travel, "Airline" ],
    [ Date.new(2021, 8, 9), :card, 640, "Hotel", :travel, "Hotel" ],
    [ Date.new(2022, 8, 15), :checking, 4_200, "Kitchen renovation", :home, "Home contractor" ],
    [ Date.new(2023, 7, 5), :card, 1_680, "Flights for the summer trip", :travel, "Airline" ],
    [ Date.new(2023, 7, 11), :card, 940, "Hotel", :travel, "Hotel" ],
    [ Date.new(2023, 10, 21), :card, 850, "Phone", :electronics, "Electronics store" ],
    [ Date.new(2024, 5, 18), :checking, 1_300, "House painting", :home, "Home contractor" ],
    [ Date.new(2024, 11, 29), :card, 600, "Television", :electronics, "Electronics store" ],
    [ Date.new(2025, 8, 2), :card, 1_950, "Flights for the summer trip", :travel, "Airline" ],
    [ Date.new(2025, 8, 8), :card, 1_150, "Hotel", :travel, "Hotel" ],
    [ Date.new(2026, 1, 12), :checking, 2_400, "New furniture", :home, "Furniture store" ]
  ].freeze
  # The walkthrough's home and car were owned long before November 2025:
  # their value in JOD each 1 January from 2020, reaching the walkthrough's
  # own figures on its opening date. Both are for personal use, so no Zakat
  # figure changes.
  ASSET_HISTORY = {
    "Home" => [ 76_000, 77_500, 79_000, 81_000, 82_500, 84_000 ],
    "Family car" => [ 13_500, 12_700, 11_900, 11_000, 10_200, 9_600 ]
  }.freeze

  attr_reader :family, :user, :partner, :today

  def initialize(family:, user:, partner:, today: Date.current)
    @family = family
    @user = user
    @partner = partner
    @today = today
    @random = Random.new(SEED)
    @merchants = {}
  end

  # The accounts it created, found or changed, so the caller can sync them.
  def generate!
    backdated = ActiveRecord::Base.transaction { backdate_home_and_car }
    existing = family.accounts.find_by(name: "Household checking", owner: partner)
    return household_accounts + backdated if existing&.entries&.where(entryable_type: "Transaction")&.exists?

    ActiveRecord::Base.transaction do
      build_categories
      build_accounts
      months.each { |month| generate_month(month) }
      build_budgets
    end
    household_accounts + backdated
  end

  private
    attr_reader :random, :checking, :savings, :card, :portfolio, :car_loan

    # Moves the home's and car's opening value to January 2020 and records a
    # valuation each January, keeping the walkthrough's value on its own
    # opening date. Only once: an account already opened by START is left.
    def backdate_home_and_car
      ASSET_HISTORY.filter_map do |name, values|
        account = family.accounts.find_by(name: name, owner: user)
        next unless account

        opening = Account::OpeningBalanceManager.new(account)
        next unless opening.opening_date > START

        walkthrough_date = opening.opening_date
        walkthrough_value = opening.opening_balance
        result = opening.set_opening_balance(balance: values.first, date: START)
        raise result.error if result.error

        values.drop(1).each_with_index { |value, index| revalue(account, value, Date.new(START.year + index + 1, 1, 1)) }
        revalue(account, walkthrough_value, walkthrough_date)
        account
      end
    end

    def revalue(account, value, date)
      result = Account::ReconciliationManager.new(account.reload).reconcile_balance(balance: value, date: date)
      raise "Could not value #{account.name} on #{date}" unless result.success?
    end

    def household_accounts
      %w[Household\ checking Household\ savings Household\ Mastercard Investment\ portfolio Car\ loan].filter_map do |name|
        family.accounts.find_by(name: name, owner: partner)
      end
    end

    def months
      first = START.beginning_of_month
      last = today.beginning_of_month
      (0..((last.year - first.year) * 12 + last.month - first.month)).map { |offset| first >> offset }
    end

    # --- Setup --------------------------------------------------------------

    def build_categories
      I18n.with_locale(:en) { family.categories.bootstrap! }
      named = ->(key) { family.categories.find_by!(name: I18n.t("models.category.defaults.#{key}", locale: :en)) }
      income = named.(:income)
      gifts = named.(:gifts_and_donations)
      @categories = {
        salary: sub("Salary", income, "#16a34a", "briefcase"),
        freelance: sub("Freelance", income, "#15803d", "laptop"),
        groceries: named.(:groceries),
        dining: named.(:food_and_drink),
        shopping: named.(:shopping),
        electronics: named.(:shopping),
        transport: named.(:transportation),
        travel: named.(:travel),
        health: named.(:healthcare),
        care: named.(:personal_care),
        home: named.(:home_improvement),
        utilities: named.(:utilities),
        subscriptions: named.(:subscriptions),
        insurance: named.(:insurance),
        fitness: named.(:sports_and_fitness),
        charity: gifts,
        zakat: sub("Zakat", gifts, "#0891b2", "hand-heart"),
        loan: named.(:loan_payments),
        fun: named.(:entertainment),
        investing: family.investment_contributions_category,
        education: top("Education", "#9333ea", "graduation-cap")
      }

      # The Zakat walkthrough's own few transactions, filed like the rest
      # (categories never change a Zakat figure).
      { "Car repair" => :transport, "Pharmacy" => :health, "Year-end bonus" => :salary }.each do |name, key|
        Transaction.joins(:entry)
          .where(category_id: nil, entries: { name: name, account_id: family.accounts.where(owner: user).select(:id) })
          .update_all(category_id: @categories.fetch(key).id)
      end
    end

    def top(name, color, icon)
      family.categories.find_or_create_by!(name: name) do |category|
        category.color = color
        category.lucide_icon = icon
      end
    end

    def sub(name, parent, color, icon)
      family.categories.find_or_create_by!(name: name) do |category|
        category.parent = parent
        category.color = color
        category.lucide_icon = icon
      end
    end

    def build_accounts
      @checking = household_account("Household checking", "Depository", 6_000, subtype: "checking")
      @savings = household_account("Household savings", "Depository", 10_000, subtype: "savings")
      @card = household_account("Household Mastercard", "CreditCard", 0,
                                subtype: "credit_card", statement_close_day: 1, due_day: 22)
      @portfolio = household_account("Investment portfolio", "Investment", 8_000, subtype: "brokerage")
      loan_start = Date.new(2022, 4, 1)
      @car_loan = household_account("Car loan", "Loan", 16_000, opening: loan_start,
                                    subtype: "auto", rate_type: "fixed", interest_rate: 7.5, term_months: 48,
                                    start_date: loan_start, initial_balance: 16_000)
      @balances = { checking => BigDecimal("6000"), savings => BigDecimal("10000") }
      @portfolio_value = BigDecimal("8000")
      @card_charges = Hash.new(BigDecimal("0"))
      @loan_payments = car_loan.loan.reload.amortization_schedule.payments.index_by { |payment| payment.date.beginning_of_month }
    end

    def household_account(name, type, balance, opening: START, **accountable)
      account = family.accounts.find_by(name: name, owner: partner) ||
        Account.create_and_sync(
          { family: family, owner: partner, name: name, balance: balance, currency: CURRENCY,
            accountable_type: type, accountable_attributes: accountable },
          opening_balance_date: opening, skip_initial_sync: true
        )
      account.account_shares.find_or_initialize_by(user: user).update!(permission: "full_control", include_in_finances: true)
      account
    end

    # --- One month ----------------------------------------------------------

    def generate_month(month)
      year = month.year
      events = []
      add = ->(day, order = 1, &block) { events << [ clamp(month, day), order, block ] }

      income(month, add)
      bills(month, add)
      daily_spending(month, add)
      card_spending(month, add)
      seasonal(month, add)
      LARGE.each do |date, where, amount, name, category, merchant|
        next unless date.beginning_of_month == month

        account = where == :card ? card : checking
        add.(date.day) { spend(account, date, amount, name, category, merchant) }
      end

      # Settle what the card charged last month, repay the car loan and
      # invest, then sweep what is left over into savings.
      add.(22, 2) { pay_card(month) }
      if (payment = @loan_payments[month])
        add.(payment.date.day, 2) { |date| repay_loan(payment, date) }
      end
      add.(27, 2) { invest(month, year >= 2022 ? 400 : 300) }
      add.(28, 3) { sweep(month) }
      add.(month.end_of_month.day, 4) { value_portfolio(month) }

      events.select { |date, _, _| date <= today }.sort_by { |date, order, _| [ date, order ] }.each do |date, _, block|
        block.call(date)
      end
    end

    def income(month, add)
      salary = SALARY.fetch(month.year)
      add.(25, 0) { |date| receive(checking, date, salary, "Monthly salary", :salary, "Employer payroll") }
      if month.month.even? && random.rand < 0.7
        add.(random.rand(5..20), 0) { |date| receive(checking, date, round(random.rand(300..1_200)), "Freelance design project", :freelance, "Freelance client") }
      end
      if month.month == 12
        bonus = month.year == 2020 ? salary / 2 : salary
        add.(20, 0) { |date| receive(checking, date, bonus, "Year-end bonus", :salary, "Employer payroll") }
      end
    end

    def bills(month, add)
      price = PRICES.fetch(month.year)
      season = [ 12, 1, 2 ].include?(month.month) ? 60 : ([ 7, 8 ].include?(month.month) ? 40 : 0)
      add.(5) { |date| spend(checking, date, round((70 + season + random.rand(0..25)) * price), "Electricity bill", :utilities, "Electricity company") }
      add.(8) { |date| spend(checking, date, round(random.rand(20..35) * price), "Water bill", :utilities, "Water utility") }
      add.(12) { |date| spend(checking, date, month.year >= 2024 ? 55 : 45, "Internet and mobile", :subscriptions, "Internet and mobile provider") }
      add.(3) { |date| spend(checking, date, round(random.rand(20..50)), "Sadaqah", :charity, "Charity") }
      add.(2) { |date| spend(checking, date, round(300 + 15 * (month.year - 2020)), "Support for parents", :charity, "Family") }
      if [ 2, 9 ].include?(month.month)
        fee = round(750 * (1.05**(month.year - 2020)))
        add.(1) { |date| spend(checking, date, fee, "School fees", :education, "School") }
      end
      if month.year >= 2022 && month.month == 3
        add.(10) { |date| spend(checking, date, round(420 * price), "Car insurance", :insurance, "Insurance company") }
      end
    end

    def daily_spending(month, add)
      price = PRICES.fetch(month.year)
      random.rand(5..6).times do
        merchant = pick([ "Neighbourhood supermarket", "Weekly vegetable market", "Butcher", "Bakery" ])
        add.(random.rand(1..28)) { |date| spend(checking, date, round(random.rand(55..150) * price), merchant, :groceries, merchant) }
      end
      fuel_price = month.year == 2022 ? price * 1.3 : price
      random.rand(2..4).times do
        add.(random.rand(1..28)) { |date| spend(checking, date, round(random.rand(30..55) * fuel_price), "Fuel", :transport, "Fuel station") }
      end
      add.(random.rand(1..28)) { |date| spend(checking, date, round(random.rand(15..60) * price), "Pharmacy", :health, "Pharmacy") }
      if month.month.odd?
        add.(random.rand(1..28)) { |date| spend(checking, date, round(random.rand(40..90) * price), "Doctor visit", :health, "Family clinic") }
      end
      if month.year >= 2022 && (month.month % 4).zero?
        add.(random.rand(1..28)) { |date| spend(checking, date, round(random.rand(90..180) * price), "Car service", :transport, "Car service centre") }
      end
    end

    def card_spending(month, add)
      price = PRICES.fetch(month.year)
      lockdown = month.year == 2020 && (4..6).cover?(month.month)
      (lockdown ? random.rand(1..2) : random.rand(4..8)).times do
        merchant = pick([ "Family restaurant", "Shawarma place", "Coffee shop", "Pizza place", "Sweets shop" ])
        add.(random.rand(1..28)) { |date| spend(card, date, round(random.rand(10..70) * price), merchant, :dining, merchant) }
      end
      random.rand(1..3).times do
        merchant = pick([ "Clothing store", "Online marketplace", "Home goods store" ])
        add.(random.rand(1..28)) { |date| spend(card, date, round(random.rand(20..150) * price), merchant, :shopping, merchant) }
      end
      add.(2) { |date| spend(card, date, month.year >= 2023 ? BigDecimal("15.49") : BigDecimal("9.99"), "Streaming service", :subscriptions, "Streaming service") }
      add.(random.rand(10..20)) { |date| spend(card, date, round(random.rand(10..20) * price), "Barber", :care, "Barber") }
      add.(1) { |date| spend(card, date, 30, "Gym membership", :fitness, "Gym") } if month.year >= 2023
      add.(random.rand(5..25)) { |date| spend(card, date, round(random.rand(60..120) * price), "Kids activities", :fun, "Kids club") }
      if month.month == 8
        add.(random.rand(15..28)) { |date| spend(card, date, round(random.rand(250..400) * price), "Back-to-school clothes and supplies", :shopping, "Clothing store") }
      end
    end

    def seasonal(month, add)
      fitr, adha = EIDS.fetch(month.year)
      if fitr.beginning_of_month == month
        add.(fitr.day - 7) { |date| pay_zakat(date) }
        add.(fitr.day - 3) { |date| spend(card, date, round(random.rand(150..300)), "Eid clothes", :shopping, "Clothing store") }
        add.(fitr.day) { |date| spend(checking, date, round(random.rand(200..400)), "Eid gifts", :charity, "Family") }
      end
      if adha.beginning_of_month == month
        add.(adha.day) { |date| spend(checking, date, round(random.rand(380..450)), "Udhiyah (sacrifice)", :charity, "Livestock farm") }
      end
    end

    # --- Movements ----------------------------------------------------------

    # Positive amounts are outflows (or charges on a card), negative are
    # inflows, as everywhere in Sure.
    def spend(account, date, amount, name, category, merchant)
      amount = BigDecimal(amount.to_s)
      top_up(date, amount) if account == checking
      entry(account, date, amount, name, category, merchant)
      @card_charges[date.beginning_of_month] += amount if account == card
      @balances[account] -= amount if @balances.key?(account)
    end

    def receive(account, date, amount, name, category, merchant)
      amount = BigDecimal(amount.to_s)
      entry(account, date, -amount, name, category, merchant)
      @balances[account] += amount
    end

    def entry(account, date, amount, name, category, merchant)
      account.entries.create!(
        date: date, amount: amount, currency: CURRENCY, name: name,
        entryable: Transaction.new(category: @categories.fetch(category), merchant: merchant_named(merchant))
      )
    end

    # Each leg carries the kind Sure gives a transfer to that account, so cash
    # flow and budgets read it as Sure's own transfers are read.
    def transfer(from, to, date, amount, name, category: nil)
      amount = BigDecimal(amount.to_s)
      outflow = from.entries.create!(date: date, amount: amount, currency: CURRENCY, name: name,
                                     entryable: Transaction.new(kind: Transfer.kind_for_account(to, from_account: from),
                                                                category: category && @categories.fetch(category)))
      inflow = to.entries.create!(date: date, amount: -amount, currency: CURRENCY, name: name,
                                  entryable: Transaction.new(kind: "funds_movement"))
      Transfer.create!(inflow_transaction: inflow.entryable, outflow_transaction: outflow.entryable, status: "confirmed")
      @balances[from] -= amount if @balances.key?(from)
      @balances[to] += amount if @balances.key?(to)
    end

    # Checking never goes below a small cushion: savings covers a large bill.
    def top_up(date, amount)
      short = amount + 300 - @balances[checking]
      return unless short.positive?

      transfer(savings, checking, date, (short / 500).ceil * 500, "Transfer from savings")
    end

    def pay_card(month)
      owed = @card_charges[month.prev_month]
      date = clamp(month, 22)
      return unless owed.positive?

      top_up(date, owed)
      transfer(checking, card, date, owed, "Mastercard payment")
    end

    def repay_loan(payment, date)
      top_up(date, payment.principal.amount + payment.interest.amount)
      transfer(checking, car_loan, date, payment.principal.amount, "Car loan payment", category: :loan)
      spend(checking, date, payment.interest.amount, "Car loan interest", :loan, "Car finance company")
    end

    def invest(month, amount)
      date = clamp(month, 27)
      top_up(date, amount)
      transfer(checking, portfolio, date, amount, "Monthly investment", category: :investing)
      @portfolio_value += amount
    end

    def sweep(month)
      extra = @balances[checking] - 5_000
      return unless extra >= 1_000

      transfer(checking, savings, clamp(month, 28), (extra / 100).floor * 100, "Transfer to savings")
    end

    # Zakat paid in Ramadan: 2.5% of the household's cash and savings.
    def pay_zakat(date)
      base = @balances[checking] + @balances[savings]
      spend(checking, date, (base * BigDecimal("0.025")).round, "Zakat al-Mal", :zakat, "Zakat committee")
    end

    # Month-end market value: that month's share of the year's return, with
    # some noise (and the March 2020 fall).
    def value_portfolio(month)
      monthly = RETURNS.fetch(month.year) / 12 + random.rand(-0.025..0.025)
      monthly = -0.16 if month == Date.new(2020, 3, 1)
      @portfolio_value = (@portfolio_value * (1 + monthly)).round(2)
      portfolio.entries.create!(
        date: [ month.end_of_month, today ].min, amount: @portfolio_value, currency: CURRENCY,
        name: Valuation.build_reconciliation_name(portfolio.accountable_type),
        entryable: Valuation.new(kind: "reconciliation")
      )
    end

    # --- Budgets ------------------------------------------------------------

    # This month and the five before it, each from the three months before.
    def build_budgets
      current = today.beginning_of_month
      (0..5).each do |back|
        month = current << back
        budget = Budget.find_or_bootstrap(family, start_date: month, user: user)
        next unless budget
        # A budget opened while the family was in another currency is moved
        # to the family currency these figures are in.
        budget.update!(currency: family.currency) if budget.currency != family.currency
        budget.budget_categories.update_all(budgeted_spending: 0, currency: family.currency)

        spent = Entry.joins("INNER JOIN transactions ON transactions.id = entries.entryable_id")
                     .where(entryable_type: "Transaction", account_id: household_accounts.map(&:id),
                            date: (month << 3)...month)
                     .where(transactions: { kind: "standard" })
                     .where("entries.amount > 0")
                     .group("transactions.category_id").sum("entries.amount")
        spent.each do |category_id, total|
          line = budget.budget_categories.find_by(category_id: category_id)
          line&.update!(budgeted_spending: ((total / 3 / 25).round * 25))
        end
        budget.update!(budgeted_spending: budget.budget_categories.sum(:budgeted_spending),
                       expected_income: SALARY.fetch(month.year))
      end
    end

    # --- Helpers ------------------------------------------------------------

    def merchant_named(name)
      @merchants[name] ||= FamilyMerchant.find_or_create_with_name(family, name).first
    end

    def clamp(month, day)
      Date.new(month.year, month.month, day.clamp(1, month.end_of_month.day))
    end

    def round(value)
      BigDecimal(value.to_s).round(2)
    end

    def pick(options)
      options[random.rand(options.size)]
    end
end
