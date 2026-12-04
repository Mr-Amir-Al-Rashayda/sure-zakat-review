namespace :demo_data do
  desc "Add synthetic JOD accounts for the Zakat report demo (WITH_REPORT=1 also saves the report inputs)"
  task zakat: :environment do
    email = ENV.fetch("DEMO_EMAIL", "user@example.com")
    user = User.find_by!(email: email)
    accounts = Demo::ZakatGenerator.new(user).generate!(with_report: ENV["WITH_REPORT"] == "1")
    puts "Zakat demo accounts for #{email}: #{accounts.map(&:name).join(', ')}"
    puts "Balances are built by the worker; open /reports/zakat once the syncs finish."
  end
end
