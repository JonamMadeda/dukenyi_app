import 'saleitem.dart';
import 'userrole.dart';

class SaleDiscountPolicy {
  static const maxPercent = 25;
  static const reasonRequiredAbovePercent = 10;

  static bool requiresReason(int discount, int subtotal) =>
      discount > 0 &&
      subtotal > 0 &&
      discount * 100 > subtotal * reasonRequiredAbovePercent;
}

class Sale {
  final String id;
  final String shopId;
  final DateTime createdAt;
  final PaymentMethod paymentMethod;
  final UserRole role;
  final List<SaleItem> items;
  final String? operatorId;
  final String? operatorName;
  final String? paymentReference;
  final int? cashReceived;
  final bool paymentConfirmed;
  final String? discountReason;
  final bool voided;
  final DateTime? voidedAt;
  final String? voidReason;
  final String? voidedById;
  final String? voidedByName;
  final UserRole? voidedByRole;
  Sale({
    required this.id,
    required this.shopId,
    required this.createdAt,
    required this.paymentMethod,
    required this.role,
    required List<SaleItem> items,
    this.operatorId,
    this.operatorName,
    this.paymentReference,
    this.cashReceived,
    this.paymentConfirmed = true,
    this.discountReason,
    this.voided = false,
    this.voidedAt,
    this.voidReason,
    this.voidedById,
    this.voidedByName,
    this.voidedByRole,
  }) : items = List.unmodifiable(items);
  int get total => items.fold(0, (sum, item) => sum + item.total);
  int get profit => items.fold(0, (sum, item) => sum + item.profit);
  int get grossTotal => items.fold(0, (sum, item) => sum + item.grossTotal);
  int get discountAmount =>
      items.fold(0, (sum, item) => sum + item.discountAmount);
  int? get changeDue =>
      paymentMethod == PaymentMethod.cash && cashReceived != null
          ? cashReceived! - total
          : null;
  String get reference {
    final compact = id.replaceAll('-', '').toUpperCase();
    return compact.length <= 8 ? compact : compact.substring(0, 8);
  }

  Sale asVoided({
    required String reason,
    String? actorId,
    String? actorName,
    required UserRole actorRole,
  }) =>
      Sale(
        id: id,
        shopId: shopId,
        createdAt: createdAt,
        paymentMethod: paymentMethod,
        role: role,
        items: items,
        operatorId: operatorId,
        operatorName: operatorName,
        paymentReference: paymentReference,
        cashReceived: cashReceived,
        paymentConfirmed: paymentConfirmed,
        discountReason: discountReason,
        voided: true,
        voidedAt: DateTime.now(),
        voidReason: reason,
        voidedById: actorId,
        voidedByName: actorName,
        voidedByRole: actorRole,
      );
}
