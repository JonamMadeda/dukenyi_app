import 'package:material_ui/material_ui.dart';

/// Global control sizes: the single reference every button, field,
/// chip and filter draws its height from (via DukenyiTheme), so
/// controls look the same on every page and section.
abstract final class DukenyiSizes {
  /// Standard height for page-level buttons (filled/outlined/text),
  /// segmented buttons, filter/sort buttons and control strips.
  static const buttonHeight = 48.0;

  /// Dense height reserved for actions inside table rows, where a
  /// full-size button would crowd the row.
  static const denseButtonHeight = 36.0;

  /// Standard height of labelled form fields and dropdowns (the
  /// global non-dense input decoration; measured 55-56).
  static const fieldHeight = 56.0;

  /// Height of hint-only search fields (dense decoration), matched
  /// to the button beside them where they sit in a row.
  static const searchFieldHeight = 48.0;

  /// Visual height of chips (choice/filter/action).
  static const chipHeight = 36.0;

  /// Standard icon-button tap size.
  static const iconButtonSize = 48.0;

  /// Corner radius shared by input fields.
  static const fieldRadius = 16.0;

  /// Content padding for dense search fields (yields the
  /// [searchFieldHeight] above with the standard text styles).
  static const searchFieldPadding =
      EdgeInsets.symmetric(horizontal: 16, vertical: 12);
}
