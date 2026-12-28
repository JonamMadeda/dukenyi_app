import 'userrole.dart';

/// A formal end-of-shift handover recorded by an attendant: the cash
/// they counted in the till against what the till was expected to
/// contain (today's cash sales, net of cash refunds, plus any opening
/// float). The owner sees these on the Daily Closing screen.
class HandoverRecord {
  final String id;
  final String? operatorId;
  final String? operatorName;
  final DateTime day;
  final DateTime recordedAt;

  /// Today's cash/M-Pesa sales by this attendant, net of refunds
  /// against their sales. Excludes the opening float (like closings).
  final int expectedCash;
  final int expectedMpesa;

  /// Cash that was already in the till at opening, as declared by the
  /// attendant (the owner knows what float they left).
  final int openingFloat;

  /// Cash actually counted in the till at handover.
  final int declaredCash;
  final String note;

  const HandoverRecord({
    required this.id,
    this.operatorId,
    this.operatorName,
    required this.day,
    required this.recordedAt,
    required this.expectedCash,
    required this.expectedMpesa,
    required this.openingFloat,
    required this.declaredCash,
    this.note = '',
  });

  int get expectedTillCash => expectedCash + openingFloat;
  int get cashDifference => declaredCash - expectedTillCash;
}

enum ReturnRequestStatus { pending, approved, rejected }

class ReturnRequestItem {
  final String productId;
  final String productName;
  final int quantity;
  final int sellingPriceAtSale;
  final bool restocked;

  const ReturnRequestItem({
    required this.productId,
    required this.productName,
    required this.quantity,
    required this.sellingPriceAtSale,
    required this.restocked,
  });
}

/// An attendant's request to return items from a sale. Nothing is
/// refunded or restocked until the owner approves it, which records
/// the actual sale return and links it via [resultingReturnId].
class ReturnRequest {
  final String id;
  final String saleId;
  final String saleReference;
  final List<ReturnRequestItem> items;
  final String reason;
  final PaymentMethod refundMethod;
  final ReturnRequestStatus status;
  final String? requestedById;
  final String? requestedByName;
  final DateTime createdAt;
  final String? decidedById;
  final String? decidedByName;
  final String? decisionNote;
  final DateTime? decidedAt;
  final String? resultingReturnId;

  const ReturnRequest({
    required this.id,
    required this.saleId,
    required this.saleReference,
    required this.items,
    required this.reason,
    required this.refundMethod,
    required this.createdAt,
    this.status = ReturnRequestStatus.pending,
    this.requestedById,
    this.requestedByName,
    this.decidedById,
    this.decidedByName,
    this.decisionNote,
    this.decidedAt,
    this.resultingReturnId,
  });

  bool get isPending => status == ReturnRequestStatus.pending;

  ReturnRequest copyWith({
    ReturnRequestStatus? status,
    String? decidedById,
    String? decidedByName,
    String? decisionNote,
    DateTime? decidedAt,
    String? resultingReturnId,
  }) =>
      ReturnRequest(
        id: id,
        saleId: saleId,
        saleReference: saleReference,
        items: items,
        reason: reason,
        refundMethod: refundMethod,
        status: status ?? this.status,
        requestedById: requestedById,
        requestedByName: requestedByName,
        createdAt: createdAt,
        decidedById: decidedById ?? this.decidedById,
        decidedByName: decidedByName ?? this.decidedByName,
        decisionNote: decisionNote ?? this.decisionNote,
        decidedAt: decidedAt ?? this.decidedAt,
        resultingReturnId: resultingReturnId ?? this.resultingReturnId,
      );
}

/// A shop message from the owner to attendant phones (broadcast).
/// One-way announcements for now — no replies.
class ShopMessage {
  final String id;
  final String text;
  final String? authorName;
  final DateTime createdAt;

  const ShopMessage({
    required this.id,
    required this.text,
    this.authorName,
    required this.createdAt,
  });
}
