# Builds Zakat report scenarios through Sure's own paths: accounts via
# Account.create_and_sync, entries via Entry, transfers via Transfer, and
# balances only by running the real SyncJob (Account::Syncer and
# Balance::Materializer). Nothing writes to the balances table directly.
module ZakatTestHelper
  include ActiveJob::TestHelper

  # All dates in these tests are on or before this day.
  TODAY = Date.new(2026, 12, 10)

  def setup_zakat_clock
    travel_to Time.zone.local(TODAY.year, TODAY.month, TODAY.day, 12)
    # Exchange-rate backfill is unrelated to native-currency cash.
    Account::MarketDataImporter.any_instance.stubs(:import_all)
  end

  def zakat_user
    users(:family_admin)
  end

  def zakat_account(name, opening:, opened_on:, subtype: "checking", currency: "JOD", owner: zakat_user, sync: true)
    account = Account.create_and_sync(
      {
        family: owner.family, owner: owner, name: name, balance: opening, currency: currency,
        accountable_type: "Depository", accountable_attributes: { subtype: subtype }
      },
      opening_balance_date: opened_on, skip_initial_sync: true
    )
    run_syncs(account) if sync
    account
  end

  # Positive amounts are outflows, negative inflows.
  def add_entry(account, date:, amount:, name: "Synthetic entry", currency: account.currency)
    account.entries.create!(date: date, amount: amount, currency: currency, name: name, entryable: Transaction.new)
  end

  # The clock moves a second first, so syncs keep a clear order by
  # created_at under the frozen test clock.
  def run_syncs(*accounts)
    travel 1.second
    perform_enqueued_jobs(only: SyncJob) do
      accounts.each(&:sync_later)
    end
  end

  def confirmed_transfer(from:, to:, amount:, out_on:, in_on:)
    outflow = add_entry(from, date: out_on, amount: amount, name: "Transfer out")
    inflow = add_entry(to, date: in_on, amount: -amount, name: "Transfer in")
    Transfer.create!(inflow_transaction: inflow.transaction, outflow_transaction: outflow.transaction, status: "confirmed")
  end

  # Replaces the user's saved inputs, as there is one set per user.
  def zakat_assessment_for(accounts, user: zakat_user, as_of: Date.new(2026, 12, 4), **overrides)
    ZakatAssessment.where(user: user).delete_all
    assessment = ZakatAssessment.new({
      user: user,
      as_of_date: as_of,
      account_ids: accounts.map(&:id),
      ownership_status: "confirmed",
      coverage_status: "complete",
      restricted_funds_status: "none",
      interest_status: "none",
      nisab_kind: "published",
      nisab_amount: 7_000,
      nisab_source_title: "Synthetic test Nisab",
      nisab_applicability_confirmed: true,
      debt_status: "none",
      hawl_start_date: Date.new(2025, 12, 15),
      hawl_due_date: as_of,
      hawl_start_status: "confirmed",
      hawl_depletion_status: "not_depleted"
    }.merge(overrides))
    assessment.valid?
    assessment.attest!(hawl_start_balance: ZakatAssessment::CashReader.new(assessment).pool_balance_on(assessment.hawl_start_date)) if assessment.hawl_start_date
    assessment.save!
    assessment
  end
end
