import 'food_category.dart';

typedef IngredientCategoryHint = ({String name, String? category});

/// Gán một nhãn trong bộ FoodCategory hiện có cho dòng chuyển sang Đi chợ.
/// Không đổi danh mục của mặt hàng đã lưu, không dùng suy đoán này cho dị ứng.
FoodCategory resolveIngredientCategory(
  String name, {
  String? category,
  Iterable<IngredientCategoryHint> knownItems = const [],
}) {
  final supplied = ingredientCategoryFromLabel(category);
  if (supplied != null) return supplied;

  final key = _nameKey(name);
  final inherited = <FoodCategory>{
    for (final item in knownItems)
      if (_nameKey(item.name) == key)
        if (ingredientCategoryFromLabel(item.category) case final value?)
          if (value != FoodCategory.other) value,
  };
  if (inherited.length == 1) return inherited.single;
  // Các lô cùng tên có danh mục khác nhau: không tự chọn một lô thắng.
  if (inherited.length > 1) return FoodCategory.other;

  final words = key
      .split(RegExp(r'[^\p{L}\p{M}\p{N}]+', unicode: true))
      .where((word) => word.isNotEmpty)
      .toList(growable: false);
  int indexOf(String phrase) {
    final parts = phrase.split(' ');
    for (var start = 0; start + parts.length <= words.length; start++) {
      var matches = true;
      for (var i = 0; i < parts.length; i++) {
        if (words[start + i] != parts[i]) {
          matches = false;
          break;
        }
      }
      if (matches) return start;
    }
    return -1;
  }

  // Tên thực phẩm cụ thể phải đứng trước những từ trùng tên thịt/cá.
  if (words.isNotEmpty && words.first == 'nấm') {
    return FoodCategory.vegetables;
  }
  if (indexOf('chay') >= 0 &&
      [..._meatWords, ..._seafoodWords].any((word) => indexOf(word) >= 0)) {
    return FoodCategory.other;
  }
  // Từ chỉ thực phẩm đứng trước được ưu tiên; cụm cụ thể thắng từ chung:
  // rau diếp cá → Rau củ, cà phê → Đồ uống, bột ngọt → Gia vị.
  var result = FoodCategory.other;
  var bestIndex = words.length;
  var bestLength = 0;
  for (final rule in _rules.entries) {
    for (final phrase in rule.value) {
      final index = indexOf(phrase);
      final length = phrase.split(' ').length;
      if (index >= 0 &&
          (index < bestIndex || (index == bestIndex && length > bestLength))) {
        bestIndex = index;
        bestLength = length;
        result = rule.key;
      }
    }
  }
  return result;
}

String _nameKey(String value) =>
    value.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

/// Chỉ nhận nhãn thuộc bộ danh mục hiện có, không đoán từ tên nguyên liệu.
FoodCategory? ingredientCategoryFromLabel(String? raw) {
  final key = raw?.trim().toLowerCase();
  for (final category in FoodCategory.values) {
    if (category.label.toLowerCase() == key) return category;
  }
  return null;
}

const _meatWords = [
  'thịt',
  'gà',
  'bò',
  'heo',
  'lợn',
  'vịt',
  'sườn',
  'chả',
  'nem',
];

const _seafoodWords = [
  'cá',
  'tôm',
  'mực',
  'cua',
  'ghẹ',
  'nghêu',
  'ngao',
  'sò',
  'hến',
  'ốc',
  'hàu',
  'tép',
  'bạch tuộc',
];

// Khớp nguyên từ/cụm từ. Không đổi bộ 9 nhãn.
const _rules = <FoodCategory, List<String>>{
  FoodCategory.drinks: [
    'cà phê',
    'trà',
    'nước ngọt',
    'nước suối',
    'nước khoáng',
    'nước ép',
    'nước dừa',
    'bia',
    'rượu',
    'soda',
  ],
  FoodCategory.spices: [
    'muối',
    'đường',
    'nước mắm',
    'tiêu',
    'hạt tiêu',
    'bột ngọt',
    'hạt nêm',
    'dầu',
    'nước tương',
    'xì dầu',
    'giấm',
    'dầu hào',
    'tương ớt',
    'tương cà',
    'mắm',
  ],
  FoodCategory.eggsDairy: [
    'trứng',
    'sữa',
    'phô mai',
    'bơ lạt',
    'bơ mặn',
    'bơ thực vật',
    'yaourt',
    'whipping',
    'kem sữa',
  ],
  FoodCategory.seafood: _seafoodWords,
  FoodCategory.meat: [
    ..._meatWords,
    'ba chỉ',
    'ba rọi',
    'bắp bò',
    'bắp giò',
    'xúc xích',
    'ngan',
    'ngỗng',
    'chim cút',
    'bồ câu',
  ],
  FoodCategory.dryGoods: [
    'gạo',
    'nếp',
    'bún',
    'miến',
    'phở',
    'mì',
    'bánh',
    'bột',
    'yến mạch',
    'hạt',
    'đậu phộng',
    'đậu đỏ',
    'đậu xanh',
    'đậu đen',
    'đậu nành',
    'lạc',
    'mè',
    'vừng',
    'hạnh nhân',
    'óc chó',
  ],
  FoodCategory.vegetables: [
    'rau',
    'cà',
    'khoai',
    'hành',
    'tỏi',
    'ớt',
    'bí',
    'củ',
    'đậu',
    'cải',
    'nấm',
    'giá',
    'xà lách',
    'bắp',
    'gừng',
    'sả',
    'dưa leo',
  ],
  FoodCategory.fruits: [
    'chuối',
    'xoài',
    'cam',
    'táo',
    'nho',
    'dưa',
    'ổi',
    'đu đủ',
    'thanh long',
    'dứa',
    'thơm',
    'chanh',
    'bưởi',
    'mít',
    'sầu riêng',
    'nhãn',
    'vải',
    'quả bơ',
    'trái bơ',
  ],
};
