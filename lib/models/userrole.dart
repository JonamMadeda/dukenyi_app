enum UserRole { owner, attendant, admin }

enum PaymentMethod { cash, mpesa }

extension PaymentLabel on PaymentMethod {
  String get label => this == PaymentMethod.cash ? 'Cash' : 'M-Pesa';
}
