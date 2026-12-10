namespace :demo_data do
  desc "Create the synthetic Zakat demo family (zakat@example.com); WITH_REPORT=1 also answers the report's questions"
  task zakat: :environment do
    accounts = Demo::ZakatGenerator.new.generate!(with_report: ENV["WITH_REPORT"] == "1")
    puts "Zakat demo family ready: sign in as #{Demo::ZakatGenerator::EMAIL} / #{Demo::ZakatGenerator::PASSWORD} (synthetic)."
    puts "Accounts: #{accounts.map { |account| "#{account.name} (#{account.currency})" }.join(', ')}"
    puts "Balances are built by the worker; open /reports/zakat once the syncs finish."
  end

  desc "Add 2020-to-today household history (USD) to the Zakat demo family, for Sure's dashboards"
  task zakat_history: :environment do
    base = Demo::ZakatGenerator.new
    base.generate!
    history = Demo::ZakatHistoryGenerator.new(family: base.family, user: base.user, partner: base.partner)
    accounts = history.generate!
    # The home and car are in JOD from 2020: fetch those years of rates to the
    # family currency. A full refresh, because Sure remembers the first rate
    # it saw for the pair (November 2025) and would not ask for earlier ones.
    if base.family.currency != "JOD"
      ExchangeRate.import_provider_rates(from: "JOD", to: base.family.currency, start_date: Demo::ZakatHistoryGenerator::START - 1,
                                         end_date: Date.current, clear_cache: true)
    end
    accounts.each(&:sync_later)
    RecurringTransaction.identify_patterns_for(base.family)
    count = Entry.where(account_id: accounts.map(&:id)).count
    puts "Household history ready: #{accounts.map(&:name).join(', ')} (#{count} entries since #{Demo::ZakatHistoryGenerator::START})."
    puts "Balances are built by the worker; the dashboards fill in once the syncs finish."
  end
end
