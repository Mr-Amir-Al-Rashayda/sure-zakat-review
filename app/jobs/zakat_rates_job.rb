# Fetches the dated quotes a Zakat report is waiting for, then offers a
# refresh through the sync toast. The report itself never calls a provider: it shows
# "Getting exchange rates" until this has run.
#
# Each unique pair and date is asked once per run, with a short timeout, and
# at most MAX_REQUESTS of them, so a report cannot fan out into many calls.
# Only currency codes and dates leave the app.
class ZakatRatesJob < ApplicationJob
  queue_as :high_priority

  MAX_REQUESTS = 12
  LOCK_TTL = 2.minutes

  def perform(assessment)
    lock_key = "zakat_rates_job:#{assessment.id}"
    return unless Rails.cache.write(lock_key, true, expires_in: LOCK_TTL, unless_exist: true)

    changed = false
    begin
      evaluation = assessment.evaluation
      # Past Hawl years ask for rates on their own anniversaries too.
      evaluation.past_years
      source = ZakatAssessment::RateSource.default

      evaluation.missing_quotes.uniq.first(MAX_REQUESTS).each do |base, on|
        source.fetch(base: base, quote: ZakatAssessment::Rates::TARGET, on: on)
        changed = true
      end

      if evaluation.needs_rate_series?
        from, to = evaluation.hawl_window
        evaluation.hawl_series_bases.each do |base|
          stored = source.fetch_series(base: base, quote: ZakatAssessment::Rates::TARGET, from: from, to: to)
          # A series every source failed to answer is asked again on a later
          # visit; one answered (even with nothing) is not.
          next if stored.nil?

          ZakatAssessment::Rates.mark_series_fetched(base, from, to)
          changed = true
        end
      end
    ensure
      Rails.cache.delete(lock_key)
    end

    return unless changed

    # The sync toast refreshes idle pages and leaves active forms in place.
    family = assessment.user.family
    family.broadcast_replace_to(family, target: "sync-toast", partial: "shared/notifications/sync_toast")
  end
end
