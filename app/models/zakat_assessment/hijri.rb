# The Hijri calendar the Zakat report uses: the tabular (arithmetic) Islamic
# calendar, civil epoch (Friday 16 July 622 Julian), with leap years 2, 5, 7,
# 10, 13, 16, 18, 21, 24, 26 and 29 of each 30-year cycle. It is the
# "islamic-civil" calendar of ICU and the Unicode CLDR, so the same date
# converts the same way on every server and in every test.
#
# Months are announced in Palestine by moon sighting, which can differ from
# the tabular calendar by a day or two. A report can carry an offset of up to
# two days (ZakatAssessment#hijri_offset_days) that shifts every Hijri date
# it shows and every anniversary it calculates; nothing else changes.
#
# Rails keeps one canonical Gregorian `Date`; Hijri dates are only ever
# derived from it, or converted into it from user input.
class ZakatAssessment::Hijri
  include Comparable

  EPOCH_JD = Date.new(622, 7, 16, Date::JULIAN).jd # 1948440
  MONTH_KEYS = %w[
    muharram safar rabi_al_awwal rabi_al_thani jumada_al_ula jumada_al_akhirah
    rajab shaban ramadan shawwal dhu_al_qidah dhu_al_hijjah
  ].freeze
  MIN_YEAR = 1300
  MAX_YEAR = 1600

  InvalidDate = Class.new(ArgumentError)

  attr_reader :year, :month, :day

  class << self
    def leap_year?(year)
      (14 + 11 * year) % 30 < 11
    end

    def month_length(year, month)
      return 30 if month.odd?
      return 30 if month == 12 && leap_year?(year)

      29
    end

    # The Hijri date of a Gregorian date, shifted by a local correction.
    def from_date(date, offset: 0)
      jd = date.jd + offset
      year = ((30 * (jd - EPOCH_JD) + 10_646) / 10_631.0).floor
      year += 1 while jd_for(year + 1, 1, 1) <= jd
      year -= 1 while jd_for(year, 1, 1) > jd
      month = 12.downto(1).find { |m| jd_for(year, m, 1) <= jd }
      new(year, month, jd - jd_for(year, month, 1) + 1)
    end

    # Chronological Julian day number of a valid Hijri date.
    def jd_for(year, month, day)
      EPOCH_JD - 1 + days_before_year(year) + days_before_month(month) + day
    end

    private
      def days_before_year(year)
        (year - 1) * 354 + ((3 + 11 * year) / 30.0).floor
      end

      def days_before_month(month)
        (29.5 * (month - 1)).ceil
      end
  end

  def initialize(year, month, day)
    @year = Integer(year)
    @month = Integer(month)
    @day = Integer(day)
    raise InvalidDate, "Hijri year out of range" unless @year.between?(MIN_YEAR, MAX_YEAR)
    raise InvalidDate, "Hijri month out of range" unless @month.between?(1, 12)
    raise InvalidDate, "Hijri day out of range" unless @day.between?(1, self.class.month_length(@year, @month))
  rescue TypeError
    raise InvalidDate, "Hijri date parts must be whole numbers"
  end

  # The Gregorian date this Hijri date falls on, under the same correction.
  def to_date(offset: 0)
    Date.jd(self.class.jd_for(year, month, day) - offset)
  end

  # The same month and day one Hijri year later: one lunar year, never a
  # fixed count of days. When that month is a day shorter (the 30th of a
  # month that has 29 days next year), the anniversary is its last day.
  def anniversary(years = 1)
    next_year = year + years
    self.class.new(next_year, month, [ day, self.class.month_length(next_year, month) ].min)
  end

  def month_key
    MONTH_KEYS.fetch(month - 1)
  end

  def <=>(other)
    [ year, month, day ] <=> [ other.year, other.month, other.day ]
  end

  def to_s
    format("%04d-%02d-%02d", year, month, day)
  end
end
