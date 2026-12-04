namespace :demo_data do
  desc "Create the synthetic Zakat demo family (zakat@example.com); WITH_REPORT=1 also answers the report's questions"
  task zakat: :environment do
    accounts = Demo::ZakatGenerator.new.generate!(with_report: ENV["WITH_REPORT"] == "1")
    puts "Zakat demo family ready: sign in as #{Demo::ZakatGenerator::EMAIL} / #{Demo::ZakatGenerator::PASSWORD} (synthetic)."
    puts "Accounts: #{accounts.map { |account| "#{account.name} (#{account.currency})" }.join(', ')}"
    puts "Balances are built by the worker; open /reports/zakat once the syncs finish."
  end
end
