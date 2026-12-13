/// A supplier ("party"). Stored at businesses/{b}/parties/{id}; bank details are kept
/// separately at .../parties/{id}/private/bank and only the owner can read them.
class Party {
  const Party({
    required this.id,
    required this.name,
    this.city = '',
    this.gstin = '',
    this.phone = '',
    this.notes = '',
    this.active = true,
    this.outstandingPaise = 0,
  });

  final String id;
  final String name;
  final String city;
  final String gstin;
  final String phone;
  final String notes;
  final bool active;
  final int outstandingPaise;

  String get displayName => city.isEmpty ? name : '$name - $city';

  factory Party.fromMap(String id, Map<String, dynamic> d) => Party(
        id: id,
        name: d['name'] as String? ?? '',
        city: d['city'] as String? ?? '',
        gstin: d['gstin'] as String? ?? '',
        phone: d['phone'] as String? ?? '',
        notes: d['notes'] as String? ?? '',
        active: d['active'] != false,
        outstandingPaise: (d['outstandingPaise'] as num?)?.toInt() ?? 0,
      );
}

/// Owner-only bank details for paying a party.
class BankDetails {
  const BankDetails({this.accountNumber = '', this.ifsc = '', this.bankName = '', this.accountHolder = ''});
  final String accountNumber;
  final String ifsc;
  final String bankName;
  final String accountHolder;

  bool get isEmpty => accountNumber.isEmpty && ifsc.isEmpty && bankName.isEmpty && accountHolder.isEmpty;

  factory BankDetails.fromMap(Map<String, dynamic>? d) => BankDetails(
        accountNumber: d?['accountNumber'] as String? ?? '',
        ifsc: d?['ifsc'] as String? ?? '',
        bankName: d?['bankName'] as String? ?? '',
        accountHolder: d?['accountHolder'] as String? ?? '',
      );

  Map<String, String> toMap() =>
      {'accountNumber': accountNumber, 'ifsc': ifsc, 'bankName': bankName, 'accountHolder': accountHolder};
}

/// Cleaning and checks shared by the party form and the Excel import. They mirror
/// firestore.rules, so anything these accept the server accepts too.
class PartyRules {
  static final _gst = RegExp(r'^[0-9]{2}[A-Z0-9]{13}$');
  static final _ifsc = RegExp(r'^[A-Z]{4}0[A-Z0-9]{6}$');
  static final _account = RegExp(r'^[0-9]{6,20}$');

  /// Trim and collapse inner spaces.
  static String clean(String s) => s.trim().replaceAll(RegExp(r'\s+'), ' ');

  /// Upper-case, no spaces (GST, IFSC).
  static String code(String s) => s.replaceAll(RegExp(r'\s+'), '').toUpperCase();

  /// Account numbers: digits only (spaces and dashes removed).
  static String account(String s) => s.replaceAll(RegExp(r'[\s-]'), '');

  static String key(String name) => clean(name).toLowerCase();

  static String? nameError(String name) {
    final n = clean(name);
    if (n.length < 2) return 'Enter the party name';
    if (n.length > 80) return 'Keep the name under 80 characters';
    return null;
  }

  static String? cityError(String city) => clean(city).length > 60 ? 'Keep the city under 60 characters' : null;

  static String? gstError(String gst) {
    final g = code(gst);
    if (g.isEmpty) return null;
    return _gst.hasMatch(g) ? null : 'GST number should be 15 letters/digits, e.g. 23ABCDE1234F1Z5';
  }

  static String? ifscError(String ifsc) {
    final v = code(ifsc);
    if (v.isEmpty) return null;
    return _ifsc.hasMatch(v) ? null : 'IFSC should look like SBIN0001234 (11 characters)';
  }

  static String? accountError(String acc) {
    final v = account(acc);
    if (v.isEmpty) return null;
    return _account.hasMatch(v) ? null : 'Account number should be 6 to 20 digits';
  }

  static String? phoneError(String phone) => clean(phone).length > 20 ? 'Phone number is too long' : null;
  static String? notesError(String notes) => clean(notes).length > 300 ? 'Keep notes under 300 characters' : null;
}
