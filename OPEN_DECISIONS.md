# Open Decisions — quyết định agent tự chốt khi chạy tự động

> Agent **ghi vào đây rồi đi tiếp**, không dừng chờ trả lời.
> Luật: `D:/DO_AN/ai-native/docs/planning/mvp-demo-execution-plan.md` §6.0 (quy tắc vét cạn),
> §6.1 (20 tình huống đã chốt), §6.3 (mẫu ghi), §0.1 (vì sao file này nằm ở đây chứ không ở repo
> tài liệu).

## Vì sao file này ở repo code, không ở `ai-native`

Mỗi repo là một session OpenCode riêng và **không commit được sang repo khác**. Ghi quyết định
sang `ai-native` thì file nằm dirty vĩnh viễn ở một repo mà session này không đẩy lên được, và
không ai thấy. Ghi ở đây thì nó đi kèm chính PR đã sinh ra quyết định đó.

Phiên `ai-native` gom định kỳ bằng `/status` vào `docs/planning/open-decisions.md`.

## Cách dùng

- Một mục = một quyết định agent đã tự chốt, hoặc một việc phát hiện ngoài phạm vi task.
- **Không** dùng file này để hỏi. Đã ghi vào đây nghĩa là **đã chọn và đã đi tiếp**.
- Đánh số `OD-01`, `OD-02`… nối tiếp, không tái sử dụng số.
- Việc ngoài phạm vi (bug, refactor, finding MEDIUM/LOW) ghi cùng mẫu, mục "Đã chọn" ghi
  `Hoãn — gom vào task dọn riêng`.

## Mẫu

```markdown
## OD-<số> · <tiêu đề ngắn>
- **Ngày:** YYYY-MM-DD · **Task:** <id> · **Nhánh:** <branch>
- **Tình huống:** <mô tả 1–3 câu>
- **Đã chọn:** <phương án> · **Theo:** §6.0 quy tắc <n> / §6.1 D-<nn>
- **Đảo ngược thế nào:** <1 câu>
- **Cần người quyết lại không:** Có/Không — <lý do>
```

## Danh sách

### OD-04 · FE-6 DoD nói `INSUFFICIENT_STOCK_FOR_RECIPE` nhưng OAS cooking-session v1.0.0 không có lỗi đó
- **Ngày:** 2026-09-16 · **Task:** FE-6 (cooking session) · **Nhánh:** `feature/81_cooking-session`
- **Tình huống:** Kế hoạch `mvp-demo-execution-plan.md` §9.0 + DoD FE-6 (thêm 2026-09-16) yêu cầu: "Bấm *Hoàn tất nấu* khi **thiếu** nguyên liệu → hiện `INSUFFICIENT_STOCK_FOR_RECIPE` kèm danh sách nguyên liệu thiếu, và **kho không đổi gì cả** (rollback toàn phần)". Nhưng OpenAPI thật `cooking-session.yaml` v1.0.0 (REVIEWED+FIXED) cho `POST /complete` mô tả khác: "Thiếu kho KHÔNG làm response trả lỗi — 200 luôn được trả nếu session hợp lệ, kể cả khi mọi shortfallQuantity đều dương."
- **Đã chọn:** Code theo **OAS thật** (§6.2 luật 1). · **Theo:** §6.2 + §6.1 D-09 + §6.0 quy tắc 2.
- **Đảo ngược thế nào:** Nếu BE thêm `INSUFFICIENT_STOCK_FOR_RECIPE`, cập nhật `CookingSessionStore.complete()` + dialog thiếu.
- **Cần người quyết lại không:** Có — kịch bản demo §9.1 bước 6b có thể lệch BE thật.
- **Trạng thái (2026-11-19):** ĐÃ XỬ LÝ — OAS đã thêm 409 `ERR_INSUFFICIENT_STOCK_FOR_RECIPE` (2026-10-20); FE cập nhật theo OD-36.

### OD-05 · FE-7 review pass 1 — 4 LOW findings chưa fix (gom vào pass i18n/dọn sau)
- **Ngày:** 2026-09-16 · **Task:** FE-7 (meal-plan voting) · **Nhánh:** `feature/62-63_meal-plan-voting`
- **Tình huống:** `/review` pass 1 tìm ra 4 LOW ngoài scope §6.1 D-10 (gom vào task dọn riêng, không chặn merge):
  1. **Double WS handling** — cả `MealPlanStore._subscribeWs()` và `VoteSessionStore.init()` đều listen `_realtimeStore.events` rồi delegate tới `handleVoteEvent`. Mỗi vote event bị xử lý 2× (idempotent về data nhưng waste + log 2×). Khác inventory FE-5 không gặp vì không có sub thứ 2.
  2. **Hardcode text tiếng Việt** — hàng chục chuỗi UI lie trickly: 'Kế hoạch tuần', 'Sáng/Trưa/Tối', 'Phiên vote', 'Chọn món', … — vi phạm AGENTS.md "Không hardcode text". Cùng loại với inventory FE-5, cooking FE-6 — chưa có convention i18n cấp platform.
  3. **`MealSuggestionDetailScene._store` cleanup symmetry** — tạo `_store` trong initState nhưng không dispose. Hiện `SuggestionStore` không giữ sub/resource nên không leak, chỉ thiếu defensive.
  4. **`navigateWeek` ERR_PLAN_001 — error recovery yếu** — chứa clear slots/sessions nhưng không có nút "Quay lại tuần này" rõ ràng trong UI error. User kẹt với `loadWeekPlan()` thủ công. Cũng gap Q1/CRITICAL thiết kế BE chưa fix.
- **Đã chọn:** Gom tất cả vào task dọn riêng — không fix trong PR này để giữ scope gọn. · **Theo:** §6.1 D-10 (review >10 finding → MEDIUM/LOW gom vào `open-decisions.md` thành 1 task dọn riêng), §6.0 quy tắc 3 (ít thay đổi nhất thắng).
- **Đảo ngược thế nào:** Khi pass i18n/dọn (sau demo) áp lên cả 3 feature (FE-5/6/7). Pass i18n là thay đổi cấp platform — không gộp vào 1 task feature.
- **Cần người quyết lại không:** Không.
- **Ngày:** 2026-09-16 · **Task:** FE-6 (cooking session) · **Nhánh:** `feature/81_cooking-session`
- **Tình huống:** Kế hoạch `mvp-demo-execution-plan.md` §9.0 + DoD FE-6 (thêm 2026-09-16) yêu cầu: "Bấm *Hoàn tất nấu* khi **thiếu** nguyên liệu → hiện `INSUFFICIENT_STOCK_FOR_RECIPE` kèm danh sách nguyên liệu thiếu, và **kho không đổi gì cả** (rollback toàn phần)". Nhưng OpenAPI thật `cooking-session.yaml` v1.0.0 (REVIEWED+FIXED) cho `POST /complete` mô tả khác: "Thiếu kho KHÔNG làm response trả lỗi — 200 luôn được trả nếu session hợp lệ, kể cả khi mọi shortfallQuantity đều dương." Tức là BE trừ FIFO tới đâu hết rồi dừng, KHÔNG rollback, trả 200 với `deductions[].shortfallQuantity > 0`.
- **Đã chọn:** Code theo **OAS thật** (§6.2 luật 1: code+test merge thắng kế hoạch khi mâu thuẫn). FE hiển thị kết quả `complete()` với badge "Không đủ" trên từng ingredient có `hasShortfall`, KHÔNG raise dialog lỗi đỏ. UI diễn giải rõ "BE đã trừ tới đâu hết rồi dừng", không có rollback. · **Theo:** §6.2 luật 1 + §6.1 D-09 (không bịa API) + §6.0 quy tắc 2 (thiết kế/OAS thắng phỏng đoán).
- **Đảo ngược thế nào:** Nếu sau này BE thay đổi để thêm `INSUFFICIENT_STOCK_FOR_RECIPE` (422/409), cập nhật `CookingSessionStore.complete()` thêm `catch` cho mã đó, và sửa UI hiển thị dialog "thiếu + rollback".
- **Cần người quyết lại không:** Có — kịch bản demo §9.1 bước 6b dựa trên giả định "kho không đổi gì cả". Nếu thầy chấm điểm dựa trên bước 6b, cần đối chiếu lại với BE team xem `complete()` thật có rollback khi thiếu hay không (OAS ghi không, nhưng BE code có thể khác OAS — chưa verify code BE thật).

### OD-06 · Khách ăn cùng (guest-diner) gắn với KẾ HOẠCH TUẦN, không phải 1 bữa như thiết kế FE giả định (D1) — ĐÃ ĐÓNG (#201)
- **Ngày:** 2026-10-18 · **Task:** #101 flexible meal planning (PR 1: slice 1–5) · **Nhánh:** `feature/101_flexible-meal-planning`
- **Tình huống:** `flexible-meal-planning-screens.md` §8.2 + D1 giả định `mealPlanId == MealPlanSlot.id` và copy UI "chỉ áp dụng cho ĐÚNG bữa này". BE thật (`GuestDinerServiceImpl.requirePlan` → `MealPlanRepository.findById`) coi `mealPlanId` là id `meal_plans` = 1 row/1 tuần. Gọi bằng slotId sẽ ra `ERR_MEAL_PLAN_NOT_FOUND`. Ngoài ra `DELETE` trả `204` (thiết kế ghi `{success:true}`).
- **Đã chọn:** Code theo BE thật: route `/meal-plan/plan/:planId/guest-diners`, lấy `MealPlanStore.currentPlanId`, nút mở ở thanh tiêu đề lịch tuần; copy UI nói "chỉ áp dụng cho kế hoạch tuần này". · **Theo:** §6.2 luật 1 + §6.1 D-09 (không bịa API).
- **Đảo ngược thế nào:** Nếu BE đổi sang scope theo bữa (Q11 của `meal-planning-core.md`), đổi route param sang `slotId` + sửa chuỗi `planningGuestScopeBanner`.
- **Cần người quyết lại không:** Có — thiết kế và BE đang lệch về ngữ nghĩa an toàn dị ứng (khách tuần vs khách 1 bữa); cần chốt ở phiên repo `ai-native`.
- **Đã đóng (2026-11-28, #201 `fix/201_ui-feedback`):** BE thêm khách theo từng bữa (`meal_guest_diners.slot_id` nullable, `GET/POST /v1/meal-plans/{planId}/slots/{slotId}/guest-diners`, `DELETE .../slots/{slotId}/guest-diners/{guestDinerId}`; response thêm `slotId`, `null` = cả tuần). FE bỏ icon khách trên thanh tiêu đề lịch tuần; mục "Khách ăn cùng bữa này" nằm ngay dưới điểm danh trong `MealSlotEditorScene`, mở `GuestDinerScene` theo route `/meal-plan/plan/:planId/slots/:slotId/guest-diners` (`GuestDinerStore.slotId`). Sửa dị ứng vẫn dùng `PUT /v1/meal-plans/{planId}/guest-diners/{id}/allergens` (BE tra theo plan). Route theo tuần giữ lại để tương thích nhưng không còn lối vào.

### OD-07 · #101 PR 1 — 3 finding LOW còn lại sau 3 vòng review (gom vào task dọn riêng)
- **Ngày:** 2026-10-19 · **Task:** #101 PR 1 · **Nhánh:** `feature/101_flexible-meal-planning`
- **Tình huống:** (1) Chưa có widget test bảo vệ điều kiện chỉ hiện nút 'Khách ăn cùng' khi `status == ready` — thiếu harness `WeeklyMealPlanScene`. (2) [ĐÃ LÀM 2026-10-19: banner hiện tên khách] Banner sau khi xoá chưa tự tắt khi thêm/sửa tiếp. (3) Xoá gặp 404 thì list đã tải lại nhưng dialog vẫn mở.
- **Đã chọn:** Hoãn — gom vào task dọn riêng. · **Theo:** §3 (tối đa 3 vòng) + §6.1 D-10.
- **Đảo ngược thế nào:** Làm trong PR 2 hoặc task dọn planning.
- **Cần người quyết lại không:** Không — người duyệt đã chốt hiện tên khách (2026-10-19).

### OD-08 · #101 PR 2 — candidate theo KẾ HOẠCH TUẦN + gắn theo sessionId, khác thiết kế §5.3/§6/§7.3
- **Ngày:** 2026-10-19 · **Task:** #101 PR 2 (slice 6–8) · **Nhánh:** `feature/101_candidate-repetition`
- **Tình huống:** BE thật `GET /meal-plans/{mealPlanId}/candidates` coi `mealPlanId` là id `meal_plans` (tuần, như OD-06); `MealPlanCandidateResponse` KHÔNG có `dishId/slotId/mealDate/mealTime` mà có `sessionId`; field là `algorithmRecommended` (không `is`); `softScoreBreakdown` là map `feature_breakdown` snake_case của AI (inventory_coverage, expiry_urgency, repetition_penalty…, weights, contributions, profile_version), không phải `{dietScore, expiringScore, weights:{diet,expiry,repeat}}`. Phiên join qua 409 có sessionId sentinel `__unknown__`.
- **Đã chọn:** Route `/meal-plan/plan/:planId/candidates?sessionId&slotId&dishId&noSession`. Biết sessionId thật → lọc 1 phiên; sentinel → hiện cả tuần nhóm theo phiên; món chưa mở phiên → rỗng + nút sinh. Sinh gợi ý dùng lại `MealPlanStore.openVoteSession` (không thêm `CandidateApi.generate`). Không có nút "Sinh gợi ý mới" khi đã có phiên (vote/open trả 409). Breakdown render động theo key, trọng số âm tô cảnh báo. · **Theo:** §6.2 luật 1 + §6.1 D-09.
- **Đảo ngược thế nào:** Nếu BE thêm `dishId` vào response hoặc trả sessionId ở `vote/result`, lọc theo dishId và bỏ chế độ cả tuần.
- **Cần người quyết lại không:** Có — thiết kế FE §5.3/§8.3 cần cập nhật theo shape thật; nên đề xuất BE trả `sessionId` ở `GET vote/result`.

### OD-09 · #101 PR 2 — 6 finding LOW còn lại sau 3 vòng review (gom vào task dọn riêng)
- **Ngày:** 2026-10-19 · **Task:** #101 PR 2 · **Nhánh:** `feature/101_candidate-repetition`
- **Tình huống:** (1) Chưa có widget test cho `MealSlotEditorScene._openCandidates` (món CONFIRMED không sinh gợi ý) — thiếu harness MealPlanStore. (2) `blockedReason` BE trả tiếng Việt hardcode kèm `allergen_derivation=UNVERIFIED`, FE hiện nguyên văn — cần BE trả mã lý do. (3) `AppStateView` hiện `error.message` tiếng Anh với ERR_UNKNOWN — sửa ở widget dùng chung. (4) Thứ tự feature theo key JSONB không cố định. (5) `_unwrap` lặp ở 4 Api planning (2 kiểu khác nhau) — nên có helper chung. (6) Nút ✨ không phản hồi khi `currentPlanId == null`.
- **Đã chọn:** Hoãn — gom vào task dọn riêng. · **Theo:** §3 (tối đa 3 vòng) + §6.1 D-10.
- **Đảo ngược thế nào:** Làm trong task dọn planning; (2) cần phiên BE.
- **Cần người quyết lại không:** Không.

### OD-10 · Tier-gate (slice 1–7) — lệch thiết kế theo BE thật; ngân sách §19 tách PR sau
- **Ngày:** 2026-10-19 · **Task:** tier-gate-screens (#96/#100) · **Nhánh:** `feature/tier-gate-screens`
- **Tình huống:** (1) `PATCH /households/members/{id}/role` trả **204** (thiết kế §7.1 đọc `data.role`). (2) `PATCH /households/me/tier` trả camelCase `householdId/tier/requiresTokenRefresh` (thiết kế viết snake_case). (3) Thiết kế dùng `MutationStatus` sealed — repo không có, dùng `FormStatus` + error observable như `FamilyStore` hiện có. (4) `SessionStore.refreshClaims()` bọc `refreshSession()` có sẵn, nuốt mọi lỗi (thiết kế chỉ nuốt `ApiException`). (5) Route `/family/tier-upgrade` đăng ký TRƯỚC `/family/:userId`.
- **Đã chọn:** Code theo BE thật + pattern repo. Phần ngân sách household (§19, `GET/PATCH /me/budget`) để PR riêng. · **Theo:** §6.2 luật 1 + §6.0 quy tắc 3.
- **Đảo ngược thế nào:** —
- **Cần người quyết lại không:** Không.

### OD-11 · Tier-gate — 7 finding LOW còn lại sau 3 vòng review (gom vào task dọn riêng)
- **Ngày:** 2026-10-19 · **Task:** tier-gate-screens · **Nhánh:** `feature/tier-gate-screens`
- **Tình huống:** (1) Đổi gói thành công nhưng `/auth/refresh` lỗi → toast báo gói mới, màn vẫn hiện gói cũ + nút cũ (trade-off Guard 4) — nên hiện banner 'đã đổi, đăng nhập lại để cập nhật'. (2) Chip 'Chỉ xem' ở MemberDetail cần roster đã tải; deep-link thẳng thì không hiện. (3) Badge MEMBER in chuỗi thô 'MEMBER' (code cũ, chưa l10n). (4) Banner lỗi hiện `ApiException.message` tiếng Anh với NetworkException (pattern toàn repo). (5) `FamilyApi` không `_unwrap` DioException trong Api (pattern cũ, store bù bằng storeApiException). (6) `TierUpdateResult` ép kiểu cứng `householdId`. (7) `applyHouseholdContext` không set `tier` khi refresh lỗi sau tạo/join household.
- **Đã chọn:** Hoãn — gom vào task dọn riêng. · **Theo:** §3 (tối đa 3 vòng) + §6.1 D-10.
- **Đảo ngược thế nào:** Làm trong task dọn profile/tier.
- **Cần người quyết lại không:** Không.

### OD-12 · Ngân sách household (tier-gate §19, #133) — lệch thiết kế theo BE thật + cấu trúc repo
- **Ngày:** 2026-10-19 · **Task:** #133 · **Nhánh:** `feature/133_household-budget`
- **Tình huống:** (1) `BudgetResponse` BE trả camelCase `householdId/period/amount/currency/updatedBy/updatedAt` (thiết kế §19.2 đọc snake_case `updated_by/updated_at`). (2) Thiết kế đặt `formatVnd` ở `lib/core/format/money.dart` — repo không có `lib/core`, đặt ở `lib/utils/money_format.dart` (cạnh helper dùng chung khác); `BudgetPeriod` ở `lib/domain/shared/budget_period.dart` đúng thiết kế, nhãn lấy từ l10n thay vì `displayName`. (3) Trạng thái tải/ghi dùng `FormStatus` (repo không có `MutationStatus`).
- **Đã chọn:** Code theo BE thật + cấu trúc repo. Recap (weekly-recap §17) khi làm phải import đúng 2 file dùng chung này, không tạo bản thứ hai. · **Theo:** §6.2 luật 1 + §6.0 quy tắc 3.
- **Đảo ngược thế nào:** Nếu chốt `lib/core/format`, chỉ cần di chuyển file + sửa import.
- **Cần người quyết lại không:** Không.

### OD-13 · Ngân sách household — 6 finding LOW còn lại sau 3 vòng review + quyết định parse số tiền
- **Ngày:** 2026-10-19 · **Task:** #133 · **Nhánh:** `feature/133_household-budget`
- **Quyết định parse (lệch Guard #16):** Guard #16 nói strip MỌI ký tự không phải chữ số; làm vậy biến `1500000.50` thành 150.000.050 (gấp 100 lần) âm thầm. Code chỉ nhận số thuần hoặc phân cách nghìn đúng nhóm 3 (`1.500.000`/`1,500,000`), bỏ hậu tố ₫/đ/VND; còn lại báo lỗi inline. Nên cập nhật Guard #16 ở repo tài liệu.
- **LOW còn lại:** (1) `period=unknown` + có `amount` vẫn hiện nhãn 'Ngân sách tuần', sheet chọn sẵn Tuần (BE hiện chỉ WEEKLY/MONTHLY). (2) Vuốt đóng sheet khi đang lưu mà PATCH lỗi → không có phản hồi nào. (3) `parseAmount` chấp nhận '1đ500' và dấu phân cách trộn lẫn ('1.500,000'). (4) `formatVnd(-0.4)` ra '-0 ₫' — đúng nguyên văn đặc tả weekly-recap §17.2, cần sửa đặc tả. (5) Chip 'VND' cứng + banner hiện nguyên `error.message` tiếng Anh (pattern chung module profile). (6) Thứ tự import chưa alphabet ở family_store/household_plan_strip.
- **Đã chọn:** Hoãn — gom vào task dọn riêng. · **Theo:** §3 (tối đa 3 vòng) + §6.1 D-10.
- **Đảo ngược thế nào:** Làm trong task dọn profile/budget; (4) và Guard #16 sửa ở repo ai-native.
- **Cần người quyết lại không:** Có — cập nhật Guard #16 theo quyết định parse ở trên.

### OD-14 · Recap lãng phí & chi tiêu (weekly-recap §17, #133) — lệch thiết kế theo BE thật
- **Ngày:** 2026-10-19 · **Task:** #133 recap · **Nhánh:** `feature/133_recap-spend-waste`
- **Tình huống:** (1) `WeeklyRecapResponse` BE trả camelCase (`wasteItemCount`, `spendByCategory`, `spendTrend[].weekStart`…) — thiết kế §17.2 viết snake_case. (2) `HouseholdTier.fromApi` đổi sang không phân biệt hoa/thường để claim 'premium' ra `lockedNeutral` đúng Guard #20/FIX MEDIUM-A4 (ảnh hưởng nhẹ tier-gate: chỉ là hint). (3) 10 field mới của `WeeklyRecapSummary` có giá trị mặc định (0/null/unknown) để payload cũ và các test cũ không vỡ. (4) Sparkline: đường ngân sách vẽ theo ngân sách tuần gần nhất có giá trị; tuần `spendTotal == null` là cột rỗng viền đứt.
- **Đã chọn:** Code theo BE thật. · **Theo:** §6.2 luật 1 + §6.0 quy tắc 3.
- **Đảo ngược thế nào:** —
- **Cần người quyết lại không:** Không.

### OD-15 · Recap lãng phí & chi tiêu — 8 finding LOW còn lại sau 3 vòng review (gom vào task dọn riêng)
- **Ngày:** 2026-10-19 · **Task:** #133 recap · **Nhánh:** `feature/133_recap-spend-waste`
- **Tình huống:** (1) `_fetchStreak` chỉ bắt ApiException — payload streak méo làm streak kẹt loading. (2) Nên đưa chuyển lỗi parse xuống `RecapApi._unwrap` thay vì ở Store. (3) catch-all không log stack trace. (4) `canSetBudget`/`spendDetailGate` đọc role/tier không qua observable → không rebuild khi claim đổi giữa chừng. (5) Quay về từ nâng cấp → `fetchAll` hiện skeleton, mất vị trí cuộn. (6) Nhánh `ratio > 1` trong `SpendSection.colorFor` là code chết. (7) Nhãn tuần sparkline `fontSize: 10` cứng, không qua AppTextStyles. (8) Assert `BudgetPeriod.fromApi('monthly')` lạc chỗ; ngưỡng màu 0.8 chưa có test riêng. Ghi chú tài liệu: §17.4 ghi `TierGateRoutes` (không tồn tại) — code dùng `ProfileFamilyRoutes.tierUpgrade`; mock-up state 11 tô cam ở đúng 80% trong khi văn bản ghi `<= 0.8` xanh.
- **Đã chọn:** Hoãn — gom vào task dọn riêng. · **Theo:** §3 (tối đa 3 vòng) + §6.1 D-10.
- **Đảo ngược thế nào:** Làm trong task dọn recap; 2 ghi chú tài liệu sửa ở repo ai-native.
- **Cần người quyết lại không:** Không.

### OD-16 · Task dọn LOW (gom OD-05/07/09/11/13/15) — đã làm & còn lại
- **Ngày:** 2026-10-19 · **Task:** dọn LOW FE · **Nhánh:** `chore/fe-cleanup-low-findings`
- **Đã làm:** 61 key l10n cho chuỗi cứng (shopping, dependent, inventory list/validate, mealplan tooltip/status, meal log, badge MEMBER); helper `apiErrorMessage` (ERR_NETWORK/ERR_UNKNOWN → copy l10n) dùng ở `AppStateView` + các màn planning/tier/budget; toast đổi gói nói rõ khi claim chưa cập nhật; nút ✨ báo khi chưa có kế hoạch tuần; `_unwrap` planning thống nhất `e.apiException`; streak recap bắt mọi lỗi.
- **Còn lại (cố ý):** nhãn `MealType` là dữ liệu (ghép vào description gửi BE); 'Thành viên' mặc định trong `UserSummary`; danh mục mua sắm là giá trị gửi BE; nhãn đơn vị `unit_option`; badge 'GUEST'; message `ERR_INVENTORY_NOT_FOUND` tạo ở FE store. **Phát hiện BE:** `meal_plan_slots` vẫn enum `MealTime` 3 bữa, `resolveEffectiveSlots` không được gọi → template bữa tự cấu hình (PR #30) chưa áp vào lịch tuần — cần phiên BE.
- **Đã chọn:** Hoãn phần còn lại. · **Theo:** §6.0 quy tắc 3 + §6.1 D-09.
- **Đảo ngược thế nào:** —
- **Cần người quyết lại không:** Có — báo BE việc áp template bữa vào `meal_plan_slots`.

### OD-17 · Task dọn LOW — finding còn lại sau 3 vòng review
- **Ngày:** 2026-10-19 · **Task:** dọn LOW FE · **Nhánh:** `chore/fe-cleanup-low-findings`
- **Tình huống:** (1) Tuổi người phụ thuộc tính bằng hiệu số năm → dư 1 tuổi khi chưa tới sinh nhật (lỗi cũ). (2) Ngày sinh ghép cứng d/m/y cho cả locale en. (3) Card nhật ký bữa hiện description thô còn tiền tố '[Bữa sáng]' (lỗi cũ). (4) `apiErrorMessage` chưa phủ `ERR_AUTH_UNKNOWN` ('Session expired'). (5) Tooltip 'Tải lại' → 'Làm mới' do dùng key chung. (6) `health_profile_screen` hiện tên field kỹ thuật từ `fieldErrors`. (7) ~10 màn ngoài diff còn hiện `error.message` thô: cooking_session_scene, calorie_confirm_sheet, monthly_history_scene, recipe_*, vote_session_scene, meal_suggestion_detail_scene, weekly_recap_scene.
- **Đã chọn:** Hoãn — gom vào task dọn tiếp theo. · **Theo:** §3 (tối đa 3 vòng) + §6.1 D-10.
- **Đảo ngược thế nào:** Áp `apiErrorMessage` cho các màn ở (7); sửa (1)(3) như bug riêng.
- **Cần người quyết lại không:** Không.

### OD-18 · Dọn nốt OD-17 — đã làm & còn lại
- **Ngày:** 2026-10-19 · **Task:** dọn OD-17 · **Nhánh:** `chore/fe-cleanup-od17`
- **Đã làm:** `apiErrorMessage` áp cho cooking_session_scene, calorie_confirm_sheet, monthly_history_scene (3 chỗ), meal_suggestion_detail_scene, vote_session_scene, weekly_recap_scene, recipe_detail_scene, recipe_list_scene (2 chỗ); `AuthExpiredException` (mọi 401) → `sessionExpiredError`; field lỗi hồ sơ sức khoẻ hiện nhãn l10n thay vì tên field kỹ thuật; tuổi người phụ thuộc tính đúng (`ageOn`), ngày sinh theo locale (`DateFormat.yMd`, như inventory_history_scene); card nhật ký bữa bỏ tiền tố '[Bữa sáng]' khỏi mô tả (`stripMealTypePrefix`).
- **Còn lại:** chưa có widget test cho snackbar lỗi cooking chỉ hiện 1 lần/instance (cần dựng Get + WakelockPlus); snackbar cooking 'Thử lại' chỉ xoá lỗi, không retry, và sau khi snackbar tự ẩn thì `actionError` vẫn còn mà không có UI (có từ trước); `ageOn` trả số âm nếu BE trả ngày sinh ở tương lai; tooltip 'Tải lại' → 'Làm mới' (chấp nhận); `ocr_store` truyền `'SAVE_FAILED'` như mã lỗi (không hiển thị thô).
- **Đã chọn:** Hoãn phần còn lại. · **Theo:** §6.0 quy tắc 3.
- **Đảo ngược thế nào:** —
- **Cần người quyết lại không:** Không.

### OD-19 · Đi chợ — nhập giá khi tick (#133, shopping-list-screen §9.4); phạm vi PR
- **Ngày:** 2026-10-19 · **Task:** shopping price capture · **Nhánh:** `feature/shopping-complete-price-delete`
- **Tình huống:** Đề xuất ban đầu gồm xoá món + sinh danh sách từ kế hoạch tuần + sửa món, nhưng `shopping-list-screen.md` §2 ghi rõ DELETE / form sửa đầy đủ / generate là NGOÀI phạm vi; FE hiện không gọi DELETE nên thay đổi breaking (body `{version}`) của BE #55 chưa ảnh hưởng. Assignee (#134) cần thêm `FamilyBinding fenix` + luồng online-only → tách PR sau.
- **Đã chọn:** PR này chỉ làm nhập giá: cột Drift `price` (schema v5, ALTER chỉ khi đi từ v4), `toggle(price)` gửi `price`+`currency: VND` chỉ khi có giá và chỉ chiều PENDING→COMPLETED, hàng đợi offline mang giá trong payload, tile hiện giá bằng `formatVnd` (hậu tố ₫ thống nhất toàn app thay vì 'đ' của thiết kế). · **Theo:** §6.0 quy tắc 2–3 + §6.1 D-09.
- **Đảo ngược thế nào:** Thêm DELETE/generate khi có thiết kế FE riêng.
- **Cần người quyết lại không:** Có — có cần thiết kế FE cho xoá món / sinh danh sách từ kế hoạch tuần không.

### OD-20 · Nhập giá đi chợ — finding LOW còn lại sau 3 vòng review
- **Ngày:** 2026-10-19 · **Task:** shopping price capture · **Nhánh:** `feature/shopping-complete-price-delete`
- **Đã thêm ngoài OD-19:** banner `shoppingPriceNotSaved` (AM-TB-4) khi toggle có giá bị BE từ chối (409 version / 400 validation) ở cả đường online lẫn drain — entry stale bị bỏ khỏi hàng đợi thay vì kẹt; toggle khi row còn PENDING_TOGGLE luôn đi qua coalesce kể cả online.
- **Còn lại:** (1) drain vẫn kẹt với `ERR_SHOP_ITEM_NOT_FOUND`/`ERR_SHOP_LIST_NOT_ACTIVE` (lỗi cũ, không liên quan giá). (2) Race: huỷ cặp đúng lúc drain đang gửi T1 → T1 vẫn tới server, ý định bỏ tick bị mất.
- **Đã chọn:** Hoãn. · **Theo:** §3 (tối đa 3 vòng) + §6.1 D-10.
- **Đảo ngược thế nào:** Task dọn hàng đợi shopping riêng.
- **Cần người quyết lại không:** Không.

### OD-21 · Gán người đi mua (#134, shopping-list-screen §9.5) — lệch thiết kế
- **Ngày:** 2026-10-19 · **Task:** #134 · **Nhánh:** `feature/134_shopping-assignee`
- **Tình huống:** (1) Thiết kế muốn chip assignee **disabled** khi offline; `ConnectivityService` chỉ có `isOnline()` async + stream 'có mạng lại', không có trạng thái online reactive → kiểm mạng lúc bấm, offline thì snackbar 'Cần mạng để giao việc' (store vẫn chặn lần 2). Chip vẫn disabled khi `isPendingSync` hoặc đang gửi (Guard #18). (2) Filter 'Của tôi' giữ ở state của scene (giống filter trạng thái hiện có) thay vì observable trong store; badge `assignedToMeCount` tính cục bộ trong store. (3) Áp blueprint B1: `FamilyBinding` đổi sang `fenix: true`; `ShoppingListBinding` lazyPut `FamilyStore` fenix + picker degrade khi chưa đăng ký. (4) Drift v6 thêm `assigned_to` (ALTER khi từ v4/v5). (5) `ERR_SHOP_ITEM_VERSION_CONFLICT` khi gán → sync lại + snackbar lỗi.
- **Đã chọn:** Như trên. · **Theo:** §6.0 quy tắc 3.
- **Đảo ngược thế nào:** Khi có observable online ở ConnectivityService, đổi sang disable chip + hint tĩnh.
- **Cần người quyết lại không:** Không.

### OD-22 · Gán người đi mua — finding LOW còn lại sau 3 vòng review
- **Ngày:** 2026-10-19 · **Task:** #134 · **Nhánh:** `feature/134_shopping-assignee`
- **Tình huống:** (1) Mất mạng sau khi mở picker → `assign()` trả false không lỗi, không snackbar 'Cần mạng'. (2) Chip disabled do `isPendingSync` nuốt tap im lặng — thiết kế §14 muốn hint 'Đang đồng bộ…'. (3) Dòng 'Tôi nhận' không lọc whitelist role — REMOTE_VIEWER tự gán sẽ ăn 400 + snackbar sai ngữ cảnh. (4) Chip 'Của tôi (0)' luôn hiện số, thiết kế chỉ hiện badge khi > 0. (5) Roster từ cache thiếu người → chip skeleton mãi, không đường nạp lại. (6) Điều kiện 'gán cho tôi' lặp ở scene + store (nên gom vào `ShoppingItem.isAssignedToMe`). (7) Thiếu test: 409 VERSION_CONFLICT khi gán, filter 'Của tôi' không đổi summary, mở picker từ /shopping không qua /family. **Ghi chú:** version guard của `sync()` chỉ áp cho món nhận PATCH gán trong lúc sync đang chạy (Demo Mode reset về v1 mỗi lần mở app nên guard chung theo version là sai).
- **Đã chọn:** Hoãn — gom vào task dọn shopping. · **Theo:** §3 (tối đa 3 vòng) + §6.1 D-10.
- **Đảo ngược thế nào:** Task dọn shopping riêng (gộp OD-20).
- **Cần người quyết lại không:** Không.
- **Đã xử lý ở #134 (2026-11-25, `feature/134_quick-action-background`, shopping-list-screen §9.7):** (1)(2)(3)(4)(6) đã làm ở OD-23 — #134 kiểm lại, giữ nguyên (picker đang mở KHÔNG tự đóng khi mất mạng, chỉ báo lúc chọn). (5) chip đã giao cho người khác: roster lỗi / roster từ cache thiếu người / không có `FamilyStore` → nhãn trung tính 'Đã giao' (không còn skeleton treo); roster đang tải → skeleton, chạm không phản hồi; roster lỗi → chạm nạp lại `loadRoster(keepCurrent: true)` rồi mở picker. (7) thêm test 409 `ERR_SHOP_ITEM_VERSION_CONFLICT` khi gán (store + UI: snackbar, không dialog, sync lại, Drift không đổi) và test filter 'Của tôi' không đổi số; mở picker không qua /family đã có test degrade (không `FamilyStore`). Thêm badge tab Đi chợ = `assignedToMeCount` (ẩn khi 0, `99+`, Observer riêng quanh bottom nav); nhãn đọc dùng tên tab thật 'Đi chợ' (thiết kế ghi 'Mua sắm').

### OD-23 · Dọn màn đi chợ (gộp OD-20 + OD-22) — đã làm
- **Ngày:** 2026-10-19 · **Task:** dọn shopping · **Nhánh:** `chore/shopping-cleanup-od20-od22`
- **Đã làm:** (1) `sync()` reconcile: row SYNCED mà server không còn trả → xoá cục bộ (§16 #16), row PENDING_* giữ cho drain. (2) Drain gặp `ERR_SHOP_ITEM_NOT_FOUND`/`ERR_SHOP_LIST_NOT_ACTIVE` → bỏ entry + xoá row, không chặn entry sau (có giá thì báo mất giá). (3) Race huỷ cặp lúc T1 đang bay → sau khi T1 về, nếu entry đã bị huỷ thì xếp toggle đảo lại từ state server. (4) Mất mạng sau khi mở picker → snackbar 'Cần mạng để giao việc'. (5) Bấm chip lúc đang đồng bộ → snackbar 'Đang đồng bộ…'. (6) 'Tôi nhận' chỉ khi role của chính mình thuộc whitelist (roster thắng, fallback JWT). (7) Badge 'Của tôi' chỉ hiện số khi > 0. (8) Mở picker khi roster lỗi hoặc từ cache → nạp lại. (9) `ShoppingItem.isAssignedTo` dùng chung cho badge + filter.
- **Ghi chú test:** fake `list()` trả rỗng giờ có nghĩa 'server đã xoá hết' (reconcile) — các test cũ đổi sang mirror dữ liệu cục bộ / server có món.
- **Đã chọn:** Như trên. · **Theo:** §6.0 quy tắc 3.
- **Đảo ngược thế nào:** —
- **Cần người quyết lại không:** Không.

### OD-24 · Dọn màn đi chợ — finding LOW còn lại sau 3 vòng review
- **Ngày:** 2026-10-19 · **Task:** dọn shopping · **Nhánh:** `chore/shopping-cleanup-od20-od22`
- **Tình huống:** (1) Drain gặp NOT_FOUND/LIST_NOT_ACTIVE vẫn bật banner 'giá chưa lưu — tick lại' dù row đã bị xoá; đường online không bật → không nhất quán, cần copy riêng. (2) `assign()` trả false khi row vừa bị reconcile xoá → snackbar 'Đang đồng bộ…' sai ngữ cảnh. (3) Mở picker khi roster từ cache → `loadRoster()` đặt Loading, chip nháy về skeleton; BE lỗi liên tục thì mỗi lần mở lại gọi thêm request. (4) Drain coi mọi BusinessException của CREATE (trừ IN_PROGRESS) là vĩnh viễn — nếu BE thêm 429 thì món bị xoá oan (OAS hiện chưa có 429). (5) Đảo lại sau race theo ngược trạng thái server; giá nhập lại trong lúc T1 đang bay bị mất. (6) Thiếu test UI: snackbar khi assign false, badge 'Của tôi' không số, nạp lại roster từ cache. (7) Lỗi cũ ngoài diff: `add()` online bị server từ chối xoá món + đóng sheet không báo.
- **Đã chọn:** Hoãn. · **Theo:** §3 (tối đa 3 vòng) + §6.1 D-10.
- **Đảo ngược thế nào:** Task dọn shopping tiếp theo.
- **Cần người quyết lại không:** Có cho (1) — câu chữ banner khi món đã bị xoá.

### OD-25 · On-device AI runtime (Epic 13, on-device-ai-runtime.md) — làm Slice 1/4/5/6, KHÔNG chọn runtime NN
- **Ngày:** 2026-10-19 · **Task:** #115 · **Nhánh:** `feature/on-device-ai-runtime`
- **Tình huống:** Người duyệt đã đồng ý thêm `tflite_flutter`/`onnxruntime_flutter`, nhưng Guard #2/§4.3 cấm chốt runtime khi chưa benchmark trên thiết bị vật lý (Q5), chưa có ngưỡng (Q2), chưa có model đã train (§14 mục 4). → KHÔNG thêm 2 package này ở lượt này.
- **Đã làm:** `AIResult<T>` + 2 mã `ERR_ONDEVICE_*` tách biệt; `ConnectivityGate` bọc `ConnectivityService` sẵn có (không thêm listener); `ModelRegistry` đọc `metadata.json` + verify SHA-256 (tự viết `lib/utils/sha256.dart` — package `crypto` ngoài danh sách D-05; có test vector FIPS), degrade theo từng task; `HybridAIRunner` viết bảng quyết định §8 MỘT lần cho mọi repository; Task 4 `OnDeviceMealSelectionRuleEngine` (lọc cứng dị ứng trước, xếp hạng mềm sau, tái chuẩn hoá khi thiếu tín hiệu — §6.4 AMEND) + `MealSelectionRepository`; `OfflineModeBanner`/`AIResultSourceBadge` (dùng `FeatureBanner`); wiring bootstrap; package `assets/models/rule_based_selection/v1`.
- **Lệch thiết kế:** (1) `MealCandidate` thêm `allergenTags` (null = chưa kiểm chứng → bị LOẠI khi household có dị ứng cần tránh) — thiếu nó không lọc cứng được. (2) Checksum là của file payload (`payloadFile` trong manifest), không phải của chính metadata.json (vòng tròn). (3) `isDegraded` = success && onDevice (kết quả lỗi không hiện banner, §9.3). (4) Trọng số `rules_config.json` là placeholder (Q1). (5) Receipt OCR / calorie / repetition: chưa có repository — engine báo `ERR_ONDEVICE_MODEL_UNAVAILABLE`; calorie cần nguồn `nutrition_table.json` (Q6).
- **Đã chọn:** Như trên. · **Theo:** Guard #2 + §6.0 quy tắc 2–3 + D-05.
- **Đảo ngược thế nào:** Slice 2 (benchmark thiết bị thật) → chốt runtime ở decision-log D1 → thêm package + engine cho 3 task NN.
- **Cần người quyết lại không:** Có — Q1 (trọng số), Q2 (ngưỡng benchmark), Q5 (thiết bị chuẩn), Q6 (nguồn nutrition table), owner train model.

### OD-26 · On-device AI — finding còn lại sau 3 vòng review
- **Ngày:** 2026-10-19 · **Task:** #115 · **Nhánh:** `feature/on-device-ai-runtime`
- **Tình huống:** (1) `cloud == null` lúc online vẫn chạy on-device → `isDegraded` = true → banner 'chế độ offline' hiện dù có mạng (cần cờ kiểu `isFallback` tách khỏi §9.3). (2) Payload hash trên main isolate + giữ trong RAM cả đời app — vô hại với rules_config, cần xem lại khi có model NN vài MB. (3) So khớp dị ứng phân biệt hoa/thường, chưa chuẩn hoá — chưa xác nhận là bug (cần đối chiếu định dạng id dị ứng ở OAS). (4) `loadIfNeeded` gọi 2 lần (runner + engine). (5) `?? 0` ở trọng số là code chết sau khi `fromConfig` đã bắt buộc đủ key. (6) Thư mục untracked `web/`, `windows/` + dòng `web/**` trong analysis_options ngoài phạm vi task — KHÔNG đưa vào PR này.
- **Đã sửa ở vòng 3:** `.gitattributes` `assets/models/** -text` (autocrlf làm lệch checksum); `ModelRegistry.bootstrap()` chạy song song các task. Vòng 2: dời `AllergenDerivation` sang `lib/domain/shared/` (tầng data không phụ thuộc scenes; file cũ re-export).
- **Đã chọn:** Hoãn. · **Theo:** §3 (tối đa 3 vòng) + §6.1 D-10.
- **Đảo ngược thế nào:** Khi feature đầu tiên tiêu thụ `MealSelectionRepository` / khi có model NN.
- **Cần người quyết lại không:** Có cho (1) — banner khi chạy cục bộ lúc online; (3) — định dạng id dị ứng.

### OD-27 · Dọn OD-18 (cooking retry + tuổi người phụ thuộc) — đã làm & còn lại
- **Ngày:** 2026-10-20 · **Task:** dọn OD-18 · **Nhánh:** `chore/cleanup-od18`
- **Đã làm:** 'Thử lại' trên snackbar lỗi cooking gọi lại ĐÚNG thao tác vừa lỗi (advance → quay về bước hiện tại trước; complete; resync) — abandon không có 'Thử lại' (dialog Huỷ bỏ vẫn mở); thao tác mới huỷ retry cũ; snackbar ẩn → dọn `actionError`; lỗi bị xoá/thay → ẩn snackbar cũ (SnackBar có action là persist trên Flutter 3.47); ngày sinh tương lai → chỉ hiện ngày, không tuổi âm. Test widget snackbar 1 lần/instance, retry thật, tuổi.
- **Còn lại:** (1) Cơ chế snackbar nên chuyển sang `reaction` theo `actionError` trong State (bỏ Expando + post-frame; hide hiện có thể ẩn nhầm snackbar khác đang xếp trước). (2) Mọi ApiException của advance/complete đều có 'Thử lại', kể cả lỗi chắc chắn lặp lại (AuthExpired, 404) — cần danh sách non-retryable như phần load. (3) Retry complete không quay về bước hiện tại như retry advance. (4) Retry resync không bật cờ loading → nút chính vẫn bấm được. (5) `canRetryAction` đọc field thường, không Observable.
- **Đã chọn:** Hoãn. · **Theo:** §3 (tối đa 3 vòng) + §6.1 D-10.
- **Đảo ngược thế nào:** Task dọn cooking tiếp theo.
- **Cần người quyết lại không:** Có cho (2) — lỗi nào được 'Thử lại'.

### OD-28 · Dọn OD-27 (snackbar lỗi cooking) — đã làm & còn lại
- **Ngày:** 2026-10-20 · **Task:** dọn OD-27 · **Nhánh:** `chore/cooking-od27`
- **Đã làm:** Snackbar lỗi thao tác chuyển sang `reaction` theo `actionError` trong State (bỏ Expando/post-frame; chỉ đóng snackbar khi đã hiện — `onVisible`); bị snackbar khác đẩy ra thì xếp hiện lại, không xoá lỗi; rời màn → dọn lỗi + đóng snackbar. Không 'Thử lại' cho AuthExpired, ValidationException, `ERR_SESSION_NOT_FOUND`, `ERR_SESSION_NO_HOUSEHOLD` (người duyệt chốt 2026-10-20). Retry complete quay về bước hiện tại; `isResyncing` (bộ đếm) khoá nút chính; kết quả advance/resync về muộn sau abandon/complete/dispose bị bỏ (không timer mồ côi); `canRetryAction` là Observable.
- **Còn lại:** (1) Snackbar lỗi đang XẾP HÀNG lúc rời màn chớp ~250ms ở màn trước rồi tự đóng (Flutter không gỡ riêng được 1 snackbar trong hàng). (2) Bản debug + TalkBack: đóng snackbar trong `dispose` có thể báo setState khi cây khoá. (3) Chưa có test cho advance về muộn sau abandon và 2 resync chồng nhau. (4) Mã non-retryable lặp 2 mã với `_nonRetryableLoadErrorCodes`.
- **Đã chọn:** Hoãn. · **Theo:** §3 (tối đa 3 vòng) + §6.1 D-10.
- **Đảo ngược thế nào:** Nếu cần triệt để (1)(2): đổi snackbar lỗi thành banner inline trong Observer.
- **Cần người quyết lại không:** Không.

### OD-29 · Chip giao việc khoá khi offline (đảo ngược OD-21 (1)) — đã làm & còn lại
- **Ngày:** 2026-10-20 · **Task:** #134 · **Nhánh:** `feature/134_assignee-offline-chip`
- **Đã làm:** `ConnectivityService.isOnlineNow` (MobX Observable, cập nhật theo `onConnectivityChanged` và mỗi lần `isOnline()`); chip giao việc disabled + bấm hiện 'Cần mạng để giao việc' khi offline, đúng shopping-list-screen §9.5; bấm chip đang khoá thì kiểm lại mạng thật (stream lỡ sự kiện → chip tự mở); `isOnline()` thấy offline thì ghi `_wasOffline` để lần có mạng sau vẫn phát `onConnectivityRestored`.
- **Còn lại:** (1) Bấm chip khoá mà kiểm lại thấy đã online → chip mở nhưng lần bấm đó không mở picker (phải bấm lại). (2) Sau await trong `onDisabledTap` vẫn đọc `item.isPendingSync` lúc build. (3) Test: chip đọc `ConnectivityService` thật, store dùng fake riêng — nên đưa trạng thái online vào 1 nguồn. (4) 3 biến cùng theo dõi online (`_wasOffline`, `_online`, `ConnectivitySignal`). (5) `Get.find<ConnectivityService>()` mỗi dòng lúc build.
- **Đã chọn:** Hoãn. · **Theo:** §3 (tối đa 3 vòng) + §6.1 D-10.
- **Đảo ngược thế nào:** Task dọn shopping tiếp theo.
- **Cần người quyết lại không:** Có cho (1) — có mở picker luôn khi kiểm lại thấy online không.
- **Đã xử lý ở #134 (2026-11-25):** (1) đã làm ở OD-32 (bấm chip khoá, kiểm lại thấy online → mở picker luôn); #134 kiểm lại code + test 'stream LỠ sự kiện…' (assert picker mở), giữ nguyên theo shopping-list-screen §9.7(c). (2)–(5) chưa đụng.

### OD-30 · Chia sẻ + quản lý danh mục đi chợ (#69, shopping-share-category.md) — lệch thiết kế theo code thật
- **Ngày:** 2026-10-20 · **Task:** #69 · **Nhánh:** `feature/69_shopping-share-category`
- **Tình huống:** (1) Repo KHÔNG có `QuickAddSheet`/ô nhập category tự do/`knownCategories` như thiết kế giả định — sheet thêm món là `_showAddDialog` trong scene với hàng ChoiceChip cố định → chip gợi ý = category local (màu, thứ tự người dùng) + category đã dùng trên món + bộ mặc định cũ, không trùng (hoa/thường). (2) Lỗi validate của `CategoryStore` là enum `CategoryError` dịch qua l10n thay vì `String` tiếng Việt (luật không hardcode text); vẫn KHÔNG phải ApiException (Guard #9). (3) Không có package `uuid` → id `cat-<micros>-<rand>` như id tạm của shopping. (4) Flutter 3.47: `ReorderableListView.onReorder` deprecated → dùng `onReorderItem` (đã trừ sẵn chỉ số) — bước -1 của Guard #6 không còn áp dụng. (5) Row Drift đặt `@DataClassName('ShoppingCategoryRow')` để không trùng model domain. (6) Chuỗi share text lấy từ l10n, truyền vào builder qua `ShoppingShareLabels` (builder vẫn pure, Guard #7). (7) Sửa kèm: dropdown đơn vị trong sheet thêm món tràn ngang với nhãn dài → `isExpanded: true`.
- **Đã chọn:** Như trên. · **Theo:** §6.0 quy tắc 2–3 + AGENTS.md (không hardcode text, không thêm package ngoài D-05).
- **Đảo ngược thế nào:** Khi BE có category CRUD/share-link (Q1/Q2 của thiết kế) → thiết kế lượt riêng.
- **Cần người quyết lại không:** Không.
- **Cập nhật 2026-11-29 (nhánh `fix/realtime-sync-ui`):** Đã GỠ phần danh mục khỏi UI đi chợ — bỏ nút "Quản lý danh mục", màn `/shopping/categories`, `CategoryStore`/DAO/widget, và hàng chip "Phân loại *" (không còn bắt buộc chọn) trong sheet thêm món; ô món không hiện category nữa. GIỮ: field `ShoppingItem.category` + parse API, bảng Drift `shopping_categories` (tránh migration schema), nhóm theo category trong share text. Liên quan OD-31 (1)–(4), (7) và OD-32 (1) phần `CategoryStore` không còn áp dụng.

### OD-31 · Chia sẻ + danh mục đi chợ (#69) — finding còn lại sau 3 vòng review
- **Ngày:** 2026-10-20 · **Task:** #69 · **Nhánh:** `feature/69_shopping-share-category`
- **Đã sửa trong 3 vòng:** xoá/sắp xếp optimistic + trả đúng snapshot khi ghi lỗi + snackbar; sortOrder mới = max+1 (không trùng sau khi xoá); `update()` chỉ ghi tên + màu; lỗi đọc/ghi Drift → `saveFailed` (không kẹt dialog); stream lỗi → màn hiện lỗi + thử lại; nạp lại cùng household không nháy loading, gọi song song không rò subscription.
- **Còn lại:** (1) `CategoryStore.dispose()` không được GetX gọi khi xoá instance `lazyPut(fenix)` — cùng kiểu `ShoppingStore` hiện có. (2) Đổi household khi tab đi chợ đã dựng → chip category không nạp lại tới khi mở màn quản lý. (3) `/shopping/categories` mở trực tiếp (deep link/web reload) → `Get.find<CategoryStore>()` crash — đúng ràng buộc Guard #11 (chỉ push từ màn đi chợ). (4) Giới hạn 100 đếm theo UTF-16 (khớp BE) còn ô nhập đếm theo ký tự hiển thị — emoji lệch. (5) Share text ghép số lượng + đơn vị không dấu cách ('2cái'), theo đúng mẫu §11. (6) Hàm định dạng số lượng lặp ở 3 nơi. (7) Thêm category đọc bảng 2 lần.
- **Đã chọn:** Hoãn. · **Theo:** §3 (tối đa 3 vòng) + §6.1 D-10.
- **Đảo ngược thế nào:** Task dọn shopping tiếp theo.
- **Cần người quyết lại không:** Có cho (5) — có thêm dấu cách '2 cái' không.

### OD-32 · Dọn đi chợ (OD-29 + OD-31) — đã làm & còn lại
- **Ngày:** 2026-10-20 · **Task:** dọn shopping · **Nhánh:** `chore/shopping-cleanup-od29-od31`
- **Đã làm:** bấm chip giao việc đang khoá mà kiểm lại thấy có mạng → mở picker luôn (đọc lại món mới nhất sau await; món đã bị gỡ/đang gán thì không mở); share text '2 cái' (người duyệt chốt 2026-10-20), đơn vị rỗng không thừa khoảng trắng; mở sheet thêm món nạp lại danh mục (đổi household → xoá danh mục cũ ngay; rollback ghi lỗi không đè sang household mới); gom `formatQuantity`/`formatQuantityWithUnit` vào `lib/utils/quantity_format.dart` (vô cực/NaN không crash).
- **Còn lại:** (1) **`ShoppingStore` và `CategoryStore` không tự theo dõi `session.householdId`** — đổi household khi tab đi chợ đã dựng thì danh sách món vẫn của household cũ (có từ trước, cần reaction trong store — đổi vòng đời store). (2) Món tạo offline vừa đồng bộ xong trong lúc kiểm mạng đổi id (`local-…` → id server) → vẫn báo 'đang đồng bộ'. (3) Bấm nhanh 2 lần có thể mở 2 picker (cả đường onTap cũ). (4) Đang gán (`isAssigning`) mà bấm chip khoá → báo 'đang đồng bộ' (sai lý do, cần chuỗi mới). (5) Hàm định dạng số lượng còn ở `recipe_detail_scene`, `ocr_item_card`, `calorie_confirm_sheet`.
- **Đã chọn:** Hoãn. · **Theo:** §3 (tối đa 3 vòng) + §6.1 D-10.
- **Đảo ngược thế nào:** (1) task riêng: store nghe `householdId` bằng reaction.
- **Cần người quyết lại không:** Có cho (1) — duyệt đổi vòng đời store.

### OD-33 · Store permanent bám household (đảo ngược OD-32 (1)) — đã làm & còn lại
- **Ngày:** 2026-10-20 · **Task:** OD-32 (1) · **Nhánh:** `fix/household-scoped-store-reset`
- **Đã làm:** `ShoppingStore`/`InventoryStore` (permanent, sống qua logout) tự nghe `session.householdId` bằng MobX `reaction` (cùng pattern `RealtimeStore`): đổi household/logout → huỷ luồng Drift cũ, xoá dữ liệu + lỗi + bộ lọc cũ, nghe lại; `init()` idempotent theo household. Sync/drain của household cũ về muộn: không reconcile-xoá kho household mới, không ghi lỗi sang household mới, drain dừng khi household đổi (không gửi thao tác h1 bằng token h2) và chạy bù drain cho household mới. Các store `fenix` khác được tạo lại sau `offAllNamed`.
- **Còn lại:** (1) Request đang bay đúng lúc đổi household không huỷ được — nếu server nhận thì vẫn lọt. (2) Đổi A→B→A trong lúc sync: điều kiện so household vẫn đúng → có thể reconcile nhầm (cần số đếm thế hệ/epoch). (3) `add`/`toggle`/`assign` đang chạy dở vẫn ghi lỗi không kiểm household. (4) Ô tìm kiếm kho không có controller → sau reset vẫn hiện chữ cũ. (5) Logic bám household chép ở 2 store — nên gom mixin/epoch khi có store thứ 3. (6) Các nhánh sửa ở vòng 3 (drain dừng/chạy bù, `_isSyncing`) chưa có test riêng.
- **Đã chọn:** Hoãn. · **Theo:** §3 (tối đa 3 vòng) + §6.1 D-10.
- **Đảo ngược thế nào:** Task riêng: epoch dùng chung cho mọi tác vụ bất đồng bộ theo household.
- **Cần người quyết lại không:** Không.

### OD-34 · Áp quyết định OD-24 (1) + OD-26 (1)(3) — đã làm & còn lại
- **Ngày:** 2026-10-20 · **Task:** quyết định người duyệt 2026-10-20 · **Nhánh:** `chore/decisions-od24-od26`
- **Đã làm:** OD-26 (1) — `AIResult.offlineFallback` (bắt buộc truyền ở `fromOnDevice`/`runOnDevice`); `isDegraded` chỉ khi chạy on-device VÌ offline → không banner "chế độ offline" lúc online. OD-26 (3) — so khớp dị ứng không phân biệt hoa/thường + bỏ khoảng trắng (trong rule engine). OD-24 (1) — lý do mất giá thành tập `PriceLostReason {stale, itemDeleted, listClosed}`, banner hiện đủ mọi lý do: "Món đã bị xoá trên máy khác…", "Danh sách đã sang tuần mới…" (câu theo khuyến nghị, người duyệt giao chọn), cả đường online lẫn drain; không ghi lý do sang household khác.
- **Còn lại:** (1) Mỗi lần tick xoá mọi lý do mất giá — kể cả lý do drain vừa báo (hành vi cũ). (2) Chuẩn hoá dị ứng mới ở rule engine — model/parse (`MealSuggestion`, candidate) vẫn giữ chuỗi gốc; chưa xử lý 'TREE NUT' vs 'TREE_NUT' (chưa rõ định dạng BE). (3) Exclusion rỗng sau trim vẫn tính là ràng buộc (giữ vì an toàn hơn).
- **Đã chọn:** Hoãn phần còn lại. · **Theo:** §3 + §6.1 D-10.
- **Đảo ngược thế nào:** (2) chuẩn hoá ở tầng parse khi chốt định dạng mã dị ứng với BE.
- **Cần người quyết lại không:** Không.

### OD-35 · Epoch household dùng chung (đảo ngược OD-33) — đã làm & còn lại
- **Ngày:** 2026-10-20 · **Task:** OD-33 · **Nhánh:** `fix/household-epoch-od33`
- **Đã làm:** mixin `HouseholdScoped` (`lib/stores/household_scoped.dart`): reaction theo `householdId` + epoch tăng mỗi lần đổi household và khi dispose; `ShoppingStore`/`InventoryStore` dùng chung, bỏ code chép. Sync/drain/add/toggle/assign/báo mất giá/`_isSyncing` so epoch (đúng cả A→B→A); drain dừng + chạy bù chỉ khi store còn bind; ô tìm kiếm kho có controller, tự xoá khi store reset. Test: A→B→A, drain dừng/chạy bù, `_isSyncing`, lỗi household cũ, dispose, ô tìm.
- **Còn lại:** (1) 2 lần sync CÙNG household chạy chồng: lần xong trước tắt `isSyncing` của lần kia (có từ trước). (2) Shopping `sync()` không kiểm epoch sau `list()` (list truyền householdId tường minh — rủi ro thấp). (3) Test chờ bằng delay cố định 20ms — có thể chập chờn trên CI chậm. (4) Epoch tăng 2 lần mỗi lần đổi (reaction + rebind) — cố ý phòng hờ.
- **Đã chọn:** Hoãn. · **Theo:** §3 + §6.1 D-10.
- **Đảo ngược thế nào:** —
- **Cần người quyết lại không:** Không.

### OD-36 · Thiết kế bổ sung: 409 `ERR_INSUFFICIENT_STOCK_FOR_RECIPE` ở màn nấu (đóng OD-04)
- **Ngày:** 2026-11-19 · **Task:** #81 (epic #7) · **Nhánh:** `feature/81_cooking-shortfall`
- **Tình huống:** OAS `cooking-session.yaml` [AMEND OD-04, 2026-10-20]: `POST /complete` thiếu kho → 409 `ERR_INSUFFICIENT_STOCK_FOR_RECIPE` + `error.details.missingIngredients[]` (`ingredientName`, `requiredQuantity`, `availableQuantity`, `shortfallQuantity`, `unit`), rollback toàn phần, session vẫn `IN_PROGRESS`; gọi lại `?allowShortfall=true` để hoàn tất dù thiếu. FE còn theo OAS cũ (luôn 200) nên 409 này rơi vào snackbar "Thử lại" → bấm lại nhận đúng 409 đó, lặp mãi. `cooking-session-screen.md` (§6, §7, §8) chưa có nhánh này; repo này chỉ đọc DOCS nên thiết kế bổ sung ghi ở đây, phiên `ai-native` chép vào §8 + mock state 11.
- **Đã chọn (thiết kế):**
  1. **Network:** `ApiError`/`ApiException` thêm `details` (`Map<String, dynamic>?`, tuỳ chọn) — `ErrorMappingInterceptor` chuyển nguyên `error.details`. Không đổi phân loại exception.
  2. **Domain + mapper:** `MissingIngredient` (5 field trên, key camelCase). `mapMissingIngredients(details)` chịu lỗi: thiếu `details`/sai kiểu → list rỗng, bỏ qua item hỏng — không throw.
  3. **Api:** `complete(sessionId, {allowShortfall = false})`; chỉ gửi query `allowShortfall=true` khi true.
  4. **Store:** `complete()` bắt `BusinessException` mã trên (chỉ khi `allowShortfall == false`) → `shortfall = mapMissingIngredients(e.details)`; **không** set `actionError`, phase giữ `active`, timer/WakeLock giữ nguyên, kho không đổi. `completeWithShortfall()` xoá `shortfall` rồi gọi `complete(allowShortfall: true)`; lỗi của lần này vào `actionError` với "Thử lại" gọi lại đúng `allowShortfall: true`. `dismissShortfall()` xoá `shortfall`. Nếu BE vẫn trả mã này khi `allowShortfall=true` → coi là lỗi thường (snackbar, không "Thử lại") để không lặp.
  5. **View:** reaction theo `shortfall` mở bottom sheet `ShortfallSheet` — tiêu đề "Kho không đủ nguyên liệu", câu "Chưa trừ gì khỏi kho…", mỗi dòng: tên + "Cần · Có · Thiếu {qty} {unit}" (cả dòng màu lỗi, có chữ "Thiếu" — không chỉ dựa vào màu; đơn vị enum → nhãn l10n g/ml/quả/cái, dùng chung với màn kết quả); list rỗng → câu chung "Không lấy được danh sách chi tiết". 2 nút: **"Hoàn tất dù thiếu"** (chính) và **"Quay lại nấu"** (phụ). Vuốt/back đóng sheet = "Quay lại nấu". Hoàn tất dù thiếu thành công → màn `completed` hiện có (badge thiếu = mock state 8). Text qua `context.l10n`.
  6. **Demo adapter:** `complete` thiếu kho mà không có `allowShortfall=true` → 409 kèm `details`, khớp OAS.
  7. **Test:** mapper (`details` đủ/thiếu/hỏng); store (409 → `shortfall`, phase active, không `actionError`; hoàn tất dù thiếu → gọi `allowShortfall=true`, phase completed; dismiss; lỗi lần 2 → retry giữ `allowShortfall`; 409 lặp khi `allowShortfall=true` → không lặp); widget (sheet hiện tên/số lượng, 2 nút, list rỗng); interceptor giữ `details`.
- **Ngoài phạm vi (ghi lại):** `IngredientDeduction.skipReason` (OAS có, FE chưa map) — chưa hiển thị "bỏ qua do đơn vị".
- **Theo:** §6.2 luật 1 (OAS thật thắng) + §6.0 quy tắc 2.
- **Đảo ngược thế nào:** Bỏ nhánh catch trong `complete()` + xoá `ShortfallSheet`; `details` để nguyên (tuỳ chọn, vô hại).
- **Cần người quyết lại không:** Không — phiên `ai-native` chỉ cần chép mục này vào `cooking-session-screen.md` §6.2/§7/§8 + mock.

### OD-37 · #81/#80 — finding còn lại sau review + điểm nghi ngờ ở recipe (ngoài phạm vi)
- **Ngày:** 2026-11-19 · **Task:** #81 (epic #7) · **Nhánh:** `feature/81_cooking-shortfall`
- **Tình huống:** Review code vòng 1 (1 MEDIUM + 6 LOW) đã sửa hết trong PR này. Khi viết test recipe (#80) phát hiện 3 điểm nghi ngờ, chưa chứng minh là bug: (1) `recipe_store.dart:207` — `toggleFavorite` lỗi vẫn gán `_error` dù list đã refresh trong lúc chờ → banner lỗi cũ trên list mới; (2) `recipe_store.dart:159` chỉ bắt `ApiException` — JSON hỏng (TypeError) có thể kẹt loading; (3) thiết kế `recipe-list-detail-screens.md` §17.1 ghi body `is_favorite`, code gửi `isFavorite` (code đúng camelCase, tài liệu cần sửa). Ngoài ra `IngredientDeduction.skipReason` (OAS có) FE chưa map/hiển thị. Review vòng 2 (APPROVE) còn 2 LOW ở test recipe: debounce dùng timer thật (chậm ~1.3s, nên `fakeAsync`); `recipe_detail_store_test.dart` chưa trả `Get.testMode` và nên dùng `addTearDown` cho `dispose`.
- **Đã chọn:** Hoãn — gom vào task dọn riêng. · **Theo:** §6.1 D-10 + §6.0 quy tắc 3.
- **Đảo ngược thế nào:** —
- **Cần người quyết lại không:** Không — (3) chỉ cần phiên `ai-native` sửa tài liệu.
- **Đã xử lý ở #134 (2026-11-25, recipe-list-detail-screens §17 L1):** (1) lỗi favorite chỉ ghi `_error` khi list vẫn cùng thế hệ (`generation == _generation`) — lỗi về muộn sau `refresh()` thành công không còn để lại banner lỗi. **Lệch §17 luật 1** ('không bao giờ ghi `_error`'): repo chưa có `FavoriteErrorPresenter`/snackbar cho card nên bỏ hẳn sẽ làm lỗi favorite im lặng — giữ banner ở cùng thế hệ. (2) `_fetchPage` thêm `catch (_)` → `ServerException('ERR_UNKNOWN')`, status thoát loading (cả tab Yêu thích + loadMore). **Phần B (#134):** đã thêm `catch (_)` rollback đúng trục cho `RecipeStore.toggleFavorite` (cùng luật thế hệ, lỗi = `ServerException('ERR_UNKNOWN')`) và `RecipeDetailStore.toggleFavorite`/`setRating` (§17 luật 2) + test `TypeError`. **Còn lại:** presenter snackbar riêng cho favorite (`FavoriteErrorPresenter`).

### OD-38 · #16 Firebase Auth + Google Sign-In — làm theo thiết kế fe-app-shell §9, lệch issue
- **Ngày:** 2026-11-20 · **Task:** #16 · **Nhánh:** `feature/16_firebase-google-signin`
- **Tình huống:** Issue #16 viết theo bản nháp cũ (`FirebaseAuthService`, `AuthStore.isLoggedIn/currentUser/isLoading`, có iOS). Code trên main đã làm theo `fe-app-shell.md` §9 (D7): `GoogleAuthGateway` mỏng chỉ trả Firebase ID token, trạng thái đăng nhập ở `SessionStore`, `Firebase.initializeApp()` trong `bootstrap.dart` trước `runApp` (lỗi → `UnavailableGoogleAuthGateway`). Repo không có `ios/`; `android/app/google-services.json` đang bị commit (AC yêu cầu gitignore).
- **Đã chọn (người duyệt chốt 2026-11-20):**
  1. **Map tên AC → code thật, không tạo class trùng:** `FirebaseAuthService.signInWithGoogle/signOut` → `GoogleAuthGateway`; `idToken` → giá trị trả về của `signInWithGoogle()` (không giữ getter riêng — token chỉ dùng 1 lần cho `POST /auth/google`); `currentUser` của Firebase → không lộ ra (BE là nguồn sự thật về user); `AuthStore.isLoggedIn/currentUser` → `SessionStore.isAuthenticated/currentUser`; `isLoading` → `AuthStore.isSubmitting`; `error` → `AuthStore.error`.
  2. **Gateway:** `null` CHỈ khi người dùng huỷ picker. Đăng nhập Firebase xong mà không lấy được ID token → ném `GoogleAuthTokenMissingException` (map `ERR_AUTH_GOOGLE_TOKEN_MISSING`), không được nuốt thành "huỷ".
  3. **`google-services.json`:** gỡ khỏi git (`git rm --cached`, file trên máy giữ nguyên) + `.gitignore` cùng `GoogleService-Info.plist`, `lib/firebase_options.dart`. `android/app/build.gradle.kts` chỉ apply plugin `com.google.gms.google-services` khi file tồn tại → máy không có file vẫn build được, Firebase init lỗi → Google không dùng được, demo bằng email + OTP (§6.1 D-01). README có mục hướng dẫn lấy file + SHA-1. File vẫn còn trong lịch sử git cũ.
  4. **iOS:** hoãn — không tạo `ios/`; AC build iOS + URL scheme để mở.
  5. **Test (mocktail):** gateway (thành công trả token, huỷ → null, thiếu token → throw, signOut gọi cả GoogleSignIn + FirebaseAuth, Unavailable → throw); `AuthStore.googleSignIn` (thành công → session set + `isAuthenticated`, huỷ → không lỗi + không gọi API, Firebase unavailable/thiếu token/lỗi API → `error` đúng mã); `logout` gọi `signOut` của gateway.
  6. **Lỗi native (đổi NGAY trong gateway, store không import kiểu lỗi SDK):** `FirebaseAuthException(network-request-failed)` / `PlatformException(network_error)` → `NetworkException`; `PlatformException(sign_in_failed)` (thường thiếu SHA-1) → `GoogleAuthUnavailableException`; mã khác giữ nguyên; `ERR_AUTH_GOOGLE_TOKEN_MISSING` là mã phía client, dùng chung copy `google_token_invalid` (S2.4). Đây là **lệch có chủ ý** so với code mẫu §9 (`user?.getIdToken()` null rơi về nhánh huỷ).
  7. **Verify bắt buộc:** `flutter build apk --debug` cả khi có lẫn khi thiếu `google-services.json`.
- **Ngoài phạm vi / còn mở:** khối `coreLibraryDesugaring` bị lặp trong `build.gradle.kts` (vô hại) — để task dọn. `google-services.json` vẫn trong lịch sử git (`f128001`, `37d4153`) — không xoá lịch sử; nên giới hạn API key Android theo package `com.smartkitchen.mobile` + SHA-1 trong Google Cloud Console. Integration test "`/auth/status`" của issue: endpoint không có trong OAS → không áp dụng. AC iOS → #16 chỉ đóng được một phần (hoặc tách issue con).
- **Gửi phiên `ai-native`:** cập nhật fe-app-shell §9 (bỏ nhánh null-token = huỷ) + §13 (gateway đã đăng ký trong bootstrap), fe-onboarding §14/§19 thêm `ERR_AUTH_GOOGLE_TOKEN_MISSING`.
- **Theo:** §6.0 quy tắc 2 (thiết kế thắng phỏng đoán) + §6.1 D-01.
- **Đảo ngược thế nào:** commit lại file JSON + bỏ điều kiện plugin; muốn đúng tên issue thì thêm façade `FirebaseAuthService` bọc gateway.
- **Cần người quyết lại không:** Không — đã chốt. Phiên `ai-native` nên cập nhật issue #16/§9 ghi chú tên thật.

### OD-39 · #29 — lệch thiết kế có chủ ý + finding còn lại sau review vòng 2
- **Ngày:** 2026-11-25 · **Task:** #29 (FE-3 vá gap) · **Nhánh:** `feature/29_profile-gaps`
- **Tình huống:** Review code vòng 2 APPROVE (`reports/29/code-review-20261125_v2.md`), còn 1 lệch thiết kế và 1 finding LOW chưa xử lý.
- **Đã chọn:**
  1. **L4 — 403 ở `MemberDetailScreen`:** hiện lỗi tại chỗ + nút "Đóng" (không "Thử lại") theo mock S12.12, thay vì toast + `Get.back()` như `profile-family-screens.md` §10.5. Lý do: mock là thứ user nhìn thấy; quay lại tự động làm mất ngữ cảnh lỗi.
  2. **N1 (LOW) — race `saveProfile`:** rời màn khi PUT A đang bay, mở lại và lưu PUT B; nếu A về sau B thì `SessionStore` bị ghi đè bằng bản cũ (`profile_store.dart:269-279`). Cửa sổ rất hẹp, server vẫn đúng (B là bản cuối) → **Hoãn — gom vào task dọn riêng**.
  3. **L5 (một phần):** avatar 40×40 ở `member_row.dart` giữ số cứng vì chưa có token kích thước.
- **Theo:** §6.0 quy tắc 2 (mock/thiết kế), §5 (không tiện tay sửa ngoài phạm vi).
- **Đảo ngược thế nào:** L4 đổi `member_detail_screen.dart` sang toast + back; N1 so `seq` trước khi `updateCurrentUser` ở nhánh PUT đã gửi.
- **Cần người quyết lại không:** Không — `profile-family-screens.md` §10.5/§12/§14 đã cập nhật theo S12.12 (nhánh docs `docs/29_profile-family-gaps`).

### OD-40 · #68 — lệch mock có chủ ý + việc ngoài phạm vi
- **Ngày:** 2026-11-25 · **Task:** #68 (receipt scan) · **Nhánh:** `feature/68_receipt-scan`
- **Tình huống:** Review code vòng 1 (`reports/68/code-review-20261125_v1.md`) L4: khi bị từ chối quyền camera/thư viện, mock màn 5 chỉ có "Mở cài đặt" — user cấp quyền xong quay lại app không có cách chọn ảnh tiếp. Review thiết kế vòng 2 cũng phát hiện lỗi điều hướng tương tự (`Get.until` theo tên route trong khi Mua sắm/Kho là tab trong shell) có thể tồn tại ở luồng OCR kho #57.
- **Đã chọn:**
  1. Màn scan khi từ chối quyền: "Mở cài đặt" + "Thử lại" (gọi lại `pickAndScan`). Thiết kế `shopping-receipt-scan.md` §13/§14 đã cập nhật theo.
  2. Lỗi điều hướng nghi vấn ở #57: **Hoãn — gom vào task dọn riêng / mở issue mới**, không sửa trong #68.
  3. Finding LOW review vòng 2 (`reports/68/code-review-20261125_v2.md`): N1 body 200 hỏng → `ServerException('ERR_UNKNOWN')` được coi là retryable dù retry cùng key nhận lại cache hỏng; N2 nút "Thử lại" ở panel quyền chỉ thử lại cùng nguồn ảnh (chưa cho đổi sang thư viện); N3 catch ở `commitMatched` không log → **Hoãn — gom vào task dọn riêng**.
  4. Issue #68 ghi snake_case, `household_id`/`shopping_list_id`, lỗi "ảnh mờ", badge `< 0.8`: code theo OAS/BE thật (camelCase, household từ JWT, ảnh mờ = 200 danh sách rỗng → màn empty, badge `< 0.9` do BE chỉ trả matched ≥ 0.85).
- **Theo:** §6.0 quy tắc 2, §6.2 (OAS thắng mô tả issue), §5 (không tiện tay sửa ngoài phạm vi).
- **Đảo ngược thế nào:** (1) bỏ nút "Thử lại" ở panel quyền; (3) đổi hằng ngưỡng badge.
- **Cần người quyết lại không:** Không.

### OD-41 · #48 FCM — giữ contract thật, xin quyền sau đăng nhập, lệch issue
- **Ngày:** 2026-11-25 · **Task:** #48 · **Nhánh:** `feature/48_fcm-permission-flow`
- **Tình huống:** Issue #48 ghi `PATCH /api/v1/users/me/fcm-token {fcm_token, platform, device_id}`, "hỏi quyền khi khởi động lần đầu", và `Get.toNamed(data['route'])`. Cả ba mâu thuẫn với contract, thiết kế và BE đã ship.
- **Đã chọn (user chốt 2026-11-25):**
  1. Giữ `POST /api/v1/devices/register {deviceToken, platform}` (`inventory-alert-scheduler.yaml`). Không có `device_id` vì bảng `user_devices` không có cột này.
  2. Logout gọi `FirebaseMessaging.deleteToken()` best-effort. BE chưa có API gỡ token.
  3. Xin quyền **một lần sau lần đăng nhập đầu**: sheet giải thích → dialog OS; lưu cờ `notification_permission_asked` (secure storage); đọc lại quyền khi app resumed.
  4. Tap điều hướng qua allow-list `NotificationTarget`, không dùng chuỗi trong payload (`inventory-management.md` §20.3(d)). `type` lạ → `/notifications`.
  5. Danh sách thông báo chỉ giữ trong phiên; `/notifications` là màn tối giản.
- **Theo:** thiết kế `fcm-notification-flow.md` v1.2 (ai-native), §6.0 quy tắc 2.
- **Đảo ngược thế nào:** đổi `DeviceApi` sang endpoint khác; `NotificationStore.shouldShowRationale` bỏ điều kiện `isAuthenticated` để hỏi trước đăng nhập.
- **Ghi chú (review code #48 v1):** (a) iOS giữ `.foreground` cho `MARK_USED`/`DISCARD` — bỏ nó cần `onDidReceiveBackgroundNotificationResponse` + Dio/token trong isolate nền; làm cùng Q2. (c) `deleteToken` có timeout 10s nhưng không huỷ được lời gọi plugin; offline lâu có thể vô hiệu token của người đăng nhập kế tiếp — chưa kiểm trên thiết bị, xử lý cùng Q1. (b) `/notifications` không dùng `ViewState`/`AppStateView`: dữ liệu chỉ ở bộ nhớ, không có loading/error fetch — chỉ empty/list + banner quyền/lỗi đăng ký.
- **Cần người quyết lại không:** Không. Còn mở: API gỡ token ở BE (Q1), iOS (Q2), lưu lâu dài danh sách (Q3).

### OD-42 · #117 hợp đồng đóng gói model on-device — checksum, payload chưa ship, appMinVersion
- **Ngày:** 2026-11-25 · **Task:** #117 · **Nhánh:** `feature/117_model-packaging-contract`
- **Tình huống:** Issue #117 yêu cầu đủ 4 package, mỗi package có `metadata.json` hợp lệ, và `mlkit-bundled` có checksum. Nhưng OD-25 (#115) đã chọn checksum của file payload. 3 task NN chưa có model và dữ liệu thật. `appMinVersion` muốn kiểm thì cần `package_info_plus`, mà gói này ngoài D-05.
- **Đã chọn (user chốt 2026-11-25; thiết kế `on-device-ai-runtime.md` §5.4):**
  1. `mlkit-bundled`: checksum là SHA-256 của metadata chuẩn hoá, đã bỏ field `checksumSha256`. Runtime khác giữ checksum payload như OD-25. Hàm Dart `canonicalManifestJson` là nguồn sự thật; `tool/model_manifest_checksum.py` sinh checksum và có test khoá hash.
  2. `calorie_estimate` và `repetition_score` khai payload với `checksumSha256: null`, nên task unavailable với lý do `payloadNotShipped` (chỉ chạy cloud). Không đóng gói dữ liệu giả.
  3. `appMinVersion` so với hằng `AppVersion.current` (`lib/constants/app_version.dart`). Có test khoá hằng này khớp pubspec.
  4. `rule_based_selection/v1/metadata.json` sửa tại chỗ (§5.4.5, payload không đổi): thêm đủ field, `appMinVersion` đổi 1.0.0 → 0.1.0. Giữ 1.0.0 thì task tự tắt, vì app đang là 0.1.0.
- **Lệch AC:** AC "cả 4 `isAvailable == true`" chỉ đạt với bộ asset giả trong test. Asset thật cho 2/4 task (`receipt_ocr`, `rule_based_selection`). `receipt_ocr` khả dụng nhưng engine vẫn báo model chưa có, cho tới khi có benchmark (Guard #2).
- **Đảo ngược thế nào:** ship payload thật thì tạo `v2`, điền checksum và shape, rồi tăng `ModelRegistry.defaultVersions`.
- **Cần người quyết lại không:** Không. Còn mở: nguồn `nutrition_table.json` (Q6), pipeline train `repetition_score`.

### OD-43 · #93 — quyết định ngoài thiết kế + việc hoãn sau review code vòng 1
- **Ngày:** 2026-11-25 · **Task:** #93 (app performance audit) · **Nhánh:** `feature/93_performance-audit`
- **Tình huống:** Review code vòng 1 (`reports/93/code-review-20261125_v1.md`) LOW-4 yêu cầu ghi OD cho dev dep ngoài danh sách D-05; đồng thời một số phần của thiết kế `app-performance-audit.md` chưa làm được trong nhánh này hoặc đã đổi sau review.
- **Đã chọn:**
  1. **Dev dep `vm_service: any`** (`pubspec.yaml`, dev_dependencies): ngoài danh sách D-05 nhưng đã có sẵn dạng phụ thuộc bắc cầu (qua `integration_test`, `flutter_driver`, `leak_tracker` — `flutter pub deps`) → khai báo trực tiếp để harness đọc heap qua VM service (§6.7/D20), không kéo thêm gói mới.
  2. **S2/S3 realtime (F1/F2 sau `runApp`, timeout WS, T1.2–T1.4) + `PERF_MARKS` (§6.4):** ~~Hoãn tới khi #48 merge~~ → **ĐÃ LÀM sau khi #48 merge** (`main` `ac50bae`, nhánh đã fast-forward). `bootstrap.dart` (bản #48): giữ `Get.put<RealtimeStore>` trước `runApp`, xoá reaction auth trùng, `init()` chạy sau frame đầu qua `startRealtimeAfterFirstFrame` (`lib/app/realtime_startup.dart`, không await, log `name: 'bootstrap'`); `RealtimeStore.init()` single-flight/idempotent; `RealtimeService` single-flight `connect`, `channelFactory`/`readyTimeout`, `kWsReadyTimeout = 10s`, đóng socket mồ côi + guard `identical`; mốc `perf.session.start/end`, `perf.runApp` khi `PERF_MARKS=true`. Không đụng notification (#48), không thêm timeout session. Test T1.1–T1.4, T2.1–T2.3 + test WS `ready` treo mãi vẫn render frame đầu.
  3. **Timeout bootstrap phiên (session bootstrap timeout):** bỏ khỏi #93 — là hành vi auth, không phải hiệu năng → **đề xuất mở issue auth riêng**.
  4. **Notification (FCM/quyền thông báo):** thuộc #48, #93 không đụng.
  5. **Số đo thiết bị §11:** còn "chưa đo (cần thiết bị)" — harness `integration_test/performance_test.dart` đã sẵn; điền số khi có máy thật chạy `--profile`.
  6. **Amend D21 (cache width ảnh):** HIGH-1 review — chỉ set `memCacheWidth` nhưng tính `cacheW = round(max(w, h × 2.0) × dpr)` (`kAppCachedImageMaxAspect = 2.0`), `memCacheHeight` vẫn `null`. Lý do: ảnh ngang trong ô vuông/dọc bị `BoxFit.cover` co theo chiều cao, chỉ lấy `w` sẽ decode thiếu pixel → mờ. Test T4.4.
- **Theo:** §6.0 quy tắc 2, §5 (không tiện tay sửa ngoài phạm vi), §6.7/D20.
- **Đảo ngược thế nào:** (1) bỏ `vm_service` khỏi dev_dependencies + bỏ `_readHeap` (đo heap tay bằng DevTools); (6) đổi `kAppCachedImageMaxAspect` hoặc quay về `w × dpr`.
- **Phiên `ai-native` (đã làm trong docs PR #93):** amend D21 ở `app-performance-audit.md` §7.2 và `image-caching-strategy.md`; ghi OD #93 vào `docs/planning/open-decisions.md`.
- **Cần người quyết lại không:** Không — (3) cần người tạo issue auth riêng.

### OD-44 · #119 repository Receipt OCR + Calorie estimate: endpoint thật, cloud inject, tra bảng calo
- **Ngày:** 2026-11-25 · **Task:** #119 · **Nhánh:** `feature/119_receipt-calorie-repository`
- **Tình huống:** Pseudocode của issue #119 gọi `POST /api/v1/inventory/receipt-scan` (JSON base64). BE không có endpoint này; #38 dùng `POST /api/v1/inventory-items/scan` (multipart). BE cũng chưa có endpoint ước tính calo cho món đã có tên. OCR chạy trên máy cần ML Kit, nằm ngoài D-05 và Guard #2 bắt phải benchmark trước.
- **Đã chọn** (user chốt 2026-11-25; thiết kế `on-device-ai-runtime.md` §6.5):
  1. Cả 2 repository chạy qua `HybridAIRunner`, không chép lại bảng §8. Phần cloud được inject dưới dạng hàm.
  2. OCR cloud qua adapter `receiptOcrCloudScan(OcrApi)` (đặt ở scenes/inventory/ocr/data), idempotency key = `sha256(ảnh)`. Có mất thông tin `category`/dedup (D11).
  3. Calo: `estimate(items, {cloud})` với cloud tuỳ chọn. Engine tra bảng `nutrition_table.json` bằng Dart thuần: so khớp chính xác, giữ dấu, không fuzzy; món không khớp nhận kcal 0 / confidence 0 nhưng vẫn giữ trong kết quả.
  4. Engine OCR vẫn là stub (`modelUnavailable`). `ReceiptLineParser` đã viết sẵn kèm test.
  5. Chưa đăng ký DI vì chưa có consumer, giống `MealSelectionRepository`.
- **Lệch AC/manual test:** trên build thật, OCR offline và ước tính calo (kể cả khi online, vì không có cloud) đều trả `ERR_ONDEVICE_MODEL_UNAVAILABLE`, do bảng calo chưa ship (Q6) và OCR chưa có runtime. Chỉ test bằng payload/engine giả mới chứng minh được logic.
- **Ghi chú (review code #119):** `sha256(ảnh)` của adapter chạy trên UI isolate (~30–60ms với ảnh 2MB trên PC). Khi có consumer thì chuyển sang `Isolate.run`.
- **Đảo ngược thế nào:** ship `calorie_estimate/v2` có bảng thật; chọn runtime OCR sau benchmark rồi thay stub trong `OnDeviceInferenceEngineImpl`.
- **Cần người quyết lại không:** Không. Còn mở: Q6 (nguồn bảng calo), Q8 (khớp `rawName` với inventory).

### OD-45 · #120 Repetition score — rules-only thay tflite, khớp công thức BE, cloud null
- **Ngày:** 2026-11-25 · **Task:** #120 · **Nhánh:** `feature/120_repetition-score-repository`
- **Tình huống:** Issue #120 ghi "wiring `model.tflite` qua `OnDeviceInferenceEngine`", nhưng model repetition chưa train/chưa ship (v1 `checksumSha256: null`, pipeline train chưa có owner — Q4) và repo chưa có runtime tflite; cũng chưa có endpoint cloud chấm điểm danh sách món.
- **Đã chọn (user chốt 2026-11-25):**
  1. Port 1:1 `MealRepetitionScorer` (BE `meal-planning-core.md` §4) sang Dart, runtime **rules-only**: package `assets/models/repetition_score/v2` (`repetition_rules.json` + checksum), `ModelRegistry.defaultVersions` 1→2; v1 giữ nguyên. Lệch chữ issue và K4 của #117 có chủ ý.
  2. Điểm rời rạc: lần nấu gần nhất trong window `[ref−14, ref−1]` ≤ 7 ngày → 1.0, 8–14 → 0.5, còn lại 0.0 (nhánh Jaccard 0.3 tắt như BE v1). `withinWindowDays` = 14, một nguồn hằng số trong Dart.
  3. `referenceDate` tuỳ chọn (mặc định hôm nay theo clock inject); ngày quy về Asia/Ho_Chi_Minh; khoá món so `trim().toLowerCase()`. Consumer phải truyền slot đã CONFIRMED theo `slotDate` để khớp BE.
  4. `cloud` = hàm inject tuỳ chọn, hiện `null` (OD-26 → on-device, `offlineFallback=false`). Test nhánh cloud dùng hàm giả, không mock Dio (chưa có endpoint).
  5. Chưa đăng ký DI (chưa có consumer); Task 4 nhận `null` khi lỗi, không điền 0.0.
- **Theo:** thiết kế `on-device-ai-runtime.md` §6.6 Amendment #120, §6.0 quy tắc 2.
- **Đảo ngược thế nào:** khi có model/endpoint thật → package v3 runtime NN hoặc truyền hàm `cloud`; đổi `defaultVersions`.
- **Cần người quyết lại không:** Không. Manual test "nấu 2 lần → điểm tăng" của issue không đúng với công thức (số lần không đổi điểm) — ghi trong PR.

### OD-46 · #134 quick-action chạy nền (Android) + mutex refresh liên isolate — lệch/hoãn
- **Ngày:** 2026-11-25 · **Task:** #134 phần B · **Nhánh:** `feature/134_quick-action-background`
- **Tình huống:** Làm theo `inventory-management.md` §20.3 Amendment #134 A0–A11 + Guard 18/19/25–27. Một số điểm không làm được/không làm trong phạm vi.
- **Đã chọn:**
  1. **Chỉ Android (E1).** iOS giữ `DarwinNotificationActionOption.foreground` cho `MARK_USED`/`DISCARD`; nhánh UI isolate `_applyQuickAction` + snackbar giữ cho iOS. Android không còn snackbar quick-action — kết quả hiện trên notification (S0–S8).
  2. **E2E chờ BE #130 (E2):** `supportsQuickActions` không gửi, `DeviceApi` không đụng. Kiểm bằng fixture `test/fixtures/notification/` + unit/widget test. **Chưa** smoke test trên thiết bị (terminated/máy bay/RT revoke/bấm 2 lần/xoá khỏi recents, đo biên storage 2 s — A10 hàng "thủ công").
  3. **Deep link S5/S6 bỏ `item` (Q-E2):** payload có `smartkitchen://inventory?item=<id>` nhưng `NotificationTarget` không mang tham số ⇒ mở list Tồn kho, không focus item.
  4. **Không `shared_preferences` (E6):** cờ pending-sync, guard in-flight, lease khoá = file trong `<appSupport>/notification_bg/` (`path_provider`). Web: `InProcessLock` (không file system).
  5. S7 dùng lại key có sẵn `notificationNoNetwork` ("Không có mạng — hãy thử lại") thay vì thêm key "Không có mạng — thử lại"; thêm 4 key mới (S0/S5/S6/S8).
  6. `QuickActionApiImpl`: `DioException` không mang `ApiException` (vd. bị cancel khi không có ErrorMappingInterceptor) ⇒ `ServerException('ERR_UNKNOWN')` thay vì `TypeError` do cast. Runner phân loại `ServerException` mã `ERR_UNKNOWN` = S8, mã khác (5xx) = S7.
  7. `SessionStore`/`TokenRefreshInterceptor` nhận `RefreshGate?` tuỳ chọn; null ⇒ khoá trong isolate (test cũ không đổi). Production `bootstrap()` truyền chung 1 `RefreshGate(FileLeaseLock)`. `bootstrap()` không có RT ⇒ không xoá storage (giữ hành vi cũ); `refreshSession()` khác `refreshed` (kể cả `lockTimeout`) ⇒ ném `gate.error` nếu có (vd. lỗi gốc do `tryAcquire` ném), không có thì ném `StateError` (`session_store.dart` `refreshSession`).
  8. Test ngân sách dùng thời lượng thật ngắn (100–200 ms) thay `fakeAsync` (không thêm dev dependency).
  9. **Rủi ro M2 (review 2026-11-25) — chưa đổi code:** `RefreshGate` cắt request bằng `CancelToken` khi hết budget, nhưng huỷ ở client không huỷ được việc BE đã xử lý. Nếu BE đã xoay RT1→RT2 mà response về sau budget (isolate nền chỉ ≤ 3 s, mạng di động chậm) thì storage vẫn giữ RT1 đã bị thu hồi ⇒ lần refresh kế tiếp `ERR_AUTH_005` ⇒ **logout không do người dùng**. Ở main rủi ro này đã có từ trước (timeout 10/20 s), nền chặt hơn. **Câu hỏi cho BE:** `/auth/refresh` có cửa sổ ân hạn (grace) cho RT *vừa* xoay không (dùng lại RT1 trong vài giây ⇒ trả lại cặp RT2/AT2 thay vì 401)? Có ⇒ rủi ro gần như hết. Không ⇒ cân nhắc nâng budget nền (vẫn giữ TTL > budget + 2 s, nền ≤ 5 s < `mainWait` 6 s). Đề nghị phiên `ai-native` bổ sung vào A11.
  10. **TTL theo giờ hệ thống (L3):** lease so `at` với `DateTime.now` (2 isolate không chung đồng hồ đơn điệu). Chỉnh giờ / NTP nhảy tới > 12 s đúng lúc đang giữ khoá ⇒ lease sống bị steal ⇒ 2 bên cùng gửi 1 RT ⇒ 1 bên `rejected` ⇒ main logout. Rất hiếm, chấp nhận, không đổi code.
  11. **Hot restart (L4, chỉ debug):** hot restart đúng lúc đang refresh để lại lease cùng pid ⇒ `bootstrap()` sau đó chờ 6 s ⇒ `lockTimeout` ⇒ về login (token còn) cho tới khi lease quá TTL 12 s. Không phải bug. Không làm "owner không có trong registry của isolate ⇒ stale": isolate nền cùng pid có registry riêng nên cách đó sẽ steal lease đang sống ⇒ dùng RT 2 lần ⇒ logout thật.
  12. **Review fix 2026-11-25:** `release()` của lease/guard thử lại `delete()` 5 lần (backoff 20→80 ms) rồi `developer.log` — trên Windows xoá file đang bị bên chờ mở đọc ném sharing violation, trước đây bị nuốt ⇒ lease nằm tới hết TTL (H1). Fallback `InProcessLock` của `FileLeaseLock` chỉ cho lượt lỗi thư mục, lượt sau thử lại (L2). Catch-up kho: cờ mang marker duy nhất, xoá theo kiểu so-rồi-xoá, cờ bị ghi mới giữa lúc sync ⇒ chạy thêm lượt (tối đa 3) (M1); chỉ xoá cờ khi đã sync thật — có household, epoch không đổi, không `syncError` (L1). Còn cửa sổ dưới mili-giây giữa đọc lại và `delete()` (file system không có compare-and-delete).
  13. **Web:** `cross_isolate_lock.dart`/`bg_files.dart`/`inventory_catch_up.dart` import `dart:io`, `dart:isolate`, `IsolateNameServer` nhưng `flutter build web --release` vẫn build được (kiểm 2026-11-25); runtime web dùng `InProcessLock` và không `listen()` port (`kIsWeb` trong `bootstrap()`), catch-up gặp lỗi `path_provider` thì log và giữ nguyên.
- **Theo:** decision-log #134 E1–E10, F1–F12; quyết định user 2026-11-25.
- **Đảo ngược thế nào:** iOS: bỏ `.foreground` + nối runner nền khi có `ios/`. Focus item: đổi `NotificationTarget` thành class có payload. Khi BE #130 bật field: #48 thêm `supportsQuickActions` vào `DeviceApi`.
- **Cần người quyết lại không:** Không. Rủi ro còn lại giữ nguyên A11 (steal kép, mất RT khi process bị giết ngay sau ghi, runner bị OS cắt ⇒ đứng ở S0, demo adapter riêng của isolate nền).
### OD-46 · #125 màn hồ sơ phụ thuộc — chỗ lệch/bổ sung so với thiết kế v1.2
- **Ngày:** 2026-11-25 · **Task:** #125 · **Nhánh:** `feature/125_dependent-profile-screens`
- **Tình huống:** Thiết kế `dependent-profile-screens.md` v1.2 §16 để ngỏ hoặc có chỗ nếu làm đúng từng chữ sẽ gây lỗi; agent tự chốt theo hướng an toàn rồi đi tiếp.
- **Đã chọn:**
  1. **Phản ứng 403 `ERR_DEP_002`** (§16.5): KHÔNG gọi `loadDependentDetail(id)` mà gọi `_refreshPermissions(id)` = `loadRoster(keepCurrent)` + `getDependent(id)` rồi patch detail/list tại chỗ. Lý do: `loadHealthProfile` gặp 403 mà gọi lại `loadDependentDetail` sẽ lặp vô hạn nếu client vẫn tính ra có quyền; đồng thời không reset health về Loading (giữ giá trị form đang nhập). UI vẫn chuyển Blocked khi quyền tính lại `false`.
  2. **`canSaveAllergensFor(id)`** thêm điều kiện detail của đúng id đã Success và `canEditHealthOf(detail)`; **`loadHealthProfile(id)`** tự no-op khi không có quyền (Guard 2 chặn ngay tại store, không chỉ ở UI).
  3. `dependentErrorMessage(l10n, e, {fallback})` thêm tham số `fallback` để sheet tạo dùng `dependentSaveFailed`, list dùng `dependentLoadFailed` (§16.11 giữ 2 key này nhưng §16.5 không nói chỗ dùng).
  4. Thêm `widgets/dependent_state_views.dart` (not-found + blocked dùng chung 3 màn) và `DependentStore.ensureRoster()` (UI không gọi thẳng `FamilyStore`, Guard 3) — ngoài cây file §16.4.
  5. Card trong FamilyScreen: chữ "+ Thêm hồ sơ" = icon `add` + `dependentAddProfile` (không hardcode "+"). Nút "Sửa hồ sơ sức khỏe" trên detail dùng key `healthProfileEditTitle` (cùng copy mock-up). Tiêu đề màn dị ứng lúc chưa có tên dùng `healthProfileAllergensSection` ("Dị ứng"), vì `allergensTitle` là "Dị ứng của tôi" (self).
  6. Màn dị ứng nạp catalog SAU khi guard pass và health đã tải (tuần tự, không song song như S-A1) — đảm bảo S-A0 không gọi catalog.
  7. `tier_gate_test.dart`: ngoài `registerFakeDependentStore()` còn phải nới viewport cho 1 test (card mới đẩy dòng roster ra khỏi ListView lazy ở 800×600).
  8. Thêm `test/demo/demo_dependents_test.dart` khoá demo adapter theo contract (Slice 0).
  9. Review #125 v1 L5 (id dị ứng "ma" còn trong `selected` sau `ERR_ALLERGEN_NOT_FOUND` + nạp lại catalog): **Hoãn — gom vào task dọn riêng.** Nợ chung với `AllergenSelectScreen` của self (S11.3 "giữ tick"), không phải hồi quy của #125; sửa thì làm cho cả 2 màn cùng lúc.
- **Theo:** §6.0 quy tắc 2 (chọn phương án an toàn hơn), §5.
- **Đảo ngược thế nào:** (1) đổi `_refreshPermissions` trong `_fail` thành `loadDependentDetail(id)` — nhưng phải giữ nhánh trong `loadHealthProfile` để không lặp; (2) bỏ vế detail trong `canSaveAllergensFor`.
- **Phiên `ai-native`:** cập nhật §16.5 (phản ứng 403) và §16.4 (file phụ) của `dependent-profile-screens.md`; gom OD này vào `docs/planning/open-decisions.md`.
- **Cần người quyết lại không:** Không.
