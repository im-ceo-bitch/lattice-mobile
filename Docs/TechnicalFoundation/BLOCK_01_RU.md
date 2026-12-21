# iUmrah Business — Technical Foundation 01
21.12.2026 · Agency Experience Architecture 1.0 · client overlay

## Назначение
Стабилизация существующего Apple-клиента до подключения агентских организаций.
Никакого нового backend, выдуманных серверных методов, измененных публичных booking statuses или переработки дизайна.
Базовый архив: lattice-mobile-main 3(20261221-100244).zip.
SHA-256 базы: 0eac0a7403e745a90fd0006a2d155ed1d5631bdf048698769e5aa7f51cd893bc.

## Firm Design Rules — сохранены
Источники: IUMRAH_BUSINESS_APPLE_ADAPTIVE_PLATFORM_RULES.md,
IUMRAH_BUSINESS_DESIGN_CONSISTENCY_20261117.md, IUMRAH_BUSINESS_UI_FINAL_20261117.md,
OPERATOR_EXPERIENCE_BLOCK02_UI_20261219.md, текущие Design.swift и native workspace.
- Текущие пять вкладок (Обзор / Туры / Клиенты / Операции / Компания), native TabView/NavigationSplitView, drawer, scrolling masthead, capsules, typography, semantic colors, Orbit, launch animation, adaptive geometry и вся графика сохранены.
- Существующие дизайн-компоненты и основные экраны не переработаны. В четырех secondary views заменены только сетевые вызовы/отмена загрузки. RootView добавляет сброс transient cache при локальном lock. IumrahBusinessApp подключает отдельный privacy cover, видимый только вне активного состояния окна.
- design-baseline.sha256.json содержит снимок 276 защищенных файлов исходной базы (дизайн, активные экраны, ассеты и исходники встраиваемого конфигуратора, исключая единственный измененный AppConfig). Проверка: python3 -B scripts/verify_business_brand.py. Это byte-level доказательство неизменности этих файлов, не заявка на визуальную pixel parity в рантайме. Для осознанных будущих дизайн-изменений baseline надо обновлять отдельно после проверки.

## 1. Общая архитектура API
- Shared/KeplerEndpointPolicy.swift включен в оба целевых Swift-модуля. Production URL, aliases и правила маршрутизации единые; host bundle config валидируется обоими модулями.
- Сохранен действующий Worker и пути /api/..., /v1/..., API payloads и текущая модель staff session.
- Разрешен только известный production origin; URL с чужим хостом, credentials, нестандартным портом, неоднозначным traversal, поврежденным конфигом не принимаются в authenticated transport. Подписанные percent-encoded query/path сохраняются без дополнительного переформатирования.
- Старые Worker hosts — только aliases для первого-party API routing, не отдельные backends. Произвольная смена endpoint и staging не активированы: после получения Rust staging contract нужно отдельно изолировать Keychain/session data и APP environment. Не менять адрес в production JSON в одиночку.
- BusinessPublicTransport: отдельная ephemeral read-only URLSession, без cookie storage/credential storage/cache. Заголовки собираются по ограниченному списку. Применено к публичному flight hub, monitor/price history/diagnostics, разрешению Booking share URL и загрузке внешних изображений; HTTPS редиректы одного origin или строго между booking.com subdomains. Legacy Booking redirect behavior проверяется на устройстве. Защищенные документы остаются через trusted API; подписанные внешние ссылки получают anonymous transport.
- APIClient.perform не отправляет неизвестный URL через staff URLSession. Session epoch отменяет просроченный client response после logout/login/revocation; не утверждает, что серверная мутация отменена. Автоматических повторов мутаций не добавлено. Logout допускает только две существующие команды revocation и не позволяет новым операциям начаться между ними.
- UploadHotelImage проверяет эпоху и текущую session после внешней загрузки до upload. Не изменены методы ценообразования и booking submission route: потребуется Rust contract.

## 2. Lifecycle, app lock, push
- BusinessScenePrivacyShield привязан к конкретному UIWindowScene: закрывает содержимое app window при деактивации/уходе в фон, включая уже открытые sheets. Нейтральный системный фон, без изменения активных UI-компонентов, табов, splash и состояния PIN. Проверить на iPhone/iPad/Catalyst, в том числе Face ID, app switcher, несколько окон и модальные формы.
- При lock сбрасывается existing bounded session memory cache. Черновики/групповой локальный сценарий оставлены на действующей границе безопасности; персистентные группы — отдельный Block 03/04.
- Biometric callback проверяет security revision и lock cycle. Нельзя завершить старую попытку после смены PIN, аккаунта или нового lock cycle.
- Push registration coalesces одинаковые concurrent intents (session/device/sound); разные изменения выполняются последовательнее, устаревший callback не записывает результат другой сессии/настройки. Явная проверка captured session на actor API. Существующие APNs payload и режим production не менялись.

## 3. Quality gates
Выполнено в Linux:
- root identity, APNs entitlements, API resource, root workflow isolation — PASS.
- python3 -B -m unittest discover -s Tests/Architecture — 142 найдено: 124 PASS, 18 skipped (исторические Kelvin, отсутствующий Swift), 0 failures/errors. Девять новых source-contract тестов.
- bash -n scripts/verify_business_foundation.sh Tests/verify_foundation_01.sh.
- YAML project и CI proposal разобраны, целевые пути и тестовый target проверяются.
- 276 защищенных файлов совпадают по SHA-256. Backend code/секреты/Signing/workflows не включаются в overlay.
Не выполнялось: Swift compiler, XcodeGen generation, Xcode build, hosted Apple runtime, native XCTest, живые network/Face ID/APNs/visual tests. В этой среде Swift и Apple SDK отсутствуют. Успешный статический тест не доказывает успешную сборку TestFlight.

Новые офлайн проверки production source (без сети, логина, платежей):
- Tests/TechnicalFoundation/EndpointPolicyChecks.swift + existing BusinessSessionMemoryCacheTests.swift.
- Logic-only XCTest target BusinessTechnicalFoundationTests в scheme iumrahBusiness. Тесты компилируют source policy/transport/cache без app launch/signing/network.
- Команды: bash scripts/verify_business_foundation.sh --source-only (Linux); bash scripts/verify_business_foundation.sh --require-swift (Mac).
- Перед релизом: XcodeGen, compile iOS Simulator и, если потребуется, Mac Catalyst. Реальный iOS Simulator XCTest через scheme; отдельно проверить малый iPhone, Dynamic Type, dark mode, iPad Split View, Mac Catalyst, splash, drawer, модальные документы, привязку аккаунтов. Дальше работа с backend только после сверки контрактов.

## 4. Существующий CI и подпись
ZIP распаковщик защищает .github/workflows/ и не удаляет старые файлы. Не добавлена вторая workflow, существующая ios-root-testflight.yml остаётся байт-в-байт.
- Docs/TechnicalFoundation/ios-root-testflight.yml.proposed — полная предлагаемая замена существующей workflow: офлайн gate до allocation build number, optional Catalyst compile. Она НЕ исполняется из Docs. При необходимости заменить содержимое существующего .github/workflows/ios-root-testflight.yml вручную (не добавлять новую workflow). Сохранены iOS bundle ID com.iumrah.root, текущий signing, build-number tags и TestFlight flow. Не включено автоматическое развертывание или запуск workflow.
- scripts/review_legacy_signing.py — безопасная dry-run ревизия восьми старых encrypted keys/profiles/certificates/setup-файлов. Не читать/публиковать/расшифровывать их содержимое. Сначала подтвердить действующие GitHub Secrets и рабочую подпись, затем выполнить предложенный git rm и проверить Git history отдельно. Удаление в обычном overlay невозможно. Скрипт сам ничего не удаляет. Новые signing материалы не трогать.
- PrivacyInfo.xcprivacy и staging host не выдумываются: требования App Store, фактические data collection/SDK/API и scope окружения надо проверить отдельно.

## 5. Установка
В корень того же lattice-mobile загрузить только iumrah-business-update-technical-foundation-01.zip. Существующий Apply iumrah Business ZIP update распакует файлы. Новый XcodeGen source path Shared и logic test target входят в project.yml; все ресурсы и целевые bundle IDs сохранены. Затем владелец сам запускает существующий TestFlight workflow, если это требуется. Не загружать полный исходный архив и не переписывать актуальные изменения, сделанные после базовой версии. Workflow proposal не обязательна для распаковки/первой сборки.

## 6. Следующий блок
Block 02 Identity & Organization — только после проверки актуального kepler-backend: personal auth, membership/role, tenant-aware requests, organization setup/invites, verification. Не снимаем superadmin guard с существующего staff admin; не выдаем стороннему агентству административные полномочия.
