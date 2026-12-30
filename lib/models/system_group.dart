enum SystemGroup {
  clothes('clothes', false),
  footwear('footwear', false),
  accessories('accessories', false),
  bags('bags', false),
  fragrances('fragrances', false),
  cosmetics('cosmetics', false),
  hair('hair', true),
  nails('nails', true),
  makeup('makeup', true),
  beard('beard', true);

  const SystemGroup(this.id, this.isStyle);

  final String id;
  final bool isStyle;

  bool get isItem => !isStyle;

  static SystemGroup fromId(String id) {
    for (final group in values) {
      if (group.id == id) {
        return group;
      }
    }

    throw StateError('Unknown system group ID: $id');
  }
}
