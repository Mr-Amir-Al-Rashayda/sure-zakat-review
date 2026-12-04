# Synthetic data for demonstrating the Zakat report (docs/zakat/demo-runbook.md).
#
# Adds two manual JOD accounts owned by the demo user, with a year of cash
# that starts above a 7,000 JOD synthetic Nisab, dips below it mid-year
# (some cash always remains), and ends at 10,000 JOD on the Hawl due date.
# Everything goes through Sure's normal paths (Account.create_and_sync,
# entries, Transfer::Creator), and the worker builds the balances. Every
# figure is synthetic; none is a person's financial record.
class Demo::ZakatGenerator
  CURRENT_NAME = "Zakat demo · Current (JOD)".freeze
  SAVINGS_NAME = "Zakat demo · Savings (JOD)".freeze

  OPENING_DATE = Date.new(2025, 12, 1)
  HAWL_START = Date.new(2025, 12, 15)
  # The Gregorian date the demo's lunar year completes, as a user would read
  # it from a Hijri calendar. Synthetic.
  HAWL_DUE = Date.new(2026, 12, 4)

  attr_reader :user

  def initialize(user)
    @user = user
  end

  # Idempotent: an existing demo account is left as it is.
  def generate!(with_report: false)
    current = find_or_create_account(CURRENT_NAME, subtype: "checking", opening: 8_000)
    savings = find_or_create_account(SAVINGS_NAME, subtype: "savings", opening: 0)

    if current.entries.where(entryable_type: "Transaction").none?
      add_transaction(current, Date.new(2026, 5, 10), 1_500, "Car repair")        # pool 6,500: below Nisab, cash remains
      add_transaction(current, Date.new(2026, 9, 1), -2_000, "Salary")            # pool 8,500
      Transfer::Creator.new(
        family: user.family, source_account_id: current.id, destination_account_id: savings.id,
        date: Date.new(2026, 11, 20), amount: 1_000
      ).create                                                                     # pool unchanged
      add_transaction(current, Date.new(2026, 12, 1), -1_500, "Freelance payment") # pool 10,000
      current.sync_later
      savings.sync_later
    end

    create_report(current, savings) if with_report && user.zakat_assessment.nil?

    [ current, savings ]
  end

  private
    def find_or_create_account(name, subtype:, opening:)
      user.family.accounts.find_by(name: name, owner: user) ||
        Account.create_and_sync(
          {
            family: user.family,
            owner: user,
            name: name,
            balance: opening,
            currency: "JOD",
            accountable_type: "Depository",
            accountable_attributes: { subtype: subtype }
          },
          opening_balance_date: OPENING_DATE
        )
    end

    # Positive amounts are outflows, negative are inflows (Sure's convention).
    def add_transaction(account, date, amount, name)
      account.entries.create!(
        date: date, amount: amount, currency: "JOD", name: name,
        entryable: Transaction.new
      )
    end

    def create_report(current, savings)
      assessment = user.build_zakat_assessment(
        as_of_date: HAWL_DUE,
        account_ids: [ current.id, savings.id ],
        ownership_status: "confirmed",
        coverage_status: "complete",
        restricted_funds_status: "none",
        interest_status: "none",
        nisab_kind: "published",
        nisab_amount: 7_000,
        nisab_source_title: "Synthetic demo value, modelled on the 23 Feb 2026 Palestinian announcement",
        nisab_source_date: Date.new(2026, 2, 23),
        nisab_applicability_confirmed: true,
        debt_status: "none",
        hawl_start_date: HAWL_START,
        hawl_due_date: HAWL_DUE,
        hawl_start_status: "confirmed",
        hawl_depletion_status: "not_depleted"
      )
      assessment.attest!(hawl_start_balance: ZakatAssessment::CashReader.new(assessment).pool_balance_on(HAWL_START))
      assessment.save!
    end
end
