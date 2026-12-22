import 'package:flutter_test/flutter_test.dart';
import 'package:dukenyi/models/dailysummary.dart';
import 'package:dukenyi/models/userrole.dart';
import 'package:dukenyi/repositories/mock/mock_shop_store.dart';

void main() {
  late MockShopStore store;
  setUp(() => store = MockShopStore());
  tearDown(() => store.dispose());

  test('sale updates stock and summary and preserves price snapshots', () {
    final p = store.products.first;
    final before = store.summarize(SummaryPeriod.today);
    store.recordSale({p.id: 2}, PaymentMethod.cash, UserRole.attendant);
    final sale = store.sales.first;
    expect(store.products.first.quantity, p.quantity - 2);
    expect(
      store.summarize(SummaryPeriod.today).totalSales,
      before.totalSales + p.sellingPrice * 2,
    );
    store.saveProduct(
      store.products.first.copyWith(buyingPrice: 1, sellingPrice: 2),
    );
    expect(sale.items.first.buyingPriceAtSale, p.buyingPrice);
    expect(sale.items.first.sellingPriceAtSale, p.sellingPrice);
    store.voidSale(
      sale.id,
      reason: 'Wrong quantity',
      actorId: 'owner-1',
      actorName: 'Owner',
    );
    expect(store.products.first.quantity, p.quantity);
    expect(store.summarize(SummaryPeriod.today).totalSales, before.totalSales);
    expect(store.sales.first.voidReason, 'Wrong quantity');
    expect(store.sales.first.voidedById, 'owner-1');
    store.voidSale(sale.id);
    expect(store.products.first.quantity, p.quantity);
  });

  test('sale price checks, discount and return keep transaction totals aligned',
      () {
    final first = store.products.first;
    final second = store.products[1];
    final before = store.summarize(SummaryPeriod.today).totalSales;
    final beforeQuantity = first.quantity;
    expect(
      () => store.recordSale(
        {first.id: 1},
        PaymentMethod.cash,
        UserRole.owner,
        expectedSellingPrices: {first.id: first.sellingPrice + 1},
      ),
      throwsArgumentError,
    );
    expect(store.products.first.quantity, beforeQuantity);

    final sale = store.recordSale(
      {first.id: 2, second.id: 1},
      PaymentMethod.mpesa,
      UserRole.owner,
      expectedSellingPrices: {
        first.id: first.sellingPrice,
        second.id: second.sellingPrice,
      },
      discountAmount: 17,
      paymentReference: 'ABC123',
      paymentConfirmed: true,
      operatorId: 'attendant-1',
      operatorName: 'Sam',
    );
    expect(sale.grossTotal - sale.discountAmount, sale.total);
    expect(
        sale.items.fold<int>(0, (sum, item) => sum + item.discountAmount), 17);
    expect(sale.paymentReference, 'ABC123');
    expect(sale.operatorName, 'Sam');
    expect(
        store.summarize(SummaryPeriod.today).totalSales, before + sale.total);

    final returnedLine =
        sale.items.firstWhere((item) => item.productId == first.id);
    final returned = store.recordSaleReturn(
      sale.id,
      {first.id: 1},
      restockByProduct: {first.id: true},
      reason: 'Damaged packaging',
      refundMethod: PaymentMethod.cash,
      actorId: 'owner-1',
      actorRole: UserRole.owner,
    );
    final expectedDiscount =
        (returnedLine.discountAmount + returnedLine.quantity ~/ 2) ~/
            returnedLine.quantity;
    expect(returned.refundTotal,
        returnedLine.sellingPriceAtSale - expectedDiscount);
    expect(store.products.first.quantity, beforeQuantity - 1);
    expect(store.summarize(SummaryPeriod.today).totalSales,
        before + sale.total - returned.refundTotal);
    expect(
      () => store.voidSale(sale.id, reason: 'Double action'),
      throwsArgumentError,
    );
    expect(
      () => store.recordSaleReturn(
        sale.id,
        {first.id: 2},
        restockByProduct: {first.id: true},
        reason: 'Over return',
        refundMethod: PaymentMethod.cash,
        actorRole: UserRole.owner,
      ),
      throwsArgumentError,
    );
    expect(store.products.first.quantity, beforeQuantity - 1);
  });

  test('invalid sale is atomic', () {
    final a = store.products.first;
    final b = store.products[1];
    expect(
      () => store.recordSale(
        {a.id: 1, b.id: b.quantity + 1},
        PaymentMethod.mpesa,
        UserRole.owner,
      ),
      throwsArgumentError,
    );
    expect(store.products.first.quantity, a.quantity);
  });

  test('sale safeguards validate discounts, cash, and M-Pesa confirmation', () {
    final product = store.products.first;
    final subtotal = product.sellingPrice * 2;
    expect(
      () => store.recordSale(
        {product.id: 2},
        PaymentMethod.cash,
        UserRole.attendant,
        discountAmount: 1,
      ),
      throwsArgumentError,
    );
    expect(
      () => store.recordSale(
        {product.id: 2},
        PaymentMethod.cash,
        UserRole.owner,
        discountAmount: subtotal ~/ 2,
        discountReason: 'Promotion',
      ),
      throwsArgumentError,
    );
    expect(
      () => store.recordSale(
        {product.id: 2},
        PaymentMethod.cash,
        UserRole.owner,
        discountAmount: subtotal ~/ 5,
      ),
      throwsArgumentError,
    );
    expect(
      () => store.recordSale(
        {product.id: 1},
        PaymentMethod.cash,
        UserRole.owner,
        cashReceived: product.sellingPrice - 1,
      ),
      throwsArgumentError,
    );
    expect(
      () => store.recordSale(
        {product.id: 1},
        PaymentMethod.mpesa,
        UserRole.owner,
        paymentReference: 'ABC123',
      ),
      throwsArgumentError,
    );
    expect(
      () => store.recordSale(
        {product.id: 1},
        PaymentMethod.mpesa,
        UserRole.owner,
        paymentConfirmed: true,
      ),
      throwsArgumentError,
    );
    final sale = store.recordSale(
      {product.id: 1},
      PaymentMethod.cash,
      UserRole.owner,
      cashReceived: product.sellingPrice + 50,
    );
    expect(sale.changeDue, 50);
  });

  test('product SKU and barcode are unique and metadata survive stock edits',
      () {
    final first = store.products.first;
    final second = store.products[1];
    store.saveProduct(first.copyWith(
      sku: 'sku-1',
      barcode: '123456',
      category: 'Audio',
    ));
    expect(
      () => store.saveProduct(second.copyWith(sku: 'SKU-1')),
      throwsArgumentError,
    );
    expect(
      () => store.saveProduct(second.copyWith(barcode: '123456')),
      throwsArgumentError,
    );
    store.adjustStock(first.id, first.quantity - 1);
    expect(store.products.first.sku, 'sku-1');
    expect(store.products.first.barcode, '123456');
    expect(store.products.first.category, 'Audio');
  });

  test('restock updates quantity and moving-average cost while tracking spend',
      () {
    final p = store.products.first;
    final before = store.summarize(SummaryPeriod.today).restockSpend;
    store.recordRestock(p.id, 3, 99);
    expect(store.products.first.quantity, p.quantity + 3);
    expect(
      store.products.first.buyingPrice,
      ((p.quantity * p.buyingPrice + 3 * 99) / (p.quantity + 3)).round(),
    );
    expect(store.summarize(SummaryPeriod.today).restockSpend, before + 297);
  });

  test('catalog edits do not change current stock quantity', () {
    final product = store.products.first;
    store.saveProduct(product.copyWith(quantity: product.quantity + 50));
    expect(store.products.first.quantity, product.quantity);
  });
}
