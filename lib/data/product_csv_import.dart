import '../models/product.dart';

/// Bulk product import from CSV, using the same column layout the app
/// exports in `products.csv` (see shop_csv.dart):
/// product_id, name, buying_price, selling_price, quantity,
/// low_stock_threshold, target_stock_level, sku, barcode, category.
/// Extra columns are ignored; a few obvious header aliases are accepted.

enum ProductImportMode { addNew, updateExisting }

class ProductImportRow {
  final int line;
  final String productId;
  final String name;
  final int? buyingPrice;
  final int? sellingPrice;
  final int? quantity;
  final int? lowStockThreshold;
  final int? targetStockLevel;
  final String sku;
  final String barcode;
  final String category;
  final List<String> errors;

  const ProductImportRow({
    required this.line,
    required this.productId,
    required this.name,
    required this.buyingPrice,
    required this.sellingPrice,
    required this.quantity,
    required this.lowStockThreshold,
    required this.targetStockLevel,
    required this.sku,
    required this.barcode,
    required this.category,
    required this.errors,
  });
}

class ProductCsvParseResult {
  final List<ProductImportRow> rows;
  final List<String> headerErrors;

  const ProductCsvParseResult({required this.rows, required this.headerErrors});
}

class ProductImportDecision {
  final ProductImportRow row;
  final Product product;
  final bool isUpdate;

  const ProductImportDecision({
    required this.row,
    required this.product,
    required this.isUpdate,
  });
}

class ProductImportInvalidRow {
  final ProductImportRow row;
  final List<String> errors;

  const ProductImportInvalidRow({required this.row, required this.errors});
}

class ProductImportPlan {
  final List<ProductImportDecision> valid;
  final List<ProductImportInvalidRow> invalidRows;
  final List<String> headerErrors;

  const ProductImportPlan({
    required this.valid,
    required this.invalidRows,
    required this.headerErrors,
  });

  int get addCount => valid.where((d) => !d.isUpdate).length;
  int get updateCount => valid.where((d) => d.isUpdate).length;
}

/// Minimal RFC-4180-style CSV parser: quoted fields, escaped quotes,
/// embedded commas/newlines, CRLF or LF endings, optional BOM.
List<List<String>> parseCsvRecords(String input) {
  final text = input.startsWith('\uFEFF') ? input.substring(1) : input;
  final records = <List<String>>[];
  var record = <String>[];
  final field = StringBuffer();
  var inQuotes = false;

  void endField() {
    record.add(field.toString());
    field.clear();
  }

  void endRecord() {
    endField();
    records.add(record);
    record = <String>[];
  }

  var i = 0;
  while (i < text.length) {
    final c = text[i];
    if (inQuotes) {
      if (c == '"') {
        if (i + 1 < text.length && text[i + 1] == '"') {
          field.write('"');
          i += 2;
        } else {
          inQuotes = false;
          i++;
        }
      } else {
        field.write(c);
        i++;
      }
    } else if (c == '"' && field.toString().trim().isEmpty) {
      // Tolerate padding before an opening quote (hand-edited CSVs).
      field.clear();
      inQuotes = true;
      i++;
    } else if (c == ',') {
      endField();
      i++;
    } else if (c == '\r') {
      if (i + 1 < text.length && text[i + 1] == '\n') i++;
      endRecord();
      i++;
    } else if (c == '\n') {
      endRecord();
      i++;
    } else {
      field.write(c);
      i++;
    }
  }
  if (field.isNotEmpty || record.isNotEmpty) endRecord();
  return records;
}

int? _parseWholeNumber(String raw, String label, List<String> errors) {
  final text = raw.trim().replaceAll(',', '');
  if (text.isEmpty) return null;
  final value = num.tryParse(text);
  if (value == null || value != value.roundToDouble()) {
    errors.add('$label must be a whole number.');
    return null;
  }
  return value.toInt();
}

String _normalizeHeader(String header) =>
    header.trim().toLowerCase().replaceAll(' ', '_');

const _headerAliases = {
  'id': 'product_id',
  'buy_price': 'buying_price',
  'buy': 'buying_price',
  'cost': 'buying_price',
  'sell_price': 'selling_price',
  'price': 'selling_price',
  'sell': 'selling_price',
  'qty': 'quantity',
  'threshold': 'low_stock_threshold',
  'low_stock': 'low_stock_threshold',
  'target': 'target_stock_level',
  'target_stock': 'target_stock_level',
};

ProductCsvParseResult parseProductsCsv(String text) {
  final records = parseCsvRecords(text);
  if (records.isEmpty) {
    return const ProductCsvParseResult(
        rows: [], headerErrors: ['The file is empty.']);
  }
  final headerErrors = <String>[];
  final columns = <String, int>{};
  final headers = records.first;
  for (var i = 0; i < headers.length; i++) {
    final normalized = _normalizeHeader(headers[i]);
    final canonical = _headerAliases[normalized] ?? normalized;
    if (columns.containsKey(canonical)) {
      headerErrors.add('Duplicate column: $canonical.');
    } else {
      columns[canonical] = i;
    }
  }
  if (!columns.containsKey('name')) {
    headerErrors.add('Missing required column: name.');
  }
  if (headerErrors.isNotEmpty) {
    return ProductCsvParseResult(rows: const [], headerErrors: headerErrors);
  }

  String cell(List<String> record, String column) {
    final index = columns[column];
    if (index == null || index >= record.length) return '';
    return record[index].trim();
  }

  final rows = <ProductImportRow>[];
  for (var r = 1; r < records.length; r++) {
    final record = records[r];
    if (record.every((c) => c.trim().isEmpty)) continue;
    final errors = <String>[];
    rows.add(ProductImportRow(
      line: r + 1,
      productId: cell(record, 'product_id'),
      name: cell(record, 'name'),
      buyingPrice: _parseWholeNumber(
          cell(record, 'buying_price'), 'Buying price', errors),
      sellingPrice: _parseWholeNumber(
          cell(record, 'selling_price'), 'Selling price', errors),
      quantity: _parseWholeNumber(cell(record, 'quantity'), 'Quantity', errors),
      lowStockThreshold: _parseWholeNumber(
          cell(record, 'low_stock_threshold'), 'Low-stock threshold', errors),
      targetStockLevel: _parseWholeNumber(
          cell(record, 'target_stock_level'), 'Target stock level', errors),
      sku: cell(record, 'sku'),
      barcode: cell(record, 'barcode'),
      category: cell(record, 'category'),
      errors: errors,
    ));
  }
  return ProductCsvParseResult(rows: rows, headerErrors: const []);
}

/// Validates [rows] against [existing] products and builds the products to
/// save. In [ProductImportMode.addNew], rows matching an existing product
/// (by product_id, SKU or barcode) are errors. In
/// [ProductImportMode.updateExisting], matched rows update that product
/// (blank cells keep the existing values; quantity is preserved by the
/// store) and unmatched rows are added. Rows with any error are reported
/// in [ProductImportPlan.invalidRows] and must not be saved.
ProductImportPlan planProductImport({
  required List<ProductImportRow> rows,
  required List<Product> existing,
  required ProductImportMode mode,
  required String Function() newId,
}) {
  final byId = {for (final p in existing) p.id: p};
  final bySku = <String, Product>{};
  final byBarcode = <String, Product>{};
  for (final p in existing) {
    final sku = p.sku?.trim().toLowerCase();
    if (sku != null && sku.isNotEmpty) bySku[sku] = p;
    final barcode = p.barcode?.trim().toLowerCase();
    if (barcode != null && barcode.isNotEmpty) byBarcode[barcode] = p;
  }

  Product? matchExisting(ProductImportRow row) {
    if (row.productId.isNotEmpty && byId.containsKey(row.productId)) {
      return byId[row.productId];
    }
    if (row.sku.isNotEmpty) {
      final byCode = bySku[row.sku.toLowerCase()];
      if (byCode != null) return byCode;
    }
    if (row.barcode.isNotEmpty) {
      final byCode = byBarcode[row.barcode.toLowerCase()];
      if (byCode != null) return byCode;
    }
    return null;
  }

  final valid = <ProductImportDecision>[];
  final invalidRows = <ProductImportInvalidRow>[];
  final seenIds = <String>{};
  final seenSkus = <String>{};
  final seenBarcodes = <String>{};

  void checkNotNegative(int? value, String label, List<String> errors) {
    if (value != null && value < 0) errors.add('$label cannot be negative.');
  }

  for (final row in rows) {
    final errors = <String>[...row.errors];
    final skuKey = row.sku.toLowerCase();
    final barcodeKey = row.barcode.toLowerCase();
    if (row.productId.isNotEmpty && !seenIds.add(row.productId)) {
      errors.add('Duplicate product_id in this file.');
    }
    if (skuKey.isNotEmpty && !seenSkus.add(skuKey)) {
      errors.add('Duplicate SKU in this file.');
    }
    if (barcodeKey.isNotEmpty && !seenBarcodes.add(barcodeKey)) {
      errors.add('Duplicate barcode in this file.');
    }
    if (row.sku.length > 64) errors.add('SKU is too long (max 64 characters).');
    if (row.barcode.length > 64) {
      errors.add('Barcode is too long (max 64 characters).');
    }
    if (row.category.length > 64) {
      errors.add('Category is too long (max 64 characters).');
    }
    checkNotNegative(row.buyingPrice, 'Buying price', errors);
    checkNotNegative(row.sellingPrice, 'Selling price', errors);
    checkNotNegative(row.quantity, 'Quantity', errors);
    checkNotNegative(row.lowStockThreshold, 'Low-stock threshold', errors);
    checkNotNegative(row.targetStockLevel, 'Target stock level', errors);

    final matched = matchExisting(row);
    final isUpdate =
        matched != null && mode == ProductImportMode.updateExisting;
    if (matched != null && mode == ProductImportMode.addNew) {
      errors.add('This product already exists — switch to '
          '"Update existing" to change it.');
    }

    final threshold =
        row.lowStockThreshold ?? (isUpdate ? matched.lowStockThreshold : 5);
    final target = row.targetStockLevel ??
        (isUpdate
            ? matched.targetStockLevel
            : (threshold > 0 ? 2 * threshold : 1));
    if (target != null && target <= threshold) {
      errors.add('Target stock level must be greater than the '
          'low-stock threshold.');
    }
    final name =
        row.name.isNotEmpty ? row.name : (isUpdate ? matched.name : '');
    if (name.isEmpty) errors.add('Name is required.');

    if (errors.isNotEmpty) {
      invalidRows.add(ProductImportInvalidRow(row: row, errors: errors));
      continue;
    }

    final product = Product(
      id: isUpdate
          ? matched.id
          : (row.productId.isNotEmpty ? row.productId : newId()),
      name: name,
      buyingPrice: row.buyingPrice ?? (isUpdate ? matched.buyingPrice : 0),
      sellingPrice: row.sellingPrice ?? (isUpdate ? matched.sellingPrice : 0),
      quantity: row.quantity ?? (isUpdate ? matched.quantity : 0),
      lowStockThreshold: threshold,
      targetStockLevel: target,
      sku: row.sku.isEmpty ? (isUpdate ? matched.sku : null) : row.sku,
      barcode: row.barcode.isEmpty
          ? (isUpdate ? matched.barcode : null)
          : row.barcode,
      category: row.category.isEmpty
          ? (isUpdate ? matched.category : null)
          : row.category,
    );
    valid.add(
        ProductImportDecision(row: row, product: product, isUpdate: isUpdate));
  }

  return ProductImportPlan(
      valid: valid, invalidRows: invalidRows, headerErrors: const []);
}
