class AuthValidators {
  static final RegExp _emailRegex = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');
  static final RegExp _phoneRegex = RegExp(r'^\+?[0-9\s-]{10,15}$');
  static final RegExp _hasLetter = RegExp(r'[A-Za-z]');
  static final RegExp _hasDigit = RegExp(r'\d');

  static String? validateEmail(String? value) {
    final trimmed = value?.trim() ?? '';
    if (trimmed.isEmpty) return 'Please enter your email';
    if (!_emailRegex.hasMatch(trimmed)) return 'Enter a valid email address';
    return null;
  }

  static String? validateStrongPassword(String? value) {
    final trimmed = value?.trim() ?? '';
    if (trimmed.length < 8) {
      return 'Password must be at least 8 characters';
    }
    if (!_hasLetter.hasMatch(trimmed) || !_hasDigit.hasMatch(trimmed)) {
      return 'Password must include both letters and numbers';
    }
    return null;
  }

  static String? validateOptionalPhone(String? value) {
    final trimmed = value?.trim() ?? '';
    if (trimmed.isEmpty) return null;
    if (!_phoneRegex.hasMatch(trimmed)) {
      return 'Enter a valid phone number (10-15 digits)';
    }
    return null;
  }
}
