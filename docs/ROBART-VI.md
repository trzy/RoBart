# RoBart trên iPhone · bản thử nghiệm LAN

Giữ kiến trúc [RoBart](https://github.com/trzy/RoBart), iPhone Pro có LiDAR và Feather nRF52. Các thay đổi dựa trên ý tưởng phân tách quyền điều khiển và giám sát từ [Ohmni](https://github.com/supe-log/ohmni), viết riêng cho RoBart. Không cần ROS, Android hay máy chủ điều khiển. Giữ giấy phép GPL của RoBart.

**Chỉ thử trên giá cố định với bánh cách mặt đất.** Chưa đo độ trễ, quán tính, quãng đường dừng hoặc xác minh trạng thái chân STOP trên phần cứng của bạn. Lệnh phần mềm đưa ga về 0, bật STOP và nhả BRAKE. Cần có phương tiện ngắt nguồn độc lập. Không dùng để chở người hoặc chạy tự do.

## Thiết lập

1. Theo [README gốc](../README.md) để chuẩn bị board, thư viện Arduino, dự án Xcode và ký ứng dụng. Dùng firmware và app từ cùng commit. Khi chưa cấp nguồn động lực, kiểm tra chân điều khiển và chiều quay theo sơ đồ phần cứng thực tế.
2. Mở dự án trong ios/RoBart. Chọn vai trò robot trên iPhone có scene depth. Đặt máy nằm ngang, hướng camera sau về phía trước. Cho phép camera, Bluetooth và mạng cục bộ. Ứng dụng khởi động ở trạng thái khóa.
3. Trên máy điều khiển, từ thư mục gốc chạy `python3 -m http.server 8080 --bind 127.0.0.1 --directory docs/teleop`. Truy cập [trang LAN](http://127.0.0.1:8080/RoBartLAN.html). Máy điều khiển và iPhone cần ở cùng mạng riêng, cho phép kết nối ngang hàng.
4. Trên iPhone chọn **WebRTC**. Trên trình duyệt chọn **Tạo mã mời**. Chuyển nguyên văn mã gửi tới ô nhận iPhone qua kênh riêng đã xác minh, nhấn **Xác nhận**. Chuyển mã trả lời từ iPhone về ô nhận trình duyệt và xác nhận. Mã chứa thông tin kết nối, tránh đăng công khai. Không dùng mạng hoặc thiết bị không tin cậy.
5. Khi đã thấy ảnh, thả hết các nút rồi chọn **Mở khóa web** trên iPhone. Giữ nút tiến hoặc xoay. Thả để dừng. **DỪNG VÀ KHÓA** yêu cầu mở khóa lại trên điện thoại. Đóng bảng WebRTC để kết thúc chia sẻ ảnh. Dừng motor không tắt camera.
6. Chế độ **Mở iOS / AI** cấp quyền riêng cho lệnh cục bộ, bao gồm agent hiện có. Dừng và hủy tác vụ trước khi đổi chế độ. Chỉ mở lại sau khi xác nhận không còn tác vụ chờ. Không có khóa xác thực BLE bổ sung trong bản này.

## Giới hạn cài sẵn cho thử nghiệm

| Vị trí | Hành vi |
|---|---|
| Feather | Watchdog 350 ms từ lệnh motor hợp lệ, cắt khi mất BLE. Từ chối ga ngoài ±0,10 hoặc không hữu hạn. Bỏ qua chỉnh PWM và watchdog từ xa. |
| iOS | Khóa sau 15 giây mỗi lần mở, khi mất kết nối, app mất trạng thái hoạt động hoặc dữ liệu ARKit cũ. Kiểm tra hạn lệnh mỗi 50 ms. |
| ARKit | Yêu cầu tracking bình thường, mẫu mới dưới 150 ms, tối thiểu 80% mẫu sâu hợp lệ trong vùng trung tâm. Chặn nếu có mẫu gần hơn 0,75 m, tốc độ ước tính đạt 0,35 m/s hoặc ra ngoài bán kính 1,5 m tính từ khi mở khóa. |
| Điều khiển | Ga web 0,01. Lệnh ga trực tiếp cần làm mới trong 250 ms. Nút thủ công cũ chỉ gửi một lần sẽ hết hạn. PID mục tiêu cập nhật theo khung hình. |
| WebRTC | DataChannel truyền JPEG rộng tối đa 480 px, khoảng cách giữa hai lần gửi ít nhất 90 ms. Điện thoại đối chiếu mã từng ảnh và tuổi dưới 200 ms. Không truyền âm thanh, không có STUN/TURN hoặc hỗ trợ Internet. |

Các ngưỡng là tham số thử nghiệm, chưa hiệu chuẩn. Thời hạn lệnh không phải thời gian dừng cơ học. Camera có điểm mù ở hai bên, phía sau, sát sàn và bậc thang. Bộ kiểm tra độ sâu không bảo đảm tránh va chạm. Tốc độ ARKit là ước lượng theo chuyển động điện thoại. Vùng cấm dạng tròn trong HoverboardController.exclusions mặc định rỗng, dùng tọa độ XZ của phiên AR hiện tại và bán kính đã cộng biên. Khi robot chạm vùng, ứng dụng khóa thay vì tự đi vòng. Không mang tọa độ qua phiên AR khác.

## Điều hướng

GridPlan.hpp dùng bảng tổng tích lũy và tìm kiếm theo chiều rộng bốn hướng. Kiểm tra khoảng trống theo bán kính nửa đường chéo khung, loại ô sát mép, nén đoạn thẳng. NavigateToGoal tính lại bản đồ sau từng chặng, tối đa 24 chặng. Các lệnh đi thẳng của agent vẫn có thể bỏ qua bộ lập đường nhưng đi qua giới hạn đầu ra motor.

Để thử tìm biên, truyền goal bằng grid.size() cho robart::route với các ô free, obstacle, forbidden và unseen. Kết quả kết thúc ở ô quan sát được tiếp giáp vùng chưa biết sau khi tính khoảng trống. Bản đồ nhị phân hiện tại chưa có mặt nạ quan sát độc lập. Không tự động khởi chạy khám phá trên robot. Cần tích lũy tia nhìn ARKit và kiểm tra độ tin cậy trước khi bật chức năng này.

Kênh TCP gỡ lỗi và lệnh qua anchor cũ tắt mặc định. Gói ga từ thiết bị ngang hàng cũ chỉ được phép yêu cầu dừng. Không dùng hướng dẫn gỡ lỗi cũ để điều khiển bản này. Không có odometry bánh hoặc phát hiện trượt.

## Kiểm thử từ thư mục gốc

```sh
c++ -std=c++17 -O2 tests/bench.cpp -o /tmp/robart-bench && /tmp/robart-bench
node tests/channel.cjs
swiftc ios/RoBart/RoBart/Hoverboard/PID.swift tests/PIDTests.swift -o /tmp/robart-pid && /tmp/robart-pid
python3 -m pip install playwright
python3 -m playwright install chromium
python3 tests/teleop.py
```

Hai bài đầu kiểm tra thuật toán C++ và JavaScript với kênh giả lập. Bài Swift cần Swift toolchain. Playwright dùng hai trang Chromium và giả lập cầu nối iOS. Trước khi hợp nhất, build Xcode trên máy Mac và biên dịch sketch cho Feather thực tế. Trên giá thử, ghi thời điểm nhận lệnh và trạng thái chân STOP khi thả tay, tắt tab, mất Wi-Fi, mất BLE, che camera, đưa app về nền và bật lại. Kiểm tra không tự chạy lại khi kết nối phục hồi. Đối chiếu tín hiệu điện với thời gian bánh quay dừng thực tế.
