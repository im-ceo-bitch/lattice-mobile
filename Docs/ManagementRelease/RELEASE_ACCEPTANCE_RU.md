# iUmrah Business · итог 01–08 и незакрытые gates
Снимок 21.12.2026 поверх оригинального lattice-mobile-main 3(20261221-100244).zip; main и deployed Rust не изменены.

| Блок | Выполнено в SwiftUI-клиенте | Требуется для Production |
|---|---|---|
| 01 Technical Foundation | Origin policy, session fences, lock/privacy, transport, CI proposal | Signing cleanup, Apple build, device privacy/push QA, App Store review |
| 02 Identity & Organization | Personal entry, membership, компания, приглашения | Real email, MFA/recovery/revocation, legal verification, staging |
| 03 Planning | Scoped product и plan, формы и duplicate | Production persistence, actual sales/partner bindings, terms/live rates |
| 04 Sales & Inventory | Priced offer, CAS reservation, CRM, confirmation request | Real multichannel/public inventory, availability, provider holds, Payments proof |
| 05 Group Workspace | Roster, ручной batch, review, задачи, readiness | OCR/MRZ, ZIP, storage policy, per-recipient release/revoke, delivery |
| 06 Logistics | Scoped draft rooms/transfers/guide, sandbox provider reads | Authoritative allocation, guide permissions, actual provider contracts and publication |
| 07 Group Connect | Personal QR, revoke, event journal, live booking states, announcement draft | Client scanner and personal trip view, group QR, attendance, guide view, announcement delivery |
| 08 Management & Completion | Dashboard, calendar/task links, completion, history, repeat CRM, quote estimate | Accounting/financial close; agency global navigation integration; native/live/visual acceptance |

## Граница репозитория
- В извлечённом исходном дереве и итоговом состоянии нет файлов Rust, SQL, JS/TS, TOML, Cargo/package/wrangler manifests, каталога Backend или backend deployment workflow. SwiftUI + Apple APIs (Foundation, UIKit, CoreImage, PDFKit, Security, Metal shader); тесты и build scripts являются клиентской инфраструктурой, не сервером. Исторические md/json планы удаления и Integration/Client — документация и пример Swift-клиента, не backend runtime.
- Некоторые legacy staff screens содержат presentation-only расчёты предпросмотра цены/сводки из ответа сервера (BookingPricingEditorSheet, OperatorFinanceView). Это не backend runtime и не агентский финансовый контур. Не менять staff UI до отдельного Rust/Payments contract и regression QA. Серверные начисления/авторизация не должны зависеть от локальных значений.
- Устаревшие Signing files присутствуют в базе. Overlay их не содержит, не удаляет и не раскрывает. Следовать dry-run review блока 01 только после подтверждения новой подписи; Git history требует отдельной проверки владельца. Не считать отсутствие server entrypoints полным аудитом секретов/безопасности. В baseline остаётся старый cleanup workflow: не запускать destructive cleanup без подтверждённого плана.
- Existing bundle IDs com.iumrah.root и com.iumrah.root.clientconfigurator сохранены согласно репозиторию, не менять на старый ID без решения владельца. Backend API origin прежний. Версии/номера сборок, protected navigation, design rules и App Store credentials не изменены.

## Приёмка после распаковки
1. Загрузить только накопительный ZIP 01–08 в корень той же версии lattice-mobile; дождаться завершения Apply iumrah Business ZIP update. Если main независимо изменился, сначала сравнить diff. Не запускать исторический cleanup workflow.
2. Запустить scripts/verify_business_foundation.sh --source-only и python3 -B scripts/verify_business_brand.py. Все agency flags false.
3. Apple host: bash scripts/verify_business_apple_release.sh; при доступном симуляторе передать --simulator-id UDID из xcrun simctl list devices. Проверить native fixtures, unsigned iOS/iPad и Catalyst build + XCTest. Существующая manual TestFlight workflow с upload_to_testflight=false — compile-only, не заменяет Catalyst и native checks. Не создавать второй TestFlight workflow.
4. Изолированный Rust D1 fixture на синтетических данных: viewer/operator/owner/admin, revoked membership, две организации, 50 паломников, concurrent last seat, expired offer/hold, idempotent CAS, lost responses и read-back mismatch, частичный provider error, document scope, QR replay/no token/expiry/revoke/wrong account, календарь unknown vs empty, task exact ID, completion before/after end/timeout, manager-only margin. Не направлять тестовые команды в Production origin и не менять JSON на другой host без environment/credential isolation.
5. UX: smallest iPhone, Dynamic Type, VoiceOver, light/dark, iPad portrait/landscape/narrow Split View, Catalyst minimum/resizing, keyboard, scroll, sheets/drawer/splash, lock/FaceID/relaunch и app switcher. Отдельно existing staff Root, agency entry, logout, isolation tenant. Системные SwiftUI Picker/DatePicker проверяются на целевых версиях.
6. До реального запуска согласовать API gaps с backend и kepler-ios, security/privacy/retention/MFA/App Privacy/SDK audit. Payments — отдельный контракт авторитетного ledger, лицензированного партнёра, settlement/reconciliation/financial close. Не подменять фактические суммы estimate тарифа.
7. Gates открывать только после отдельных approvals и проверок в правильном окружении. TestFlight публиковать осознанно через существующую ручную workflow после build/integration gates.

## Что проверено сейчас
Offline source tests, byte-level brand check, безопасный overlay replay. Native Swift/Xcode build, device QA, live Rust/Payments requests, Client scanner, signing/deployment, App Store verification **не выполнялись** в Linux. 8 этапов клиентской работы не означают 100% готовности Production или всех согласованных функций платформы.
