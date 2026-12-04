# The Nisab threshold in JOD for a report date (rule R01, sources S03, S05).
#
# 1. An official publication whose context covers the date: its published JOD
#    amount, authority and link. A publication date is not a validity
#    period, so each entry lists only the dates its own context covers.
# 2. Otherwise an estimate: 85 g of 24-karat gold at a dated JOD gold price.
#    The price is the Palestine Monetary Authority's published gold quote
#    (XAU, one troy ounce of fine gold) for the date, converted to grams.
# 3. Or the user's own dated threshold or gold price with its source, when
#    no publication applies. It stays an estimate.
#
# A synthetic or estimated value is never shown as published.
class ZakatAssessment::Nisab
  GOLD_GRAMS = 85
  GRAMS_PER_TROY_OUNCE = BigDecimal("31.1034768")

  Publication = Data.define(:key, :amount, :currency, :published_on, :decided_on, :applies_from, :applies_until, :url, :decision_url) do
    def applies_on?(date) = date.between?(applies_from, applies_until)
  end

  # S03: the Higher Fatwa Council's decision of 12 Feb 2026, published by Dar
  # al-Ifta on 23 Feb 2026 with Zakat al-Fitr and fidya for Ramadan 1447. It
  # adopted 7,000 JOD and allows adjustment as gold prices change, so Sure
  # treats it as applying from its publication to the end of Ramadan 1447
  # (30 Ramadan 1447 = 19 Mar 2026 in the report's Hijri calendar) and
  # estimates from gold on every other date.
  PUBLICATIONS = [
    Publication.new(
      key: "dar_al_ifta_1447",
      amount: BigDecimal("7000"),
      currency: "JOD",
      published_on: Date.new(2026, 2, 23),
      decided_on: Date.new(2026, 2, 12),
      applies_from: Date.new(2026, 2, 23),
      applies_until: Date.new(2026, 3, 19),
      url: "https://www.darifta.ps/news/shownew.php?title=%EF%BB%BF%D9%85%D9%82%D8%A7%D8%AF%D9%8A%D8%B1+%D8%B5%D8%AF%D9%82%D8%A9+%D8%A7%D9%84%D9%81%D8%B7%D8%B1%D8%8C+%D9%88%D9%81%D8%AF%D9%8A%D8%A9+%D8%A7%D9%84%D8%B5%D9%88%D9%85%D8%8C+%D9%88%D9%86%D8%B5%D8%A7%D8%A8+%D8%B2%D9%83%D8%A7%D8%A9+%D8%A7%D9%84%D9%85%D8%A7%D9%84+%D9%84%D9%87%D8%B0%D8%A7+%D8%A7%D9%84%D8%B9%D8%A7%D9%85+1447%D9%87%D9%80/2026%D9%85",
      decision_url: "https://www.darifta.ps/majles/show.php?id=481#page=1"
    )
  ].freeze

  # status :ready, :pending (gold price on its way) or :missing.
  # kind :published, :gold_estimate, :override_amount or :override_gold_price.
  Result = Data.define(:status, :kind, :amount, :publication, :gold_quote, :gold_price_per_gram, :on) do
    def ready? = status == :ready
    def published? = kind == :published
    def estimated? = ready? && !published?
  end

  class << self
    def publications
      PUBLICATIONS
    end

    def publication_for(date)
      publications.find { |publication| publication.applies_on?(date) }
    end

    def from_gold_price_per_gram(price)
      price * GOLD_GRAMS
    end
  end

  def initialize(assessment, rates:)
    @assessment = assessment
    @rates = rates
  end

  def resolve(on: assessment.as_of_date)
    if (publication = self.class.publication_for(on))
      return result(:ready, :published, publication.amount, on, publication: publication)
    end

    if override_applies_on?(on)
      if assessment.nisab_override_basis == "amount"
        return result(:ready, :override_amount, BigDecimal(assessment.nisab_override_amount.to_s), on)
      else
        price = BigDecimal(assessment.nisab_override_gold_price.to_s)
        return result(:ready, :override_gold_price, self.class.from_gold_price_per_gram(price), on, gold_price_per_gram: price)
      end
    end

    gold = rates.quote(ZakatAssessment::Rates::GOLD, on: on)
    if gold.usable?
      per_gram = gold.rate / GRAMS_PER_TROY_OUNCE
      result(:ready, :gold_estimate, self.class.from_gold_price_per_gram(per_gram), on, gold_quote: gold, gold_price_per_gram: per_gram)
    elsif gold.pending?
      result(:pending, :gold_estimate, nil, on, gold_quote: gold)
    else
      result(:missing, nil, nil, on, gold_quote: gold)
    end
  end

  # The user's threshold or gold price is dated; it serves a report date on
  # or up to MAX_QUOTE_AGE_DAYS after that date, like any other quote.
  def override_applies_on?(on)
    value = assessment.nisab_override_basis == "amount" ? assessment.nisab_override_amount : assessment.nisab_override_gold_price
    ZakatAssessment::NISAB_OVERRIDE_BASES.include?(assessment.nisab_override_basis) && value.to_d.positive? &&
      assessment.nisab_override_on.present? &&
      assessment.nisab_override_on.between?(on - ZakatAssessment::Rates::MAX_QUOTE_AGE_DAYS, on)
  end

  private
    attr_reader :assessment, :rates

    def result(status, kind, amount, on, publication: nil, gold_quote: nil, gold_price_per_gram: nil)
      Result.new(status: status, kind: kind, amount: amount, publication: publication, gold_quote: gold_quote,
                 gold_price_per_gram: gold_price_per_gram, on: on)
    end
end
