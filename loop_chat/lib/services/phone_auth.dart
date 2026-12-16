typedef VerifyCode = Future<void> Function(String code);

class PhoneSession {
  const PhoneSession(this.uid, this.phoneNumber);

  final String uid;
  final String phoneNumber;
}

abstract interface class PhoneAuth {
  Stream<PhoneSession?> get sessions;

  /// Manual OTP flow (OTP is stored/managed in DB by you).
  Future<void> requestCode(
    String number, {
    required void Function(VerifyCode verify) codeSent,
    required void Function(Object error) failed,
  });

  Future<void> signOut();
}

class Country {
  const Country(
    this.name,
    this.code,
    this.flag,
    this.digits, {
    this.trunk = false,
  });

  final String name;
  final String code;
  final String flag;
  final int digits;
  final bool trunk;
}

const countries = [
  Country('Pakistan', '+92', '🇵🇰', 10, trunk: true),
  Country('United States', '+1', '🇺🇸', 10),
  Country('United Kingdom', '+44', '🇬🇧', 10, trunk: true),
  Country('India', '+91', '🇮🇳', 10, trunk: true),
  Country('United Arab Emirates', '+971', '🇦🇪', 9, trunk: true),
  Country('Saudi Arabia', '+966', '🇸🇦', 9, trunk: true),
  Country('Canada', '+1', '🇨🇦', 10),
  Country('Australia', '+61', '🇦🇺', 9, trunk: true),
];

String? normalizePhone(String value, {Country? country}) {
  final compact = value.replaceAll(RegExp(r'[\s().-]'), '');
  if (compact.startsWith('+')) {
    if (!RegExp(r'^\+[1-9][0-9]{6,14}$').hasMatch(compact)) return null;
    if (compact.startsWith('+92')) {
      var national = compact.substring(3); // after +92
      if (national.startsWith('0')) national = national.substring(1); // tolerate +9203...
      if (!RegExp(r'^3[0-9]{9}$').hasMatch(national)) return null;
      return '+92$national';
    }
    return compact;
  }
  country ??= countries.first;
  var national = compact;
  if (country.trunk &&
      national.length == country.digits + 1 &&
      national.startsWith('0')) {
    national = national.substring(1);
  }
  if (national.length != country.digits ||
      !RegExp(r'^[0-9]+$').hasMatch(national)) {
    return null;
  }
  if (country.code == '+92' && !national.startsWith('3')) return null;
  if (!RegExp(r'^[1-9][0-9]+$').hasMatch(national)) return null;
  return '${country.code}$national';
}
