enum Belt {
  white('White', 0xffe7e4dc),
  juniorYellow('Junior Yellow', 0xffffd85b),
  seniorYellow('Senior Yellow', 0xffe9af24),
  orange('Orange', 0xffea8128),
  green('Green', 0xff43885a),
  blue('Blue', 0xff4277b7),
  brown('Brown', 0xff804b35),
  black('Black', 0xff222c27);

  const Belt(this.label, this.color);
  final String label;
  final int color;

  static Belt? fromValue(Object? value) {
    if (value == null) return white;
    for (final belt in values) {
      if (belt.name == value) return belt;
    }
    return null;
  }

  Belt? get next => this == black ? null : values[index + 1];
}
