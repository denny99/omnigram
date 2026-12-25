/// Messenger (Geburtstag): Geburtstag aus dem Adressbuch des Geräts, Monat
/// und Tag; das Jahr nur, wenn es eingetragen ist.
class ContactBirthday {
  final int month;
  final int day;
  final int? year;

  const ContactBirthday({required this.month, required this.day, this.year});

  /// Aus der Map des Kanals `com.deltastone.chat/contacts`
  /// (`{month, day, year?}`); null, wenn nichts oder Unsinn drinsteht.
  static ContactBirthday? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final month = raw['month'];
    final day = raw['day'];
    final year = raw['year'];
    if (month is! int || day is! int) return null;
    if (month < 1 || month > 12 || day < 1 || day > _daysIn(month)) {
      return null;
    }
    return ContactBirthday(
      month: month,
      day: day,
      year: year is int && year > 0 ? year : null,
    );
  }

  /// Hat die Person an [date] Geburtstag? Wer am 29. Februar geboren ist,
  /// feiert in Jahren ohne Schalttag am 28. Februar (im Februar bleiben,
  /// wie es die meisten Kalender-Apps zeigen).
  bool isOn(DateTime date) {
    if (month == 2 && day == 29 && !_isLeapYear(date.year)) {
      return date.month == 2 && date.day == 28;
    }
    return date.month == month && date.day == day;
  }

  /// Tage bis zum nächsten Geburtstag ab [date], 0 = heute.
  int daysUntil(DateTime date) {
    DateTime inYear(int year) => month == 2 && day == 29 && !_isLeapYear(year)
        ? DateTime.utc(year, 2, 28)
        : DateTime.utc(year, month, day);
    // In UTC, damit die Umstellung der Uhr keinen Tag verschluckt.
    final today = DateTime.utc(date.year, date.month, date.day);
    final next = inYear(date.year);
    return (next.isBefore(today) ? inYear(date.year + 1) : next)
        .difference(today)
        .inDays;
  }

  /// Höchste Tageszahl je Monat, Februar mit Schalttag.
  static int _daysIn(int month) => switch (month) {
    2 => 29,
    4 || 6 || 9 || 11 => 30,
    _ => 31,
  };

  static bool _isLeapYear(int year) =>
      year % 4 == 0 && (year % 100 != 0 || year % 400 == 0);

  @override
  bool operator ==(Object other) =>
      other is ContactBirthday &&
      other.month == month &&
      other.day == day &&
      other.year == year;

  @override
  int get hashCode => Object.hash(month, day, year);
}
