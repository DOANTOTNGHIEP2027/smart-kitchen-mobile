# Tổng quan nghiệp vụ và kỹ thuật — Smart Kitchen Mobile

> **Ngày đối chiếu:** 30/11/2026.  
> **Mã nguồn khảo sát:** `smart-kitchen-mobile`, nhánh `quangdv-feature1`, commit `ef33a60`.  
> **Tài liệu đối chiếu:** thư mục `../ai-native`.  
> **Góc nhìn:** phân tích nghiệp vụ như BA, tập trung vào những gì frontend hiện thực và cách frontend phối hợp với backend/AI.

Báo cáo trả lời hai câu hỏi: **Ứng dụng đang giúp người dùng làm gì, theo những quy tắc nào?** và **Mỗi nghiệp vụ được xử lý bằng kỹ thuật gì, vì sao kỹ thuật đó phù hợp?**

“Đã có” trong báo cáo nghĩa là đã tìm thấy mã xử lý và đường vào giao diện tương ứng trong bản mã nguồn được khảo sát; không đồng nghĩa đã kiểm thử thành công trên hệ thống đang triển khai. Các phần chỉ có lớp xử lý, chỉ có thiết kế hoặc còn phụ thuộc cấu hình được ghi riêng. Các lý do lựa chọn dưới đây là phân tích về tính phù hợp với bài toán, không mặc nhiên là phát biểu của tác giả mã nguồn.

**Cách đối chiếu:** đọc route/binding → màn hình → store/model → API/lưu trữ → các ca kiểm thử liên quan, sau đó so với thiết kế và contract. Khi tài liệu cũ khác code, báo cáo mô tả code hiện tại và nêu khác biệt. Không sửa mã nguồn, không chạy ứng dụng hoặc bộ kiểm thử trong lần lập báo cáo này.

**Mục lục**

- [Phần I — Nghiệp vụ và tính năng](#phan-i)
  - [Bức tranh sản phẩm, tác nhân và dữ liệu](#buc-tranh)
  - [13 nhóm nghiệp vụ](#nhom-nghiep-vu)
  - [Kịch bản liên thông](#kich-ban)
  - [Ranh giới chức năng hiện tại](#ranh-gioi)
- [Phần II — Kỹ thuật theo từng nghiệp vụ](#phan-ii)
  - [Kiến trúc và công nghệ nền](#kien-truc)
  - [Ánh xạ nghiệp vụ — kỹ thuật](#anh-xa)
  - [Offline, đồng bộ và chống ghi trùng](#dong-bo)
  - [AI trên thiết bị và giới hạn triển khai](#ai-thiet-bi)
  - [Căn cứ kiểm chứng và thuật ngữ](#kiem-chung)

<a id="phan-i"></a>
## PHẦN I. NGHIỆP VỤ VÀ TÍNH NĂNG ĐANG CÓ

<a id="buc-tranh"></a>
### 1. Bức tranh sản phẩm

Smart Kitchen quản lý hoạt động bếp ăn theo **hộ gia đình**, kết nối việc quyết định ăn gì với thực phẩm đang có, người tham gia bữa ăn, đồ cần mua, quá trình nấu và kết quả ăn uống/chi tiêu.

Giá trị chính nằm ở sự liên thông: chọn món làm phát sinh nhu cầu nguyên liệu; đồ thiếu chuyển sang danh sách đi chợ; đồ đã mua được kiểm tra trước khi nhập kho; hoàn thành nấu làm thay đổi tồn kho; nhật ký ăn và dữ liệu mua/bỏ thực phẩm cung cấp đầu vào cho phần tổng kết.

```mermaid
flowchart LR
    A["Gia đình và hồ sơ ăn uống"] --> B["Thực đơn và người tham gia"]
    C["Kho thực phẩm"] --> B
    B --> D["Nguyên liệu thiếu / Đi chợ"]
    D --> E["Đã mua / Xem lại / Cất vào kho"]
    E --> C
    B --> F["Nấu theo công thức"]
    F -->|"Hoàn thành: backend trừ kho"| C
    G["Nhật ký ăn thực tế"] --> H["Dinh dưỡng và tổng kết"]
    D -->|"Giá mua đã ghi nhận"| H
    C -->|"Thông tin thực phẩm bị bỏ"| H
    H -->|"Thông tin để điều chỉnh"| B
```

**Lưu ý về ý nghĩa dữ liệu:** lên kế hoạch một món, nấu xong một món và một người đã ăn món đó là các sự kiện khác nhau. Không lấy toàn bộ thực đơn gia đình làm lượng calo đã ăn của một cá nhân.

Ứng dụng có năm tab chính: **Trang chủ — Kho — Thực đơn — Đi chợ — Cá nhân**. Trang chủ hiển thị bữa sắp tới và các lối vào chức năng; trợ lý bếp có nút mở từ khung ứng dụng. Khi đổi tab, ứng dụng giữ các màn trong `IndexedStack` để bảo toàn trạng thái giao diện.

**Căn cứ:** [khung ứng dụng](lib/scenes/shell/app_shell_scene.dart), [bữa sắp tới](lib/scenes/home/stores/home_store.dart), [đăng ký màn hình](lib/routing/app_pages.dart).

### 2. Tác nhân, quyền và khái niệm cần thống nhất

| Tác nhân/khái niệm | Ý nghĩa nghiệp vụ |
|---|---|
| Người chưa đăng nhập | Đăng ký/đăng nhập hoặc xem lời mời để tham gia gia đình. |
| Chủ nhà — `OWNER` | Quản lý thành viên, lời mời, vai trò, ngân sách và gói của gia đình; có quyền quản trị người phụ thuộc. |
| Thành viên — `MEMBER` | Tham gia các hoạt động bếp; quản lý hồ sơ cá nhân; có thể làm người giám hộ cho người phụ thuộc. Quyền cuối cùng do backend kiểm tra theo từng API. |
| Người xem từ xa — `REMOTE_VIEWER` | Vai trò bị hạn chế các thao tác quản lý. Ví dụ frontend không cho thêm người phụ thuộc; quy tắc xác nhận ăn của server loại vai trò này khỏi quyền chỉnh sửa. Không nên suy rằng mọi màn hình đều áp dụng cùng một bộ nút chỉ đọc. |
| Tài khoản khách — guest profile | Người tham gia qua lời mời khi chưa có tài khoản đầy đủ; có thể bổ sung email/mật khẩu và xác thực để nâng cấp hồ sơ. Đây là trạng thái tài khoản, không phải khách ăn cùng. |
| Người phụ thuộc — dependent | Hồ sơ của người không cần tự đăng nhập, chẳng hạn trẻ nhỏ, do người có quyền quản lý thay. Có thông tin dị ứng/chế độ ăn và người giám hộ. |
| Khách ăn cùng — guest diner | Người được bổ sung vào bối cảnh bữa ăn để tính người ăn và ràng buộc ăn uống; không tự động trở thành thành viên gia đình. |
| Backend và dịch vụ AI | Backend quyết định quyền, dữ liệu dùng chung và giao dịch; AI cung cấp gợi ý/ước tính. Frontend trình bày kết quả và thu nhận xác nhận của người dùng. |

Mô hình dữ liệu nghiệp vụ quan trọng:

| Đối tượng | Cách hiểu đơn giản |
|---|---|
| Household | Không gian dùng chung của một gia đình. |
| Meal plan → slot → dish → recipe | Kế hoạch tuần → một bữa cụ thể → một món trong bữa → công thức được chọn. **Một bữa có thể có nhiều món.** |
| Inventory item | Một bản ghi/lô thực phẩm, có lượng, đơn vị và hạn dùng riêng. Hai lần mua cùng tên không nhất thiết là một lô. |
| Shopping item | Một dòng cần mua, có trạng thái mua, người được giao, giá và liên kết món thực đơn nếu có. |
| Cooking session | Một lần thực hiện nấu, có trạng thái đang nấu/hoàn thành/bỏ dở. |
| Meal log | Bản ghi ăn uống của một người; là nguồn chính cho thống kê calo cá nhân. |

**Căn cứ:** [quyền gia đình](lib/scenes/profile/stores/family_store.dart), [quyền người phụ thuộc](lib/scenes/profile/stores/dependent_store.dart), [mô hình thực đơn](lib/scenes/mealplan/domain/meal_plan_slot.dart).

<a id="nhom-nghiep-vu"></a>
### 3. Các nhóm nghiệp vụ

#### NV01. Tài khoản, xác thực và khôi phục truy cập

**Mục đích:** nhận diện đúng người dùng và duy trì phiên làm việc để truy cập dữ liệu gia đình.

**Chức năng và quy tắc hiện có:**

- Đăng ký bằng email, mật khẩu và họ tên; xác thực mã OTP sáu chữ số.
- Đăng nhập bằng email/mật khẩu; đăng nhập Google thông qua Firebase khi môi trường đã được cấu hình.
- Gửi lại OTP có thời gian chờ; frontend đang dùng mốc 60 giây cho luồng gửi lại.
- Quên mật khẩu: yêu cầu OTP → nhập OTP và mật khẩu mới → hoàn tất đặt lại mật khẩu.
- Nâng cấp tài khoản khách thành hồ sơ đầy đủ qua email/mật khẩu và OTP.
- Có xử lý đăng nhập bị giới hạn, thông tin không hợp lệ, phiên hết hạn và đăng xuất. Tầng xử lý hỗ trợ thu hồi phiên hiện tại hoặc tất cả thiết bị.

**Luồng minh họa:** người dùng đăng ký → nhập OTP → có phiên đăng nhập → nếu chưa có gia đình thì được dẫn sang bước tạo/tham gia nhà.

**Giá trị:** giảm cản trở khi bắt đầu sử dụng, đồng thời giữ dữ liệu gắn với đúng tài khoản. Google là một lựa chọn bổ sung; khi Firebase không khả dụng, bootstrap có nhánh tiếp tục chạy và luồng email vẫn có thể sử dụng với backend.

**Căn cứ:** [AuthStore](lib/scenes/auth/stores/auth_store.dart), [OTP](lib/scenes/auth/stores/otp_store.dart), [đặt lại mật khẩu](lib/scenes/auth/stores/password_reset_store.dart), [SessionStore](lib/stores/session_store.dart).

#### NV02. Tạo và quản lý không gian gia đình

**Mục đích:** nhiều người cùng sử dụng một nguồn dữ liệu bếp, thay vì mỗi người giữ một danh sách riêng.

**Chức năng và quy tắc hiện có:**

- Tạo nhà; tham gia bằng mã mời, QR hoặc đường dẫn mời; xem thông tin lời mời trước khi tham gia.
- Luồng tham gia kiểm tra mã không hợp lệ, nhà đã đầy và người dùng đã thuộc một nhà.
- Chủ nhà tạo lời mời, xem thành viên, xóa thành viên phù hợp điều kiện và đổi vai trò `MEMBER`/`REMOTE_VIEWER`.
- Frontend không cho chủ nhà xóa chính mình hoặc dòng thành viên mang vai trò chủ nhà trong luồng xóa này.
- Danh sách thành viên lấy từ cache khi mất mạng có nhãn dữ liệu cũ; các thao tác quản trị dựa trên dữ liệu đó bị hạn chế.
- Có gói `FREE`/`PREMIUM`; giới hạn ghế người xem từ xa được frontend hiển thị là 1/5. Backend mới là nơi quyết định việc vượt giới hạn.

**Luồng minh họa:** chủ nhà tạo QR → người thân quét → xem tên nhà → xác nhận tham gia → ứng dụng cập nhật ngữ cảnh gia đình cho các request tiếp theo.

**Giá trị:** phù hợp bài toán cộng tác trong gia đình, giảm mua trùng và giúp mọi người nhìn thấy cùng tình trạng bếp.

**Giới hạn cần nói đúng:** màn đổi gói hiện là **công tắc demo/QA**, có thông báo rõ trên giao diện; chưa phải nghiệp vụ mua gói, thanh toán hay gia hạn thuê bao.

**Căn cứ:** [tạo/tham gia nhà](lib/scenes/household/stores/household_store.dart), [FamilyStore](lib/scenes/profile/stores/family_store.dart), [giới hạn gói](lib/scenes/profile/domain/household_tier.dart), [màn đổi gói](lib/scenes/profile/tier_upgrade_screen.dart).

#### NV03. Hồ sơ cá nhân, ăn uống và người phụ thuộc

**Mục đích:** cung cấp đầu vào cá nhân hóa, đồng thời đưa cả người không tự dùng app vào việc lập bữa ăn.

**Chức năng và quy tắc hiện có:**

- Sửa tên, ảnh đại diện; nhập chiều cao, cân nặng, giới tính, ngày sinh, mức vận động, mục tiêu calo và chế độ ăn.
- Chọn dị ứng từ danh mục. Danh sách dị ứng rỗng được hiểu là **chưa ghi nhận**, không phải chứng minh người đó không có dị ứng.
- Chế độ ăn gồm không áp dụng chế độ riêng, keto, ăn chay, thuần chay, ăn cá, không gluten và chế độ dành cho người tiểu đường theo enum của hệ thống.
- Có gợi ý mục tiêu calo từ dữ liệu cơ thể/mức vận động; người dùng vẫn quyết định giá trị lưu. Đây là gợi ý theo công thức của ứng dụng.
- Thêm/xem người phụ thuộc; chủ nhà đổi người giám hộ hoặc xóa hồ sơ. Chủ nhà hoặc đúng người giám hộ còn hiệu lực được sửa hồ sơ sức khỏe của người phụ thuộc.
- Khi người giám hộ không còn hiệu lực, giao diện hiển thị trạng thái tương ứng; không tiếp tục suy quyền chỉ từ mã người giám hộ.

**Luồng minh họa:** người giám hộ khai báo bé dị ứng tôm → hồ sơ bé được đưa vào bối cảnh người ăn → gợi ý món và cảnh báo dị ứng có thêm dữ liệu để đối chiếu.

**Giá trị:** cá nhân hóa dựa trên dữ liệu có cấu trúc, thay vì người dùng phải nhắc lại yêu cầu trong từng lần hỏi AI.

**Căn cứ:** [ProfileStore](lib/scenes/profile/stores/profile_store.dart), [hồ sơ sức khỏe](lib/scenes/profile/domain/health_profile.dart), [gợi ý calo](lib/scenes/profile/domain/calorie_suggestion.dart), [DependentStore](lib/scenes/profile/stores/dependent_store.dart).

#### NV04. Quản lý kho thực phẩm và lãng phí

**Mục đích:** biết nhà còn gì, còn bao nhiêu và món nào cần dùng sớm.

**Chức năng và quy tắc hiện có:**

- Thêm/sửa/xóa thực phẩm; quản lý tên, danh mục, lượng, đơn vị, hạn dùng, ngưỡng tồn thấp và ghi chú.
- Tìm kiếm, lọc theo danh mục, sắp hết hạn hoặc tồn thấp; xem lịch sử thay đổi của một thực phẩm.
- Hạn dùng được phân biệt thành đã hết hạn, hết hạn hôm nay, sắp hết hạn trong tối đa ba ngày và các trường hợp còn lại. Không có hạn không đồng nghĩa còn an toàn vô thời hạn.
- Ghi nhận lý do giảm/xóa liên quan đến tiêu thụ hoặc lãng phí; có các nguyên nhân bỏ như mua dư, quên dùng, hỏng sớm.
- Các thao tác kho có lưu cục bộ và hàng đợi đồng bộ khi mất mạng. Người dùng cần phân biệt đã lưu ở máy với đã đồng bộ lên server.
- Nếu nhiều người sửa cùng một bản ghi, giao diện có cơ chế xử lý xung đột thay vì âm thầm ghi đè.

**Luồng minh họa:** nhập 1 kg thịt với hạn dùng cụ thể → trước hạn ba ngày được xếp vào nhóm cần chú ý → nấu/bỏ/sửa lượng làm cập nhật tồn và lịch sử.

**Giá trị:** giảm quên thực phẩm và tạo dữ liệu đầu vào cho lập thực đơn, đi chợ, tổng kết lãng phí.

**Phạm vi quét ảnh:** trong bản hiện tại, tab Kho có đường nhập tay và xem lịch sử. Lớp xử lý OCR nhập kho vẫn tồn tại nhưng chưa tìm thấy màn hình/binding tạo `OcrStore` trong luồng giao diện hiện tại. Không nên giới thiệu “chụp tủ lạnh để nhập kho” như một tính năng giao diện đã hoàn chỉnh. Quét hóa đơn từ tab Đi chợ là luồng riêng đã được nối, trình bày ở NV08.

**Căn cứ:** [InventoryStore](lib/scenes/inventory/stores/inventory_store.dart), [form kho](lib/scenes/inventory/stores/inventory_form_store.dart), [trạng thái hạn dùng](lib/scenes/inventory/domain/expiry_status.dart), [route kho](lib/scenes/inventory/inventory_routes.dart), [xử lý OCR còn trong mã nguồn](lib/scenes/inventory/ocr/stores/ocr_store.dart).

#### NV05. Tra cứu, lưu yêu thích và sử dụng công thức

**Mục đích:** giúp người dùng chủ động chọn món ngay cả khi không sử dụng gợi ý AI.

**Chức năng và quy tắc hiện có:**

- Xem danh sách công thức; tìm theo từ khóa; lọc chế độ ăn, độ khó và thời gian chuẩn bị tối đa.
- Xem nguyên liệu, bước thực hiện và dữ liệu dinh dưỡng nếu có; lưu/bỏ yêu thích và đánh giá công thức.
- Xem danh sách công thức yêu thích riêng.
- Chọn công thức để gán vào một món trong thực đơn hoặc bắt đầu nấu trực tiếp.
- Chọn số người ăn từ 1–50 khi backend cung cấp dữ liệu quy đổi khẩu phần. Frontend lấy lại lượng nguyên liệu đã quy đổi từ server.
- Chỉ mở nấu khi công thức có bước hướng dẫn. Món thực đơn đã nấu xong có kiểm tra để tránh tạo lại lần nấu cho chính món đó.

**Luồng minh họa:** tìm món chế biến nhanh → mở chi tiết → chọn bốn người ăn → xem lượng nguyên liệu tương ứng → lưu yêu thích hoặc bắt đầu nấu.

**Giá trị:** người dùng có quyền chủ động lựa chọn; danh mục công thức cũng là đường tiếp tục làm việc khi việc gợi ý AI gặp lỗi.

**Căn cứ:** [danh sách công thức](lib/scenes/recipe/stores/recipe_store.dart), [chi tiết công thức](lib/scenes/recipe/stores/recipe_detail_store.dart), [API công thức](lib/scenes/recipe/data/recipe_catalog_api.dart).

#### NV06. Lập thực đơn, xác nhận người ăn và gợi ý món

**Mục đích:** trả lời “bữa nào, ai ăn, ăn món gì, cần chuẩn bị bao nhiêu?”.

**Chức năng và quy tắc hiện có:**

- Xem kế hoạch theo tuần/ngày; một bữa có nhiều món. Có cấu hình mẫu bữa, tên và giờ, gồm bữa lặp mọi ngày hoặc bổ sung cho ngày cụ thể.
- Xác nhận **Có ăn / Không ăn / Chưa phản hồi** cho chính mình. Theo nghiệp vụ hiện hành, chưa phản hồi vẫn được tính là có ăn khi xác định người ăn.
- Thêm khách ăn cùng theo từng bữa; chọn người phụ thuộc/khách tham gia trong bối cảnh ghép bữa.
- Chọn công thức thủ công, nhận/tạo lại gợi ý cho từng món, hoặc yêu cầu AI ghép cả bữa. Cờ ghép bữa đang bật mặc định trong cấu hình frontend.
- Gợi ý bị đánh dấu `BLOCKED` không được chọn qua luồng nhận gợi ý. Có thể đọc lý do, nguyên liệu thiếu và thông tin giải thích do server cung cấp.
- Nhấn **Hoàn thành thêm món** để hoàn tất việc lựa chọn trong một bữa; luồng này còn đối chiếu đồ cần mua và cảnh báo dị ứng của người đã báo vắng.
- Món đang chọn và món đã chốt có nhãn khác nhau. Bữa bị server khóa hoặc kế hoạch đã `CONFIRMED` thì bị hạn chế chỉnh sửa.
- Có màn thống kê lặp món trong cửa sổ 7 hoặc 14 ngày để hỗ trợ thay đổi thực đơn.

**Quy tắc dị ứng cần trình bày chính xác:**

| Tình huống | Hành vi hiện tại |
|---|---|
| Gợi ý đã được suy dị ứng bằng luật nguyên liệu và không có tag | Banner dị ứng của gợi ý có thể được ẩn. Đây chỉ là trạng thái dữ liệu kiểm tra của hệ thống. |
| Có tag dị ứng đã được suy bằng luật | Hiện cảnh báo nêu chất gây dị ứng. |
| Dữ liệu chưa kiểm chứng, kể cả tag rỗng | Hiện cảnh báo chưa kiểm chứng; không suy thành “an toàn”. |
| Chọn công thức thủ công có xung đột | Có hộp thoại cảnh báo với lựa chọn Hủy/Tiếp tục. Không được mô tả mọi đường chọn món đều chặn tuyệt đối. |
| Người đã báo không ăn có dị ứng với món trong bữa | Có nhắc khi hoàn thành chọn món vì người đó vẫn có thể thay đổi ý định và ăn. |

**Chu kỳ tự động thuộc phía server, theo đặc tả mới:** 20:00 giờ Việt Nam mời xác nhận các bữa ngày mai; 00:00 chốt xác nhận và tự ghép các bữa đủ điều kiện còn trống. Frontend đã có popup lưu nhiều bữa và xử lý `editable=false`/lỗi bữa đóng. Báo cáo này không kiểm chứng việc các job server đang được bật ở môi trường triển khai.

**Luồng minh họa:** gia đình có ba thành viên, một người báo không ăn → ứng dụng hiển thị trạng thái người ăn → yêu cầu ghép bữa theo bối cảnh hiện tại → người dùng xem món, cảnh báo và đồ thiếu → hoàn thành chọn món → chuyển đồ cần mua sang Đi chợ.

**Giá trị:** tính người ăn sát hơn nhu cầu, giảm mua/nấu dư; kết hợp gợi ý tự động với quyền lựa chọn của người dùng.

**Cần phân biệt:** đây không còn là luồng “các thành viên bỏ phiếu để chọn món thắng cuộc” của thiết kế cũ. Ngoài ra, `confirm()` cho cả kế hoạch tuần còn ở store/API nhưng chưa thấy nút gọi trong các màn hiện tại; không đồng nhất nó với nút hoàn thành chọn món của một bữa.

**Căn cứ:** [thực đơn tuần](lib/scenes/mealplan/scenes/weekly_meal_plan_scene.dart), [chỉnh bữa](lib/scenes/mealplan/scenes/meal_slot_editor_scene.dart), [MealPlanStore](lib/scenes/mealplan/stores/meal_plan_store.dart), [ghép bữa](lib/scenes/mealplan/stores/meal_composition_store.dart), [popup xác nhận ăn](lib/scenes/mealplan/widgets/daily_attendance_sheet.dart), [cấu hình bữa](lib/scenes/planning/stores/meal_slot_store.dart), [đặc tả chu kỳ server](../ai-native/docs/design/backend-server/daily-attendance-auto-menu.md).

#### NV07. Đi chợ cộng tác và làm việc khi mất mạng

**Mục đích:** biến nhu cầu nguyên liệu thành danh sách mua chung, có phân công và ghi nhận thực tế.

**Chức năng và quy tắc hiện có:**

- Thêm dòng mua thủ công hoặc từ nguyên liệu thiếu của món; lưu nguồn món thực đơn để biết vì sao cần mua.
- Xem nhóm danh mục, trạng thái chưa mua/đã mua; sửa/xóa dòng, xử lý nhiều dòng và dọn danh sách theo các thao tác giao diện.
- Giao món cho thành viên; lọc việc của mình và hiển thị số lượng liên quan trên giao diện.
- Đánh dấu đã mua kèm giá VND tùy chọn. Giá chưa nhập khác với giá bằng 0.
- Thêm dòng và tick mua có hàng đợi offline. Dòng mới tạo chưa đồng bộ không được tick ngay; sửa/xóa/giao người mua đi qua luồng cần kết nối và dữ liệu phù hợp.
- Có thể sao chép toàn bộ danh sách thành văn bản. Tùy chọn chia sẻ link đang bị vô hiệu hóa.
- Khi món thực đơn đổi/xóa, việc đối chiếu danh sách mua giữ lại những dòng đã mua vì đó là sự kiện đã xảy ra ngoài thực tế.

**Tình huống đặc biệt — hai người cùng mua:** nếu thao tác “đã mua” khi offline bị xung đột với người khác mua trước, dòng bị xóa hoặc danh sách cũ đã đóng, app báo xung đột mua. Người dùng chọn đã lỡ mua hay chưa mua. Nếu đã lỡ mua, luồng tạo một dòng đã mua riêng để giữ thông tin lần mua thêm, rồi có thể cất vào kho; không sửa đè lần mua của người trước.

**Giá trị:** phản ánh thực tế đi chợ ở nơi mạng yếu, đồng thời tránh đánh mất thông tin tiền đã chi khi các thành viên thao tác đồng thời.

**Căn cứ:** [ShoppingStore](lib/scenes/shopping/stores/shopping_store.dart), [trạng thái dòng mua](lib/scenes/shopping/domain/shopping_item.dart), [xung đột mua](lib/scenes/shopping/data/shopping_conflict_api.dart), [chia sẻ văn bản](lib/scenes/shopping/widgets/share_export_sheet.dart), [đối chiếu thực đơn — đi chợ](lib/scenes/mealplan/domain/slot_shopping_plan.dart).

#### NV08. Quét hóa đơn và cất đồ đã mua vào kho

**Mục đích:** giảm nhập liệu sau khi mua và bảo đảm dữ liệu kho đúng với thực phẩm thực sự mang về.

**Luồng quét hóa đơn đã được nối từ Đi chợ:**

1. Chụp/chọn ảnh → nén ảnh → gửi yêu cầu quét.
2. Nhận hai nhóm: dòng khớp danh sách mua và dòng chưa khớp.
3. Với dòng khớp, người dùng chọn các dòng cần cập nhật; hệ thống tránh tick cùng một món nhiều lần khi nhiều dòng hóa đơn cùng khớp một món.
4. Với dòng chưa khớp, người dùng kiểm tra/sửa thông tin và có thể thêm vào kho. Thiếu lượng/đơn vị hợp lệ thì chưa được xác nhận.
5. Sau khi cập nhật nhóm khớp thành công, luồng giao diện chuyển sang bước cất vào kho.

**Luồng cất vào kho:** chọn đồ đã mua nhưng chưa nhập kho → xem lại lượng, đơn vị, hạn dùng → chọn các dòng cần cất → xác nhận → cập nhật danh sách mua và kho.

**Quy tắc chính:**

- **Đã mua không tự động đồng nghĩa đã vào kho.** Sau khi cất, dòng có dấu đã vào kho và không được tick đảo trạng thái mua như trước.
- Checkout cần mạng; gửi một lô với yêu cầu thành công toàn bộ hoặc không ghi lô đó theo contract backend.
- Nếu kho đã có cùng thực phẩm, preview có thể báo sẽ tạo lô mới; không tự gộp mất thông tin hạn dùng.
- Hạn được suy từ AI/lịch sử/danh mục vẫn là hạn **gợi ý**, người dùng có thể sửa.
- Đồ nhận diện/ghép từ hóa đơn cần được xem lại trước khi xác nhận; kết quả quét không tự thay thế quyết định của người dùng.

**Giá trị:** vừa giảm công gõ, vừa giữ bước kiểm tra cần thiết trước khi AI tác động đến lượng tồn kho.

**Căn cứ:** [ReceiptScanStore](lib/scenes/receipt/stores/receipt_scan_store.dart), [màn kết quả quét](lib/scenes/receipt/scenes/receipt_result_scene.dart), [ShoppingCheckoutStore](lib/scenes/shopping/stores/shopping_checkout_store.dart), [thiết kế checkout](../ai-native/docs/design/frontend/shopping-checkout-to-inventory.md).

#### NV09. Thực hiện nấu ăn theo phiên

**Mục đích:** đưa công thức vào quá trình nấu thực tế và liên kết kết quả với kho.

**Chức năng và quy tắc hiện có:**

- Bắt đầu từ công thức hoặc món trong thực đơn; xem từng bước, theo dõi tiến độ và đồng hồ của bước có thời lượng.
- Xem lại bước khác mà không mặc nhiên coi đã tiến đến bước đó; giữ màn hình sáng khi nấu.
- Lưu bước đang thực hiện theo tài khoản/nhà/phiên trên thiết bị để phục hồi khi mở lại phiên.
- Chỉnh số người ăn khi còn ở bước đầu, theo điều kiện của store; lượng quy đổi do backend trả về.
- Hoàn thành phiên: frontend gửi yêu cầu để backend xử lý kết thúc phiên và khấu trừ nguyên liệu. Frontend hiển thị kết quả trừ và thiếu hụt.
- Nếu kho không đủ, không tự gửi yêu cầu bỏ qua thiếu hụt. Người dùng chọn quay lại hoặc **hoàn tất dù thiếu**.
- Bỏ dở phiên cần xác nhận; theo contract, bỏ dở không trừ kho như hoàn thành.
- Món thực đơn đã hoàn thành nấu được đánh dấu để tránh nấu lặp cho cùng bản ghi món.

**Luồng minh họa:** chọn nấu món cho bốn người → đi qua từng bước → hoàn thành → server phát hiện thiếu một nguyên liệu → người dùng quyết định quay lại hoặc xác nhận hoàn tất dù thiếu → app hiển thị lượng đã trừ thực tế.

**Giá trị:** giảm thao tác ghi kho thủ công sau nấu, nhưng vẫn có điểm dừng khi sổ kho chưa khớp với thực tế.

**Căn cứ:** [CookingSessionStore](lib/scenes/cooking/stores/cooking_session_store.dart), [giao diện nấu](lib/scenes/cooking/scenes/cooking_session_scene.dart), [API phiên nấu](lib/scenes/cooking/data/cooking_session_api.dart), [contract thiết kế khấu trừ](../ai-native/docs/design/backend-server/cooking-session.md).

#### NV10. Trợ lý bếp theo ngữ cảnh

**Mục đích:** cho phép hỏi bằng ngôn ngữ tự nhiên về món ăn, kế hoạch và công việc đang nấu.

**Chức năng và quy tắc hiện có:**

- Ngữ cảnh toàn cục, lập kế hoạch và đang nấu. Khi nấu, câu hỏi có thể gắn với phiên và bước đang xem.
- Hiển thị câu trả lời, thẻ công thức, thực đơn gợi ý, nguyên liệu thay thế, nguyên liệu đã tính theo khẩu phần và nội dung cần hỏi lại tùy response.
- Có tiến trình chờ, thông báo xử lý lâu, lỗi/thử lại và mở lại lịch sử phiên toàn cục gần đây.
- Đề xuất ghi như thêm món vào thực đơn hoặc thêm đồ đi chợ được biểu diễn thành thẻ hành động. **Chỉ khi người dùng xác nhận mới gọi API thực thi.** Có thể từ chối; đề xuất hết hạn không tiếp tục được trình bày như một lựa chọn còn hiệu lực.
- Cần mạng để hỏi mới. Nội dung đã tải có thể tiếp tục hiển thị trong phiên khi offline.
- Hiện là hội thoại bằng chữ; không có luồng giọng nói trong phạm vi này. Dòng sự kiện báo tiến độ và kết quả cuối, không phải trả lời từng chữ.

**Luồng minh họa:** hỏi “thiếu nguyên liệu này thì thay bằng gì?” ngay trong màn nấu → trợ lý trả lựa chọn thay thế và cảnh báo liên quan → người dùng xem và quyết định áp dụng.

**Giá trị:** giảm nhu cầu chuyển qua nhiều màn hình để gom ngữ cảnh; thao tác ghi có xác nhận giúp người dùng kiểm soát ảnh hưởng của AI.

**Căn cứ:** [AssistantStore](lib/scenes/assistant/stores/assistant_store.dart), [mô hình trả lời/hành động](lib/scenes/assistant/domain/assistant_models.dart), [API trợ lý](lib/scenes/assistant/data/assistant_api.dart), [thiết kế trợ lý](../ai-native/docs/design/frontend/kitchen-assistant.md).

#### NV11. Nhật ký ăn và theo dõi dinh dưỡng cá nhân

**Mục đích:** ghi nhận một người thực sự đã ăn gì và đối chiếu với mục tiêu calo của người đó.

**Chức năng và quy tắc hiện có:**

- Ghi bữa bằng mô tả và/hoặc ảnh; phân nhóm bữa sáng, trưa, tối, phụ.
- Nhận ước tính calo/thành phần dinh dưỡng; nếu cần xác nhận thì cho người dùng xác nhận hoặc sửa calo.
- Khi AI chưa có ước tính, bản ghi có trạng thái riêng và có đường nhập calo; không biến thiếu dữ liệu thành 0 calo đã xác minh.
- Tổng trong ngày chỉ cộng bản ghi đã lưu, có calo và đã được người dùng xác nhận hoặc không yêu cầu xác nhận.
- Màn **Bạn đã ăn tuần này** tính từ nhật ký của chính người xem: tổng/trung bình, biểu đồ calo theo ngày, tỷ lệ năng lượng từ protein/carbs/fat và chi tiết từng ngày.
- Có điểm bám mục tiêu calo; ngày thiếu dữ liệu không được đánh giá như đã ăn đủ dữ liệu. Điểm này không phải kết luận an toàn dị ứng.

**Luồng minh họa:** ghi một bữa ăn ngoài bằng ảnh → AI yêu cầu xác nhận → người dùng sửa và xác nhận calo → bản ghi mới được tính vào tổng theo quy tắc → biểu đồ tuần cập nhật khi tải lại.

**Giá trị:** theo dõi dựa trên lượng ăn đã ghi nhận, tránh nhầm kế hoạch của cả nhà với tiêu thụ của một người.

**Căn cứ:** [MealLogStore](lib/scenes/cooking/stores/meal_log_store.dart), [điều kiện cộng tổng](lib/scenes/cooking/domain/meal_log_entry.dart), [tổng hợp tuần](lib/scenes/nutrition/domain/weekly_nutrition_calculator.dart), [quy tắc điểm](lib/scenes/nutrition/domain/compliance.dart).

#### NV12. Tổng kết tuần/tháng, ngân sách và duy trì thói quen

**Mục đích:** giúp người dùng nhìn lại kết quả ăn uống, chi tiêu và lãng phí để điều chỉnh lần tiếp theo.

**Chức năng và quy tắc hiện có:**

- Tổng kết tuần gồm số bản ghi bữa ăn, chỉ số calo/tuân thủ, insight theo thành viên, thông tin thói quen/streak khi có dữ liệu, lãng phí và chi tiêu.
- Tổng kết tháng có chuyển tháng, dữ liệu thành viên và các phần chi tiêu/lãng phí; không cho xem tháng tương lai.
- Chủ nhà đặt ngân sách tuần hoặc tháng. Phần tổng kết sử dụng giá trị/ngân sách quy đổi do backend cung cấp.
- Hiển thị nguyên nhân lãng phí, tổng tiền đã ghi và độ phủ nhập giá. **Không có giá** khác **đã chi 0 đồng**.
- Dữ liệu chi tiêu chi tiết phụ thuộc gói và response server. Một trường bị giới hạn không được diễn giải thành “không có khoản chi”.
- Thiếu insight AI không làm vô hiệu toàn bộ số liệu tổng kết. Recap và streak có trạng thái tải/lỗi riêng.
- Có tạo ảnh PNG từ thẻ tổng kết rồi mở giao diện chia sẻ của hệ điều hành.

**Luồng minh họa:** xem tổng kết tuần → thấy một phần món mua chưa nhập giá và thực phẩm thường bị bỏ vì mua dư → đặt/điều chỉnh ngân sách và cân nhắc giảm lượng mua tuần tới.

**Giá trị:** dữ liệu được diễn giải thành thông tin có thể hành động, thay vì chỉ lưu lịch sử giao dịch rời rạc.

**Cần phân biệt:** số bữa ghi nhật ký không phải số phiên nấu; phần trăm calo cá nhân không đồng nhất với tỷ lệ tuân thủ của hộ. Route cũ `/insights/history` hiện mở **tổng kết tháng**, không còn là bằng chứng về một màn lịch sử dinh dưỡng theo thiết kế cũ.

**Căn cứ:** [tổng kết tuần](lib/scenes/recap/stores/weekly_recap_store.dart), [tổng kết tháng](lib/scenes/recap/stores/monthly_recap_store.dart), [ý nghĩa số liệu recap](lib/scenes/recap/domain/weekly_recap_summary.dart), [route tổng kết tháng](lib/scenes/insights/scenes/insights_routes.dart).

#### NV13. Thông báo, nhắc việc và thao tác nhanh

**Mục đích:** đưa việc cần làm đến đúng người, đúng bối cảnh mà không yêu cầu họ liên tục mở từng màn để kiểm tra.

**Chức năng và quy tắc hiện có:**

- Hộp thư thông báo, số chưa đọc, tải thêm, đánh dấu đọc và điều hướng đến chức năng liên quan.
- Tiếp nhận nhắc hạn dùng/tồn thấp, phân công đi chợ, thay đổi thành viên, mời xác nhận ăn và xung đột mua theo loại payload.
- Bấm nhắc xác nhận ăn có đủ ngày/kế hoạch sẽ mở popup các bữa tương ứng; thông báo kho có thể mở sẵn bộ lọc phù hợp.
- Có thao tác nhanh kho như đã dùng hoặc bỏ thực phẩm; trên Android có đường xử lý nền và đồng bộ lại giao diện sau đó.
- Xin quyền nhận thông báo ở thời điểm thích hợp trong giao diện, không ép xin ngay trong bootstrap. Có theo dõi trạng thái quyền và đăng ký token thiết bị theo phiên.

**Giá trị:** hỗ trợ phối hợp chủ động. Hộp thư API và push là hai nguồn liên quan nhưng không đồng nhất; app có đối chiếu để hạn chế trùng và cập nhật trạng thái đọc.

**Điều kiện hoạt động:** push/Google phụ thuộc cấu hình Firebase và hỗ trợ nền tảng. Có mã xử lý không đủ để kết luận mọi thiết bị đang nhận push thành công.

**Căn cứ:** [NotificationStore](lib/stores/notification_store.dart), [NotificationService](lib/data/notification/notification_service.dart), [định tuyến thông báo](lib/data/notification/notification_routing.dart), [API thao tác nhanh](lib/data/notification/quick_action_api.dart).

<a id="kich-ban"></a>
### 4. Ba kịch bản liên thông để trình bày báo cáo

**Kịch bản A — Chuẩn bị bữa tối:** thiết lập người ăn và dị ứng → xem nguyên liệu đang có → chọn/gợi ý các món → kiểm tra cảnh báo → hoàn thành thêm món và xử lý nguyên liệu thiếu → phân công mua → xem lại đồ đã mua và cất vào kho → nấu → hoàn thành phiên để backend xử lý kho. Nhật ký ăn của từng người là luồng ghi nhận tiêu thụ riêng.

**Kịch bản B — Hai người mua khi mất mạng:** cả hai tải cùng danh sách → một người mua và đồng bộ trước → người kia tick khi offline → kết nối lại phát hiện xung đột → người kia xác nhận đã lỡ mua → ghi một lần mua bổ sung với giá riêng → cất phần mua bổ sung vào kho. Nghiệp vụ cần bảo toàn lần mua thực tế, không chỉ chọn một trạng thái tick thắng cuộc.

**Kịch bản C — Ghi bữa và xem lại:** người dùng ghi một bữa bằng ảnh → sửa/xác nhận ước tính nếu cần → tổng ngày và tuần dùng dữ liệu đủ điều kiện → recap cho biết mức độ ghi nhận, chi tiêu/lãng phí và insight khi có → người dùng điều chỉnh kế hoạch và ngân sách.

<a id="ranh-gioi"></a>
### 5. Các điểm cần chốt về phạm vi hiện tại

| Nội dung | Kết luận từ bản mã nguồn khảo sát |
|---|---|
| Bình chọn món theo phiên vote cũ | Đã được thay ở luồng chính bằng gợi ý trực tiếp và xác nhận người ăn. Hằng route/comment cũ không chứng minh còn giao diện vote đó. |
| Thực đơn realtime | Có subscribe `/mealplan` và màn tuần tải lại khi nhận sự kiện hoặc kết nối lại. Tài liệu refactor ban đầu nói không WS đã không còn mô tả hết code hiện tại. |
| Ghi thực đơn khi offline | Tài liệu đã chốt hướng làm, nhưng code hiện tại chưa có hàng đợi thực đơn. Không ghi là đã triển khai. |
| Nút xác nhận cả tuần | Có store/API và xử lý trạng thái `CONFIRMED`; chưa thấy nút gọi `MealPlanStore.confirm()` trong các màn hiện tại. |
| Phân tích ứng viên gợi ý | Có màn, route, model/store giải thích điểm; chưa tìm thấy chỗ gọi helper mở màn từ luồng chính. Cần phân biệt năng lực lớp giao diện với lối vào người dùng đang sử dụng. |
| Quét ảnh nhập kho trực tiếp | Có model/API/store OCR; chưa thấy wiring màn hình hiện tại. Quét hóa đơn trong Đi chợ là luồng đã nối. |
| AI chạy offline | Có nền tảng và thuật toán cục bộ; chưa thấy các màn chính sử dụng những repository này. OCR trên thiết bị chưa có engine thực thi. |
| Chia sẻ danh sách mua bằng link | Nút bị khóa; sao chép văn bản đã có. |
| Thu tiền gói Premium | Chưa phải thanh toán thật; đổi gói đang phục vụ demo/QA. |
| Giọng nói, deal/so sánh giá, Sentry | Có đề cập trong tài liệu định hướng nhưng chưa thấy tích hợp tương ứng trong luồng frontend/dependency đã khảo sát. |
| Dark mode | Có theme và store; mặc định sáng, chưa phải chuyển chế độ hoàn chỉnh cho toàn bộ màn tính năng. |
| Nền tảng | Có project Android và mã hỗ trợ web/chuẩn bị web; checkout hiện tại chưa có thư mục iOS. Không suy từ khả năng Flutter sang kết luận app iOS đã được cấu hình. |
| DEMO_MODE | Có transport giả lập; không dùng kết quả demo để khẳng định backend/AI/push thật đã hoạt động. |

**Căn cứ bổ sung:** [refactor thực đơn](../ai-native/docs/design/frontend/mealplan-attendance-refactor.md), [contract offline](../ai-native/docs/contracts/offline-sync-contract.md), [route phân tích ứng viên](lib/scenes/planning/scenes/planning_routes.dart), [cấu hình môi trường](lib/app/env_config.dart), [ThemeStore](lib/stores/theme_store.dart), [dependencies](pubspec.yaml).

<a id="phan-ii"></a>
## PHẦN II. KỸ THUẬT CHÍNH VÀ CÁCH ÁP DỤNG CHO TỪNG NGHIỆP VỤ

<a id="kien-truc"></a>
### 1. Kiến trúc và công nghệ nền

Frontend dùng **Flutter/Dart**, tổ chức chủ yếu theo module tính năng trong `lib/scenes`. Một module thường có model/domain, API/data, store và scene/widget. Mẫu phân lớp là hướng tổ chức chung; không phải mọi chức năng đều có đủ một lớp Repository và một lớp UseCase riêng.

```mermaid
flowchart TD
    V["Màn hình / Widget Flutter"] --> S["Store MobX: dữ liệu và thao tác"]
    S --> A["API / Mapper: gửi và đọc contract"]
    S --> L["DAO / Drift: dữ liệu cục bộ và hàng đợi"]
    A --> D["Dio: xác thực và xử lý lỗi HTTP"]
    D --> B["Backend: quyền và dữ liệu dùng chung"]
    B --> AI["Dịch vụ AI khi nghiệp vụ cần"]
    R["WebSocket / Push"] --> S
    G["GetX: điều hướng và cấp dependency"] -.-> V
    G -.-> S
```

| Kỹ thuật | Cách hiểu dễ hình dung | Vai trò và điểm mạnh trong dự án |
|---|---|---|
| Flutter + Dart | Xây các màn bằng những thành phần giao diện có thể tái sử dụng. | Đồng nhất trải nghiệm, chia sẻ logic giữa các nền tảng được cấu hình. |
| MobX + `Observer` | Store thay đổi dữ liệu thì vùng giao diện theo dõi dữ liệu đó được dựng lại. | Giữ trạng thái tải/lỗi/dữ liệu tập trung, thuận lợi đối chiếu nghiệp vụ và kiểm thử. Có cả store dùng codegen và `Observable` viết tay. |
| GetX | Bộ điều hướng và nơi cấp các đối tượng mà màn hình cần. | Module đăng ký route/binding riêng, hạn chế việc mỗi màn tự tạo kết nối/store dùng chung. Không phải cơ chế `Rx`/`Obx` cho feature state. |
| Dio + interceptor | Các request đi qua những bước xử lý chung trước/sau khi gọi API. | Thống nhất token, timeout, refresh và phân loại lỗi; tránh lặp xử lý ở từng màn. |
| Drift/SQLite | Sổ dữ liệu được lưu ngay trên thiết bị. | Đọc kho/danh sách mua nhanh và giữ thao tác chưa đồng bộ qua lần khởi động lại. |
| REST + JSON + mapper | Hợp đồng dữ liệu giữa frontend và backend. | Chuyển response sang kiểu dữ liệu Dart; xử lý mã lỗi nghiệp vụ thay vì phụ thuộc câu lỗi tự do. |
| WebSocket với STOMP | Kênh server chủ động báo có dữ liệu thay đổi. | Cập nhật dữ liệu cộng tác và kích hoạt tải lại khi cần. |
| Firebase/FCM + local notifications | Nhận push và trình bày/thao tác thông báo trên thiết bị. | Nhắc việc khi người dùng không đứng ở màn chức năng liên quan. |
| ARB/localization, widget trạng thái dùng chung | Tập trung câu chữ Việt/Anh và cách hiển thị đang tải/rỗng/lỗi/có dữ liệu. | Giao diện dễ hiểu, cách báo lỗi nhất quán giữa các module. |
| Cache ảnh, tải phân trang, debounce | Tái dùng dữ liệu ảnh và giảm các lần tải không cần thiết. | Cải thiện tốc độ cảm nhận, lượng dữ liệu mạng và bộ nhớ khi danh sách dài. |

**Ranh giới trách nhiệm:** frontend quản lý trải nghiệm, nháp, cache và trạng thái chờ; backend quyết định quyền và dữ liệu chính thức. Với AI cloud, frontend gọi API backend; không suy rằng Flutter trực tiếp chạy mô hình/thuật toán server chỉ vì có màn gợi ý AI.

**Căn cứ:** [pubspec](pubspec.yaml), [bootstrap](lib/app/bootstrap.dart), [DioClient](lib/data/network/dio_client.dart), [AppDatabase](lib/data/db/app_database.dart), [widget trạng thái](lib/widgets/states/app_state_view.dart).

<a id="anh-xa"></a>
### 2. Kỹ thuật tương ứng với từng nhóm nghiệp vụ

#### KT01 → NV01: Quản lý phiên bằng token và refresh có phối hợp

Access token được giữ trong bộ nhớ; refresh token và hồ sơ tối thiểu được lưu qua `flutter_secure_storage`. Khi mở app, `SessionStore` thử khôi phục phiên. Route guard hướng người dùng đến đăng nhập hoặc thiết lập nhà theo trạng thái hiện tại.

Khi request đã xác thực nhận 401, interceptor có thể refresh rồi gửi lại một lần. **Single-flight** có nghĩa là nhiều request cùng hết token sẽ dùng chung một lượt refresh. `RefreshGate` còn phối hợp giữa xử lý ở app chính và thao tác thông báo nền, tránh cùng sử dụng refresh token trong các lượt cạnh tranh.

Ví dụ: ba màn cùng tải lúc token hết hạn không nên tạo ba lần đổi token độc lập. Cơ chế này giảm đăng xuất ngoài ý muốn do các request cạnh tranh. Request đăng nhập sai mật khẩu không được xử lý như một request cần refresh phiên.

Đường đăng nhập Google được bọc trong gateway để có thể dùng implementation thật hoặc nhánh không khả dụng khi Firebase chưa cấu hình. UI vẫn có trạng thái báo lỗi tương ứng.

**Điểm mạnh:** tách xác thực khỏi từng tính năng, giới hạn vòng lặp retry và giảm rủi ro xử lý đồng thời. Đây không phải cam kết đăng nhập được khi hoàn toàn offline; bootstrap vẫn có bước làm việc với backend.

**Nguồn:** [TokenStorage](lib/data/auth/token_storage.dart), [refresh interceptor](lib/data/network/interceptors/token_refresh_interceptor.dart), [khóa phối hợp](lib/data/notification/cross_isolate_lock.dart), [route guard](lib/routing/route_guards.dart).

#### KT02 → NV02: Ngữ cảnh gia đình, quyền theo vai trò và cache chỉ đọc

`SessionStore` giữ thông tin người dùng, nhà, vai trò và gói. Sau tạo/tham gia nhà hoặc đổi gói, các luồng có làm mới token/claim để request tiếp theo mang ngữ cảnh phù hợp. `FamilyStore` ưu tiên vai trò từ danh sách thành viên vừa tải vì thông tin đó có thể mới hơn claim đang giữ.

Frontend ẩn/khóa các thao tác không phù hợp để người dùng không phải bấm rồi mới nhận lỗi; backend vẫn phải kiểm quyền. Cache roster giúp xem lại khi lỗi mạng nhưng không được dùng như bằng chứng chắc chắn rằng quyền quản trị vẫn còn.

Với dữ liệu theo nhà, các store có cơ chế thay ngữ cảnh, bỏ response cũ và tách truy vấn/hàng đợi theo `householdId`. Điều này giải quyết tình huống request của nhà trước trả về sau khi người dùng đã chuyển ngữ cảnh.

**Điểm mạnh:** UI phản hồi sớm về quyền, đồng thời không đặt niềm tin bảo mật vào dữ liệu trên thiết bị. Việc tách phạm vi dữ liệu giúp hạn chế hiển thị nhầm kết quả cũ.

**Nguồn:** [FamilyStore](lib/scenes/profile/stores/family_store.dart), [SessionStore](lib/stores/session_store.dart), [HouseholdScoped](lib/stores/household_scoped.dart).

#### KT03 → NV03: Dữ liệu có cấu trúc, công thức tất định và lưu hồ sơ có điều kiện

Dị ứng dùng danh mục/ID, chế độ ăn dùng enum, thông tin cơ thể dùng trường có kiểu rõ ràng. Nhờ đó, backend/AI nhận dữ liệu nhất quán thay vì phải đoán lại từ một đoạn văn tự do.

Gợi ý calo trên frontend dùng công thức **Mifflin–St Jeor** để tính BMR, nhân hệ số hoạt động để ra TDEE, làm tròn theo bước 50 và giới hạn theo slider của app. Đây là xử lý bằng công thức Dart, không phải một lần gọi mô hình AI. Khi thiếu đầu vào, hàm trả không có gợi ý.

Khi lưu dị ứng hoặc hồ sơ sức khỏe, store kiểm tra đã tải đúng hồ sơ và quyền hiện tại. Với người phụ thuộc, dữ liệu chế độ ăn không nhận diện được có thể làm khóa lưu để tránh vô tình thay giá trị server thành rỗng. Giá trị calo cũ ngoài khoảng slider được giữ nếu người dùng chưa chỉnh.

**Điểm mạnh:** kết quả công thức có thể giải thích và kiểm thử; ngăn thao tác sửa một trường vô tình xóa trường khác. Cách làm phù hợp vì hồ sơ vừa phục vụ nhập liệu vừa là đầu vào cho nhiều nghiệp vụ sau đó.

**Nguồn:** [công thức gợi ý](lib/scenes/profile/domain/calorie_suggestion.dart), [quy tắc mục tiêu](lib/scenes/profile/domain/calorie_target.dart), [ProfileStore](lib/scenes/profile/stores/profile_store.dart), [DependentStore](lib/scenes/profile/stores/dependent_store.dart).

#### KT04 → NV04: Kho dùng dữ liệu cục bộ, cập nhật trước và kiểm tra phiên bản

`InventoryDao` lưu thực phẩm và thao tác chờ trong Drift. Giao diện theo dõi dữ liệu local; khi người dùng sửa, app có thể hiển thị thay đổi ngay rồi gửi server. Đây là **optimistic update**.

- Mất mạng: lưu thao tác để đồng bộ sau.
- Server từ chối thao tác cần hoàn tác: dùng lại đúng bản dữ liệu trước khi sửa, gọi là **snapshot rollback**.
- Phiên bản đã thay đổi ở server: đánh dấu xung đột, lấy dữ liệu mới và cho chọn cách giải quyết.
- Nhiều lần sửa offline cùng món có thể được gộp; tạo mới rồi xóa trước khi đồng bộ có thể hủy thao tác tạo.

Hạn dùng được tính theo ngày lịch, không chỉ dựa vào một cờ sắp hết hạn tải từ server trước đó. Khi gửi ngày hạn, app dùng các thành phần năm/tháng/ngày để tránh đổi UTC làm lùi ngày ở Việt Nam.

**Điểm mạnh:** phù hợp môi trường bếp/mua sắm có mạng chập chờn; phản hồi nhanh nhưng vẫn giữ dấu hiệu pending/conflict. Chống xung đột phiên bản đặc biệt cần thiết vì nhiều người có thể cùng sửa tồn kho.

**Nguồn:** [InventoryDao](lib/scenes/inventory/data/inventory_dao.dart), [InventoryFormStore](lib/scenes/inventory/stores/inventory_form_store.dart), [InventoryStore](lib/scenes/inventory/stores/inventory_store.dart), [xử lý ngày](lib/utils/date_format.dart).

#### KT05 → NV05: Tìm công thức bằng debounce, phân trang và cập nhật từng phần

Danh sách công thức tải theo trang, hiện dùng 20 phần tử/trang. Ô tìm kiếm chờ khoảng 300 ms sau thay đổi trước khi tải lại: gõ một từ không cần gửi request cho từng ký tự. Mỗi lượt tìm có mã thứ tự để kết quả cũ không đè kết quả mới.

Yêu thích/đánh giá dùng trạng thái chờ riêng; khi cập nhật lạc quan bị lỗi thì khôi phục phần yêu thích/đánh giá. Khi đổi số người ăn, app lấy lại công thức có lượng quy đổi từ server và giữ thông tin yêu thích đang có, tránh response này ghi đè phần dữ liệu do thao tác khác vừa thay đổi.

Ảnh dùng `cached_network_image` và cache manager chung. Cấu hình cache là 500 đối tượng, thời gian cũ bảy ngày; con số khoảng 100 MB trong chú thích là ước lượng, không phải giới hạn byte cứng. Widget giới hạn kích thước giải mã để giảm bộ nhớ ảnh.

**Điểm mạnh:** tiết kiệm request và bộ nhớ, giữ giao diện ổn định khi người dùng tìm/lọc nhanh hoặc thao tác đồng thời ở nhiều phần của công thức.

**Nguồn:** [RecipeStore](lib/scenes/recipe/stores/recipe_store.dart), [RecipeDetailStore](lib/scenes/recipe/stores/recipe_detail_store.dart), [AppCachedImage](lib/widgets/app_cached_image.dart), [cache ảnh](lib/data/network/cache/app_image_cache_manager.dart).

#### KT06 → NV06: Mô hình tuần–bữa–món, vòng đời request và giải thích gợi ý

Store giữ riêng kế hoạch, danh sách gợi ý và trạng thái xác nhận ăn. Bữa được nhận diện bằng ID, không chỉ ghép ngày với loại sáng/trưa/tối, nên nhiều bữa tùy chỉnh cùng loại không ghi đè nhau.

**Các kỹ thuật trực tiếp phục vụ nghiệp vụ:**

| Kỹ thuật | Cách xử lý và lợi ích |
|---|---|
| Lấy gợi ý đã lưu trước, tạo lại theo thao tác | Tránh tự gọi AI lặp khi danh sách rỗng hoặc có lỗi; cho phép mở lại gợi ý đã có. |
| Chọn bằng `suggestionId` | Backend biết chính xác đề xuất nào được nhận; không chỉ nhận một mã công thức tách rời ngữ cảnh. |
| Trạng thái “chưa rõ kết quả” | Timeout có thể xảy ra sau khi server đã ghi. App có nhánh đọc lại trước khi cho tiếp tục, tránh coi timeout luôn là thất bại chưa ghi. |
| Mã thứ tự/generation/epoch của request | Khi đổi tuần hoặc có lượt tải mới, bỏ response lỗi thời; không kéo giao diện về kế hoạch cũ. |
| Ghép bữa có `requestId` và phiên bản bối cảnh | Lưu mã yêu cầu để tra cứu lại kết quả; khi mất response có thể phục hồi thay vì tạo thêm cả bữa lần nữa. |
| Trạng thái/điểm từ server | Frontend trình bày ràng buộc bắt buộc, lý do chặn, điểm mềm và mức lặp nếu được cung cấp; không tự bịa trọng số AI. |
| Dị ứng có nguồn kiểm chứng | Phân biệt đã suy bằng luật với chưa xác minh; giá trị thiếu/lạ không tự biến thành nhãn an toàn. |
| Realtime rồi đọc lại REST | Nhận sự kiện `/mealplan` để tải lại tuần; khi app resume/kết nối lại cũng làm mới. Đây là đồng bộ thực đơn hiện tại, khác cơ chế vote món cũ. |

Về giải thích thuật toán: **ràng buộc bắt buộc** trả lời “món này có được xét không?”, còn **điểm mềm** trả lời “trong các món được xét, món nào phù hợp hơn?”. Các trường như nguyên liệu sắp hết hạn, phù hợp tồn kho, dinh dưỡng hoặc lặp món chỉ nên được trình bày theo dữ liệu thực tế trả về. Báo cáo không suy ra thuật toán cloud đã triển khai đầy đủ chỉ từ model frontend.

**Điểm mạnh:** xử lý đúng tính bất đồng bộ và sự thay đổi liên tục của bối cảnh gia đình; gợi ý có thể giải thích thay vì chỉ hiện một kết quả không rõ lý do.

**Nguồn:** [MealPlanStore](lib/scenes/mealplan/stores/meal_plan_store.dart), [MealCompositionStore](lib/scenes/mealplan/stores/meal_composition_store.dart), [mô hình ứng viên](lib/scenes/planning/domain/meal_plan_candidate.dart), [AllergenBanner](lib/scenes/mealplan/widgets/allergen_banner.dart), [WeeklyMealPlanScene](lib/scenes/mealplan/scenes/weekly_meal_plan_scene.dart).

#### KT07 → NV07: Hàng đợi đi chợ và xử lý xung đột theo ý nghĩa thực tế

Shopping dùng bảng local và hàng đợi riêng. Thao tác được phát lại tuần tự khi mạng trở lại, có cờ ngăn nhiều lượt đồng bộ cùng chạy. Hai lần tick đảo nhau khi offline có thể triệt tiêu, đồng thời khôi phục giá trước thao tác để tránh giữ lại giá không còn đúng.

Mỗi dòng có `version`. Nếu server báo phiên bản cũ nhưng món vẫn chưa mua, store có nhánh thử tick theo phiên bản mới. Nếu người khác đã mua, dòng bị xóa hoặc danh sách đóng, app chuyển sang nghiệp vụ xung đột mua; việc báo xung đột cũng được xếp hàng nếu mất mạng.

Liên kết `sourceRefs` giữ nguồn món thực đơn. Khi đối chiếu lại đồ cần mua, app nhận ra dòng cũ thuộc món đã đổi, nhưng không xóa các dòng đã mua.

**Điểm mạnh:** cơ chế đồng bộ hiểu khác biệt giữa “một dấu tick lỗi thời” và “một người thực sự đã bỏ tiền mua”. Đây là lý do cần xử lý xung đột theo nghiệp vụ thay vì luôn lấy lần ghi sau cùng.

**Nguồn:** [ShoppingDao](lib/scenes/shopping/data/shopping_dao.dart), [ShoppingStore](lib/scenes/shopping/stores/shopping_store.dart), [ShoppingConflictApi](lib/scenes/shopping/data/shopping_conflict_api.dart), [nguồn dòng mua](lib/scenes/shopping/domain/shopping_item.dart).

#### KT08 → NV08: Nén ảnh, kiểm tra kết quả và ghi lô có khóa chống lặp

Ảnh được lấy bằng `image_picker`, nén JPEG qua `flutter_image_compress`, kiểm tra ngưỡng 2 MB trước khi gửi ở dịch vụ ảnh dùng cho luồng quét. Nhờ vậy, app giảm lượng upload và có thể báo lỗi kích thước ngay tại thiết bị.

Kết quả OCR được map thành các dòng có cấu trúc để người dùng xem/sửa. Tầng quét hóa đơn giữ ảnh và mã yêu cầu để thử lại cùng lần quét; việc hủy chờ trên client không được suy rằng server chắc chắn đã dừng.

Checkout dùng **idempotency key**: cùng nội dung gửi lại sau lỗi mạng giữ cùng khóa, sửa nội dung thì sinh khóa mới. Payload kèm ID và phiên bản dòng mua; nếu dữ liệu đã đổi hoặc món đã vào kho, app tải lại preview và ghép lại phần người dùng đang sửa theo ID.

**Ví dụ:** người dùng bấm cất ba món, server đã lưu nhưng response bị mất. Gửi lại cùng khóa giúp backend nhận ra đó là cùng một lần cất, thay vì nhập thêm ba món nữa. Cơ chế “cả lô hoặc không ghi” phải do backend thực thi; frontend gửi yêu cầu và phản ánh kết quả.

**Điểm mạnh:** giảm nhập liệu, giảm tải ảnh và xử lý tình huống gửi lại rất phổ biến trên mạng di động. Bước review bảo vệ chất lượng dữ liệu trước sai số nhận diện.

**Nguồn:** [xử lý ảnh](lib/scenes/inventory/ocr/data/ocr_image_service.dart), [ReceiptScanStore](lib/scenes/receipt/stores/receipt_scan_store.dart), [ShoppingCheckoutStore](lib/scenes/shopping/stores/shopping_checkout_store.dart), [API nhập lô](lib/scenes/inventory/data/inventory_batch_api.dart).

#### KT09 → NV09: Máy trạng thái phiên nấu và lưu tiến độ trên thiết bị

Phiên nấu có các giai đoạn tải, lỗi, đang nấu, hoàn thành, bỏ dở. Tách trạng thái như vậy giúp khóa các thao tác không hợp lệ, chẳng hạn hoàn thành và hủy đồng thời.

Timer được giữ trong store; `wakelock_plus` giữ màn hình sáng. Bước hiện tại được lưu qua Drift với khóa gồm **người dùng + gia đình + phiên nấu**. Coordinator xếp các lần đọc/ghi/xóa tiến độ tuần tự, tránh mở lại màn quá nhanh làm đọc phải dữ liệu cũ. Việc lưu bước trên thiết bị không có nghĩa toàn bộ đồng hồ hoặc tiến độ được đồng bộ giữa mọi thiết bị.

Khi hoàn thành, frontend gọi API giao dịch. Theo thiết kế backend, nguyên liệu được ưu tiên theo hạn dùng sớm rồi thứ tự nhập; tài liệu gọi là “FIFO nearest-expiry”. Nên giải thích bằng thứ tự ưu tiên này thay vì chỉ nói “lô nhập trước luôn dùng trước”. Khóa dữ liệu và tính nguyên tử của khấu trừ thuộc backend, không phải Flutter.

Nếu thiếu kho, store chuyển sang trạng thái cần người dùng quyết định. Chỉ nhánh xác nhận rõ mới gửi `allowShortfall=true`; khi phiên đã kết thúc ở nơi khác thì tải lại trạng thái chính thức.

**Điểm mạnh:** tách thao tác hướng dẫn có thể xử lý local khỏi thay đổi tồn kho dùng chung, đồng thời tránh đánh dấu hoàn thành khi server chưa xác nhận.

**Nguồn:** [CookingSessionStore](lib/scenes/cooking/stores/cooking_session_store.dart), [lưu tiến độ](lib/scenes/cooking/data/cooking_progress_store.dart), [CookingSessionApi](lib/scenes/cooking/data/cooking_session_api.dart), [thiết kế backend phiên nấu](../ai-native/docs/design/backend-server/cooking-session.md).

#### KT10 → NV10: Hội thoại bất đồng bộ, SSE và hành động cần xác nhận

Frontend tạo phiên trợ lý gắn với ngữ cảnh, gửi một lượt có `clientTurnId`. Backend có thể nhận lượt và trả trạng thái chờ; frontend nghe **SSE** để biết tiến trình và kết quả cuối. Nếu stream bị lỗi/im lặng theo ngưỡng của store, app chuyển sang **polling**, tức hỏi lại trạng thái theo khoảng thời gian.

Thử lại dùng cùng `clientTurnId` để tránh yêu cầu AI trả lời thêm một lượt cho cùng thao tác. Khi ngữ cảnh đổi, token của request giúp loại kết quả của phiên cũ.

Thẻ hành động có ID, trạng thái và thời hạn. Xác nhận dùng khóa chống lặp bằng chính `actionId`. Mã công thức trong kho tri thức AI được resolve qua backend thành mã công thức ứng dụng trước khi mở màn chi tiết.

**Điểm mạnh:** tác vụ AI dài không buộc màn hình chỉ chờ một request HTTP duy nhất; tiến trình rõ hơn, stream lỗi vẫn có đường nhận kết quả. Xác nhận hành động tách câu trả lời tư vấn khỏi việc ghi dữ liệu thực tế.

**Nguồn:** [AssistantApi và SSE](lib/scenes/assistant/data/assistant_api.dart), [AssistantStore](lib/scenes/assistant/stores/assistant_store.dart), [mô hình hành động](lib/scenes/assistant/domain/assistant_models.dart).

#### KT11 → NV11: Nhật ký có trạng thái xác nhận và hàm tổng hợp thuần

Khi gửi nhật ký, app thêm dòng chờ ngay vào UI. Dòng chuyển sang đã lưu hoặc lỗi khi nhận kết quả; payload lần gửi lỗi được giữ trong phiên để người dùng thử lại. Đây không phải hàng đợi bền vững tương đương hàng đợi kho/đi chợ.

Điều kiện cộng calo được viết rõ trong model: có calo và `(đã xác nhận hoặc không cần xác nhận)`. Hàm tổng hợp tuần tiếp tục lọc đúng người và trạng thái đã lưu trước khi cộng.

Biểu đồ dùng `fl_chart`. Tỷ lệ macro tính theo năng lượng quy đổi: protein × 4, carbs × 4, fat × 9, thay vì lấy trực tiếp tỷ lệ gram. Quy tắc điểm hiện tại bắt đầu từ 100, trừ 10 cho ngày vượt trên 110% mục tiêu, trừ 5 cho ngày dưới 80%; ngày thiếu dữ liệu không bị kết luận thiếu theo cùng cách. Đây là **quy tắc sản phẩm**, không phải mô hình chấm điểm AI hay đánh giá y khoa.

**Điểm mạnh:** phép tính tường minh, có thể kiểm tra bằng ví dụ nhỏ và kiểm thử không cần giao diện/API. Tách “chưa biết” khỏi “bằng 0” làm biểu đồ trung thực hơn với dữ liệu nhập.

**Giới hạn:** `NutritionStore` hiện yêu cầu tối đa 100 bản ghi trong lần lấy tuần; không nên khẳng định đã đọc không giới hạn nhật ký nếu chưa có xử lý phân trang đầy đủ cho trường hợp vượt ngưỡng.

**Nguồn:** [MealLogStore](lib/scenes/cooking/stores/meal_log_store.dart), [NutritionStore](lib/scenes/nutrition/stores/nutrition_store.dart), [hàm tổng hợp](lib/scenes/nutrition/domain/weekly_nutrition_calculator.dart), [model dinh dưỡng](lib/scenes/nutrition/domain/nutrition_models.dart), [điểm mục tiêu](lib/scenes/nutrition/domain/compliance.dart).

#### KT12 → NV12: Nhận số liệu tổng hợp, tải độc lập và chia sẻ bằng ảnh

Recap dùng model riêng cho tổng kết tuần/tháng. Frontend nhận số liệu tổng hợp từ backend, thay vì tự dựng lại toàn bộ lịch sử giao dịch để tính recap. Tuần có hai nhánh tải riêng cho tổng kết và streak, nên lỗi streak không phải lý do che toàn bộ báo cáo.

Các trường nullable được giữ đúng ý nghĩa: thiếu tổng chi khác 0; thiếu chi tiết do gói khác danh mục chi tiêu rỗng. `spendByCategory` từ response là căn cứ hiển thị phần chi tiết, còn claim gói hỗ trợ chọn câu chữ khi bị giới hạn. Khi chuyển tháng nhanh, generation của request loại kết quả tháng cũ.

Phần chia sẻ dùng `RepaintBoundary` chụp thẻ thành PNG, lưu tạm rồi gọi `share_plus`. Nội dung chia sẻ xuất phát từ giao diện tổng kết đã dựng.

**Điểm mạnh:** giảm khối lượng tổng hợp ở thiết bị, không để một phần dữ liệu lỗi làm hỏng toàn màn; việc chia sẻ thuận tiện vì không cần người dùng tự chụp/cắt màn hình.

**Nguồn:** [WeeklyRecapStore](lib/scenes/recap/stores/weekly_recap_store.dart), [MonthlyRecapStore](lib/scenes/recap/stores/monthly_recap_store.dart), [màn tổng kết tuần](lib/scenes/recap/scenes/weekly_recap_scene.dart), [màn tổng kết tháng](lib/scenes/recap/scenes/monthly_recap_scene.dart).

#### KT13 → NV13: Push, hộp thư server và xử lý nền có giới hạn

FCM tiếp nhận push; local notification xử lý cách hiển thị và nút nhanh trên nền tảng hỗ trợ. `NotificationStore` quản lý quyền, token, danh sách và trạng thái chưa đọc; `NotificationService` phụ trách phần tích hợp nền tảng.

Payload được ánh xạ qua danh sách đích cho phép, không dùng trực tiếp một chuỗi route bất kỳ từ thông báo. Điều này cũng giúp mở đúng tab hiện có thay vì vô tình tạo chồng thêm các màn trong điều hướng.

Thao tác nhanh Android có thể chạy trong **isolate nền**, tức một ngữ cảnh Dart tách khỏi giao diện chính. Nó cần cơ chế refresh token phối hợp, giới hạn thời gian và báo lại việc kho đã thay đổi. App chính có bước catch-up để tải dữ liệu mới khi quay lại.

**Điểm mạnh:** thao tác nhắc việc đi thẳng vào nghiệp vụ cần làm; tách trạng thái hộp thư khỏi cơ chế nhận push giúp đối chiếu dữ liệu từ server và xử lý khi người dùng quay lại app.

**Nguồn:** [NotificationStore](lib/stores/notification_store.dart), [NotificationService](lib/data/notification/notification_service.dart), [định tuyến](lib/data/notification/notification_routing.dart), [catch-up kho](lib/scenes/inventory/inventory_catch_up.dart), [khóa giữa các isolate](lib/data/notification/cross_isolate_lock.dart).

<a id="dong-bo"></a>
### 3. Offline, realtime và chống ghi trùng: các điểm kỹ thuật xuyên suốt

#### 3.1. Không phải toàn bộ ứng dụng đều hoạt động offline như nhau

| Nhóm thao tác | Khả năng hiện có | Giới hạn cần hiểu |
|---|---|---|
| Kho: thêm/sửa/xóa | Có lưu local và queue bền vững. | Có thể chờ đồng bộ hoặc bị conflict; chưa phải dữ liệu server đã chấp nhận. |
| Đi chợ: thêm và tick | Có local/queue; tick có lưu thông tin giá liên quan. | Dòng mới chưa đồng bộ bị khóa tick; xung đột mua có luồng riêng. |
| Đi chợ: sửa/xóa/giao mua | Gọi API và kiểm trạng thái hiện tại. | Không mô tả chung rằng mọi thao tác shopping đều được queue offline. |
| Cất vào kho | Preview + ghi lô online. | Không queue checkout để phát lại muộn. |
| Hồ sơ/danh sách thành viên | Một số dữ liệu có cache để đọc khi lỗi mạng. | Cache không cấp quyền ghi; các form nhạy cảm cần dữ liệu mới. |
| Thực đơn/xác nhận ăn | API trực tiếp, có làm mới/recovery. | Chưa có queue ghi offline dù thiết kế đã chốt hướng bổ sung. |
| Nấu ăn | Bước/timer xử lý local sau khi có dữ liệu; có lưu bước. | Bắt đầu/lấy phiên/hoàn thành/bỏ dở vẫn liên quan API; không cam kết nấu trọn luồng offline. |
| Nhật ký ăn | Giữ dòng pending/failed và payload thử lại trong phiên. | Chưa phải queue lưu xuống DB để bảo đảm gửi sau khi app bị đóng. |
| Hỏi trợ lý/AI ghép bữa | Cần kết nối ở luồng màn hình hiện tại. | Có nền tảng AI local không đồng nghĩa những màn này đã sử dụng fallback. |

**Luồng đồng bộ điển hình:** thao tác → lưu local và trạng thái chờ → mạng trở lại → gửi tuần tự API nghiệp vụ → cập nhật ID/phiên bản do server trả → xóa mục queue thành công → đối chiếu lại server. Không có nghĩa ứng dụng gửi tất cả vào một endpoint `/sync` duy nhất.

#### 3.2. Ba cơ chế giải quyết ba vấn đề khác nhau

| Cơ chế | Vấn đề giải quyết | Ví dụ |
|---|---|---|
| Optimistic update + rollback | Hiển thị phản hồi nhanh nhưng có thể phải hoàn tác. | Người dùng đổi lượng thịt; server từ chối thì trả về đúng lượng trước đó. |
| Optimistic locking bằng `version` | Ngăn ghi dựa trên bản dữ liệu đã cũ. | Hai người cùng sửa version 3; người gửi sau phải xử lý dữ liệu đã lên version 4. |
| Idempotency key | Nhận biết việc gửi lại cùng một thao tác. | Gửi lại yêu cầu nhập kho sau mất response không nên tạo lô thứ hai. |

Ba cơ chế này bổ sung cho nhau. Idempotency không tự giải quyết hai người thực sự mua hai lần; version cũng không tự biết người gửi sau có mang thêm thực phẩm về hay không. Vì vậy dự án cần cả cơ chế kỹ thuật lẫn màn giải quyết xung đột theo nghiệp vụ.

Theo contract offline, bộ nhớ chống lặp CREATE phía server có thời hạn 24 giờ. Không nên mô tả việc phát lại queue là bảo đảm “đúng một lần mãi mãi”; hành vi sau thời hạn còn phụ thuộc backend và contract.

#### 3.3. Realtime là tín hiệu cập nhật, không thay toàn bộ REST

`RealtimeService` dùng WebSocket + STOMP, subscribe các topic kho, shopping và mealplan theo nhà. Nó có heartbeat, reconnect với khoảng chờ tăng dần và bỏ trùng sự kiện theo `eventId`. Những sự kiện gửi lại sau reconnect không nên bị xử lý như thao tác mới nhiều lần.

Khi mất kết nối có thể bỏ lỡ sự kiện, nên các tính năng còn tải lại REST để đối chiếu. Cách làm này phù hợp với app gia đình: khi cả hai máy online, thay đổi đến nhanh; khi một máy trở lại sau gián đoạn, nó vẫn có đường lấy trạng thái hiện tại.

#### 3.4. Chuẩn hóa lỗi và giữ ý nghĩa dữ liệu

API layer chuyển lỗi Dio thành các loại như mạng, xác thực, validation hoặc lỗi nghiệp vụ. Store xử lý theo mã, ví dụ xung đột phiên bản, bữa đã khóa hay kho thiếu; UI đổi sang câu chữ dễ hiểu. Trong `DioClient` hiện tại, refresh đứng trước bước mapping lỗi để có cơ hội xử lý 401 trước khi lỗi được chuyển loại.

REST chủ yếu dùng `camelCase`. Một số map giải thích thuật toán giữ key nội bộ `snake_case` từ AI; cần map đúng theo contract cụ thể, không đổi tên đồng loạt theo phỏng đoán. Tương tự, `null`, danh sách rỗng, chưa tải và đã tải nhưng bị hạn chế là các trạng thái khác nhau.

**Căn cứ:** [contract offline](../ai-native/docs/contracts/offline-sync-contract.md), [RealtimeService](lib/data/realtime/realtime_service.dart), [RealtimeStore](lib/stores/realtime_store.dart), [DioClient hiện tại](lib/data/network/dio_client.dart), [hệ thống lỗi](lib/data/network/api_exception.dart).

<a id="ai-thiet-bi"></a>
### 4. AI trên thiết bị: phần đã có và phần chưa nối vào trải nghiệm chính

Đây là điểm cần trình bày riêng vì dễ nhầm **hạ tầng đã viết** với **tính năng offline đã dùng được từ màn hình**.

| Thành phần | Hiện trạng trong code | Ý nghĩa |
|---|---|---|
| `ModelRegistry` | Được khởi tạo trong bootstrap; đọc manifest, phiên bản ứng dụng tối thiểu và checksum SHA-256. | Kiểm tra gói dữ liệu/model có đủ và hợp lệ trước khi sử dụng. |
| `HybridAIRunner` | Có luật chọn cloud/local theo trạng thái mạng. | Không che lỗi server bằng cách tùy tiện coi thiết bị đã offline. |
| Ước tính calo local | Có engine tra bảng dinh dưỡng bằng Dart. | Là phép tra cứu từ đầu vào có cấu trúc, không chứng minh đã nhận diện món từ ảnh offline. |
| Chấm điểm lặp local | Có công thức Dart và gói luật v2. | Xử lý tất định, không cần mô hình mạng nơ-ron cho tác vụ này. |
| Chọn món theo luật local | Có rule engine và cấu hình. | Cấu hình có ghi chú trọng số placeholder; không được nói đã tương đương engine cloud được tối ưu. |
| Receipt OCR local | Nhánh engine báo chưa chọn runtime thực thi. | Chưa được giới thiệu là quét hóa đơn offline hoạt động hoàn chỉnh. |
| Tích hợp vào màn chính | Chưa tìm thấy các scene/store chính gọi những repository hybrid này. | Luồng hóa đơn/nhật ký/gợi ý hiện tại vẫn có các đường API riêng. |

**Lợi ích của hướng kỹ thuật:** tách tác vụ, kiểm tra gói trước khi chạy và cô lập lỗi theo từng tác vụ là nền móng tốt để bổ sung khả năng local. Các phép tính luật/tra bảng có thể chạy nhẹ và dễ giải thích. Lợi ích đó là đánh giá kiến trúc; không phải kết quả đo tốc độ/độ chính xác đã kiểm chứng trong lần khảo sát.

Không có căn cứ từ `pubspec.yaml` để nói bản app hiện tại đang chạy TFLite/ONNX/ML Kit inference đầy đủ chỉ vì tên runtime xuất hiện trong tài liệu hoặc metadata. Cũng không nên liệt kê RAG, vector database, knowledge graph hay LLM như kỹ thuật Flutter trực tiếp hiện thực: phần cloud đó cần một đợt đọc mã backend/AI riêng nếu muốn báo cáo sâu về thuật toán phía server.

**Nguồn:** [ModelRegistry](lib/data/ai_runtime/engine/model_registry.dart), [HybridAIRunner](lib/data/ai_runtime/hybrid_ai_runner.dart), [engine thực thi](lib/data/ai_runtime/engine/on_device_inference_engine_impl.dart), [cấu hình chọn món](assets/models/rule_based_selection/v1/rules_config.json), [thiết kế runtime](../ai-native/docs/design/frontend/on-device-ai-runtime.md).

<a id="kiem-chung"></a>
### 5. Căn cứ kiểm chứng và cách đọc mức độ hoàn thiện

Các file kiểm thử dưới đây cho thấy dự án có tình huống kiểm tra trực tiếp các quy tắc quan trọng. **Đã đọc/đối chiếu ca kiểm thử không có nghĩa đã chạy và đạt trong phiên này.**

| Nhóm cần bảo vệ | Bằng chứng kiểm thử trong repository |
|---|---|
| Nhiều request 401 chỉ refresh một lượt; gửi lại multipart không rỗng | [interceptor_pipeline_test.dart](test/data/network/interceptor_pipeline_test.dart) |
| Dị ứng chưa kiểm chứng vẫn phải cảnh báo | [allergen_banner_test.dart](test/scenes/mealplan/allergen_banner_test.dart) |
| Bước chọn món và hoàn thành bữa | [meal_slot_finalize_test.dart](test/scenes/mealplan/meal_slot_finalize_test.dart) |
| Ghép bữa và phục hồi yêu cầu | [meal_composition_store_test.dart](test/scenes/mealplan/meal_composition_store_test.dart) |
| Nhắc dị ứng người đã báo vắng | [meal_slot_absent_allergen_test.dart](test/scenes/mealplan/meal_slot_absent_allergen_test.dart) |
| Ghi kho, rollback và xung đột | [inventory_form_store_test.dart](test/scenes/inventory/inventory_form_store_test.dart) |
| Mua offline bị xung đột, dòng bị xóa hoặc danh sách đóng | [shopping_purchase_conflict_test.dart](test/scenes/shopping/shopping_purchase_conflict_test.dart) |
| Checkout giữ khóa khi retry, giữ chỉnh sửa sau 409, gửi đúng ngày | [shopping_checkout_store_test.dart](test/scenes/shopping/shopping_checkout_store_test.dart) |
| Hoàn thành nấu khi thiếu kho và phục hồi tiến độ | [cooking_shortfall_test.dart](test/scenes/cooking/cooking_shortfall_test.dart), [cooking_progress_lifecycle_test.dart](test/scenes/cooking/cooking_progress_lifecycle_test.dart) |
| Điều kiện cộng calo vào nhật ký | [meal_log_domain_test.dart](test/scenes/cooking/meal_log_domain_test.dart) |
| Hợp đồng gói/engine AI local | [model_packaging_test.dart](test/data/ai_runtime/model_packaging_test.dart), [engine_contract_test.dart](test/data/ai_runtime/engine_contract_test.dart) |

Các kết luận về thuật toán/giao dịch server trong báo cáo được gắn với API và tài liệu contract; chưa phải kết quả review toàn bộ implementation backend/AI. Những phần phụ thuộc Firebase, job lịch, cấu hình môi trường và hành vi trên thiết bị cần được xác nhận ở bước kiểm thử tích hợp nếu dùng báo cáo này làm căn cứ nghiệm thu.

### 6. Thuật ngữ ngắn để sử dụng khi thuyết trình

| Thuật ngữ | Cách giải thích |
|---|---|
| State/store | Trạng thái hiện tại của chức năng và nơi điều phối thay đổi trạng thái đó. |
| Cache | Bản dữ liệu đã lưu để đọc lại; có thể cũ hơn server. |
| Queue | Danh sách thao tác chưa gửi/hoàn tất, chờ xử lý theo thứ tự. |
| Reconcile | Đối chiếu dữ liệu local với trạng thái server để cập nhật đúng. |
| Snapshot | Bản dữ liệu tại một thời điểm, dùng để khôi phục khi cần. |
| Version | Số phiên bản cho biết dữ liệu đã thay đổi sau lúc mình đọc hay chưa. |
| Idempotency | Gửi lại cùng yêu cầu không làm nghiệp vụ bị thực hiện thêm lần nữa trong phạm vi cơ chế chống lặp. |
| Debounce | Chờ người dùng tạm dừng thao tác nhanh rồi mới xử lý, ví dụ sau khi gõ từ khóa. |
| Fallback | Cách xử lý thay thế khi đường chính không sử dụng được; phải có điều kiện rõ ràng. |
| SSE / polling | Nhận sự kiện một chiều từ server / hỏi lại trạng thái định kỳ. |
| Hard constraint / soft score | Điều kiện bắt buộc để được xét / điểm để xếp mức phù hợp giữa các lựa chọn. |

**Thông điệp nghiệp vụ để trình bày:** Smart Kitchen nối người ăn, món ăn, nguyên liệu, lần mua, lần nấu và dữ liệu ăn uống thành một quy trình chung của gia đình. Frontend có vai trò làm rõ mỗi bước, giữ thao tác trong các luồng hỗ trợ offline, xử lý phản hồi đồng thời và giúp người dùng kiểm soát các gợi ý AI trước khi ghi dữ liệu.
