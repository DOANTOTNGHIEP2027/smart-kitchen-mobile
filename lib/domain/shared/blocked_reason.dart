/// Mã kỹ thuật kèm trong ngoặc mà BE cũ từng nối vào lý do chặn, ví dụ
/// `(allergen_derivation=UNVERIFIED)`.
final RegExp _technicalSuffix = RegExp(r'\s*\([a-z_]+=[^)]*\)');

/// Lý do chặn ứng viên dạng hiển thị cho người dùng: bỏ mã kỹ thuật, trả
/// `null` khi rỗng để nơi gọi dùng câu mặc định.
String? displayBlockedReason(String? raw) {
  final cleaned = raw?.replaceAll(_technicalSuffix, '').trim();
  return cleaned == null || cleaned.isEmpty ? null : cleaned;
}
