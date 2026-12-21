enum UserRole { owner, attendant }

enum PaymentMethod { cash, mpesa }

extension PaymentLabel on PaymentMethod {
  String get label => this == PaymentMethod.cash ? 'Cash' : 'M-Pesa';
}
