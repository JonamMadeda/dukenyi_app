import 'saleitem.dart';
import 'userrole.dart';

class Sale {
  final String id;
  final String shopId;
  final DateTime createdAt;
  final PaymentMethod paymentMethod;
  final UserRole role;
  final List<SaleItem> items;
  final bool voided;
  final DateTime? voidedAt;
  Sale({
    required this.id,
    required this.shopId,
    required this.createdAt,
    required this.paymentMethod,
    required this.role,
    required List<SaleItem> items,
    this.voided = false,
    this.voidedAt,
  }) : items = List.unmodifiable(items);
  int get total => items.fold(0, (sum, item) => sum + item.total);
  int get profit => items.fold(0, (sum, item) => sum + item.profit);
  Sale asVoided() => Sale(
        id: id,
        shopId: shopId,
        createdAt: createdAt,
        paymentMethod: paymentMethod,
        role: role,
        items: items,
        voided: true,
        voidedAt: DateTime.now(),
      );
}
