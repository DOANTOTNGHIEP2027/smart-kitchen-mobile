import 'dart:async';

import 'package:mobx/mobx.dart';

/// Thời gian một banner cảnh báo tạm (thao tác vừa bị từ chối, giá vừa mất...)
/// còn hiện trước khi tự ẩn. Banner trạng thái (tải lỗi trên dữ liệu cũ...)
/// không dùng cái này.
const Duration kTransientWarningDuration = Duration(seconds: 3);

/// Đồng hồ tự ẩn 1 cảnh báo tạm: mỗi lần cảnh báo được đặt lại thì đếm lại
/// từ đầu; hết giờ thì chạy [clear] trong `runInAction`.
class TransientWarningTimer {
  Timer? _timer;

  bool get isActive => _timer?.isActive ?? false;

  void restart(void Function() clear) {
    _timer?.cancel();
    _timer = Timer(kTransientWarningDuration, () {
      _timer = null;
      runInAction(clear);
    });
  }

  void cancel() {
    _timer?.cancel();
    _timer = null;
  }
}
