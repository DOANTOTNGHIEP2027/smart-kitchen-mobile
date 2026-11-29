/// Mã kỹ thuật kèm trong ngoặc mà BE cũ từng nối vào lý do chặn, ví dụ
/// `(allergen_derivation=UNVERIFIED)`.
final RegExp _technicalSuffix = RegExp(r'\s*\([a-z_]+=[^)]*\)');

/// Tiền tố BE (`SelectionEngine`) dùng khi chặn vì dị ứng; sau đó là tên
/// allergen gốc (tiếng Anh, theo bảng `allergens`) nối bằng ", ".
const String _allergenViolationPrefix = 'Vi phạm dị ứng: ';

/// Lý do chặn ứng viên dạng hiển thị cho người dùng: bỏ mã kỹ thuật, trả
/// `null` khi rỗng để nơi gọi dùng câu mặc định.
///
/// [allergenName] dịch từng tên allergen sau [_allergenViolationPrefix] sang
/// ngôn ngữ giao diện (thường là `allergenLabel`).
String? displayBlockedReason(
  String? raw, {
  String Function(String name)? allergenName,
}) {
  final cleaned = raw?.replaceAll(_technicalSuffix, '').trim();
  if (cleaned == null || cleaned.isEmpty) return null;
  if (allergenName == null || !cleaned.startsWith(_allergenViolationPrefix)) {
    return cleaned;
  }
  final names = cleaned
      .substring(_allergenViolationPrefix.length)
      .split(',')
      .map((n) => n.trim())
      .where((n) => n.isNotEmpty)
      .map(allergenName);
  return '$_allergenViolationPrefix${names.join(', ')}';
}
