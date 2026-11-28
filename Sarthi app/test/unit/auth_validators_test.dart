import 'package:flutter_test/flutter_test.dart';
import 'package:sarthi_app/features/shared/auth/domain/auth_validators.dart';

void main() {
  group('AuthValidators.validateEmail', () {
    test('rejects empty or malformed email addresses', () {
      expect(AuthValidators.validateEmail(null), 'Please enter your email');
      expect(AuthValidators.validateEmail('   '), 'Please enter your email');
      expect(
        AuthValidators.validateEmail('not-an-email'),
        'Enter a valid email address',
      );
      expect(
        AuthValidators.validateEmail('user@domain'),
        'Enter a valid email address',
      );
      expect(
        AuthValidators.validateEmail('user name@domain.com'),
        'Enter a valid email address',
      );
    });

    test('accepts well-formed emails including surrounding whitespace', () {
      expect(AuthValidators.validateEmail('user@example.com'), isNull);
      expect(
        AuthValidators.validateEmail('  rider.plus+1@sub.domain.in  '),
        isNull,
      );
    });
  });

  group('AuthValidators.validateStrongPassword', () {
    test('rejects short passwords or passwords missing letters or digits', () {
      expect(
        AuthValidators.validateStrongPassword(null),
        'Password must be at least 8 characters',
      );
      expect(
        AuthValidators.validateStrongPassword('Abc1234'),
        'Password must be at least 8 characters',
      );
      expect(
        AuthValidators.validateStrongPassword('onlyletters'),
        'Password must include both letters and numbers',
      );
      expect(
        AuthValidators.validateStrongPassword('12345678'),
        'Password must include both letters and numbers',
      );
    });

    test('accepts passwords with 8+ chars, letters, and numbers', () {
      expect(AuthValidators.validateStrongPassword('Sarthi2026'), isNull);
      expect(AuthValidators.validateStrongPassword('a1!@#\$%^b'), isNull);
    });
  });

  group('AuthValidators.validateOptionalPhone', () {
    test('allows empty input because phone is optional', () {
      expect(AuthValidators.validateOptionalPhone(null), isNull);
      expect(AuthValidators.validateOptionalPhone('   '), isNull);
    });

    test('rejects invalid or out-of-range phone numbers', () {
      expect(
        AuthValidators.validateOptionalPhone('12345'),
        'Enter a valid phone number (10-15 digits)',
      );
      expect(
        AuthValidators.validateOptionalPhone('98765abcde'),
        'Enter a valid phone number (10-15 digits)',
      );
      expect(
        AuthValidators.validateOptionalPhone('+911234567890123456'),
        'Enter a valid phone number (10-15 digits)',
      );
    });

    test('accepts standard 10-15 character phone formats', () {
      expect(AuthValidators.validateOptionalPhone('9876543210'), isNull);
      expect(AuthValidators.validateOptionalPhone('+91 98765-43210'), isNull);
    });
  });
}
