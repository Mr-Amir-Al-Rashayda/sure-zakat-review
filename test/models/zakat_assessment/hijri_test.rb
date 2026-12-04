require "test_helper"

# The report's Hijri calendar (tabular, islamic-civil) and its anniversary
# rule. Expected values were checked against ICU's islamic-civil calendar.
class ZakatAssessment::HijriTest < ActiveSupport::TestCase
  Hijri = ZakatAssessment::Hijri

  test "converts known dates the same way as ICU islamic-civil" do
    {
      Date.new(2026, 12, 4) => [ 1448, 6, 23 ],
      Date.new(2026, 2, 18) => [ 1447, 9, 1 ],
      Date.new(2025, 6, 26) => [ 1446, 12, 29 ],
      Date.new(2027, 6, 5) => [ 1448, 12, 29 ],
      Date.new(2000, 1, 1) => [ 1420, 9, 24 ]
    }.each do |date, (year, month, day)|
      hijri = Hijri.from_date(date)
      assert_equal [ year, month, day ], [ hijri.year, hijri.month, hijri.day ], "for #{date}"
    end
  end

  test "round-trips every day between 2020 and 2035, including month and year ends" do
    (Date.new(2020, 1, 1)..Date.new(2035, 12, 31)).each do |date|
      assert_equal date, Hijri.from_date(date).to_date
    end
  end

  test "the anniversary is the same Hijri day one year later, never a fixed day count" do
    start = Date.new(2025, 12, 14)
    due = Hijri.from_date(start).anniversary.to_date

    assert_equal Date.new(2026, 12, 4), due
    assert_equal 355, (due - start).to_i # this Hijri year happens to have 355 days
    refute_equal start + 365, due
    refute_equal start + 354, due
  end

  test "a 30th that does not exist next year falls on that month's last day" do
    # Dhu al-Hijjah has 30 days only in leap years; 1446 is not a leap year, 1445 is.
    assert Hijri.leap_year?(1445)
    refute Hijri.leap_year?(1446)

    anniversary = Hijri.new(1445, 12, 30).anniversary
    assert_equal [ 1446, 12, 29 ], [ anniversary.year, anniversary.month, anniversary.day ]
  end

  test "a local correction shifts Hijri dates and anniversaries by whole days" do
    date = Date.new(2026, 2, 18)
    assert_equal 1, Hijri.from_date(date).day
    later_month = Hijri.from_date(date, offset: -1) # the month was sighted a day later
    assert_equal [ 1447, 8, 29 ], [ later_month.year, later_month.month, later_month.day ]

    assert_equal date + 1, Hijri.new(1447, 9, 1).to_date(offset: -1)
  end

  test "rejects dates that do not exist" do
    assert_raises(Hijri::InvalidDate) { Hijri.new(1446, 12, 30) }
    assert_raises(Hijri::InvalidDate) { Hijri.new(1447, 13, 1) }
    assert_raises(Hijri::InvalidDate) { Hijri.new(1447, 2, 30) }
    assert_raises(Hijri::InvalidDate) { Hijri.new(99, 1, 1) }
  end

  test "date input reads either calendar into one canonical date" do
    gregorian = ZakatAssessment::DateInput.new({ as_of: "2026-12-04" }, prefix: :as_of)
    hijri = ZakatAssessment::DateInput.new({ as_of_calendar: "hijri", as_of_hijri_year: "1448", as_of_hijri_month: "6", as_of_hijri_day: "23" }, prefix: :as_of)
    invalid = ZakatAssessment::DateInput.new({ as_of_calendar: "hijri", as_of_hijri_year: "1448", as_of_hijri_month: "6", as_of_hijri_day: "31" }, prefix: :as_of)

    assert_equal Date.new(2026, 12, 4), gregorian.date
    assert_equal Date.new(2026, 12, 4), hijri.date
    assert_equal :invalid, invalid.date
    assert_nil ZakatAssessment::DateInput.new({}, prefix: :as_of).date
    assert_equal :invalid, ZakatAssessment::DateInput.new({ as_of: "2026-02-30" }, prefix: :as_of).date
  end
end
