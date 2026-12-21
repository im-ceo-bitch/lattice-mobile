# iUmrah Business — Block 08 · Management, History, CRM & Production Readiness
21.12.2026 · Agency Experience Architecture 1.0 · накопительный клиентский overlay 01–08

## Dashboard / Management by Exception
- В выбранной организации новый вход «Обзор агентства» и ссылка из продаж. Вложенные капсулы «Обзор», «Календарь», «История», «Финансы». Operator не видит финансы, viewer видит только overview, как допускает Rust. Это не шестая глобальная вкладка и не замена staff Root. Использованы BusinessHeaderPills, BusinessOperatorRow, BusinessActionStyle, BusinessDesign, читаемая адаптивная ширина.
- Показатели из GET ops/overview и согласованного sales snapshot. Дополнительные счётчики групп с активными бронями и свободных мест до закрытия продаж — отображение реестра, не подтверждение наличия услуг. Ближайший выезд, заполненность, готовность документов, задачи, выезды на сверке после окончания. Нет заявления о полноте всех исключений поставщиков.
- GET ops/calendar + ops/tasks сверяются с **точно той же ревизией, updatedAt, временем (до 10 с) и полным множеством типизированных ID и дат** групп и открытых задач. Фильтры предстоящие/прошедшие/все и тип, показ порциями. Неизвестный снимок не становится пустым списком. Задача открывает нужный Group Workspace и конкретную задачу первой; перечитывается на сервере. UTC wire dates показываются с обозначенным часовым поясом устройства; зоны рейсов/трансферов и гостиниц пока не подтверждены.

## Операционное завершение и история
- Owner/admin могут запросить POST ops/transition одной брони из traveling в completed после её frozen end. Явное согласование и CAS: id, status, revision, requestID. Повтор точного тела/ключа и read-back через прежний mutation lane. Не переводим незавершённое путешествие в архив по дате автоматически, не проводим bulk или финансовое закрытие.
- История из неизменённых записей: completed, active, cancelled/expired. «Завершённые» — есть completed, нет активных, прошла дата окончания; это не серверный статус всей группы. «На сверке» — активные брони после даты окончания. Счётчик означает записи об участии в завершённых бронях, не факт присутствия и не уникальные клиенты компании. Старые условия, цены и брони остаются. Статус финансового закрытия неизвестен. Повтор шаблона и выезда сохранён в Planning.

## CRM / повторный клиент
- Поиск по ФИО, телефону, email, ID, clientKey текущего разрешённого tenant snapshot. Явные связи ответственного и подопечных без угадывания семьи по фамилии. Из карточки — выбор будущего выезда с местами и без активной брони данного человека; новый quote предварительно выбирает только текущий ID. Состав, ответственного и цены сверяет оператор, а затем Kepler. Старые документы, оплата и подтверждения не копируются. Из брони возможен переход к документам группы.
- Роли и изоляция документов, Group Connect, Logistics и staff CRM сохранены.

## Финансы: разрешённая read-only граница
- Только owner/admin: цены конкретных броней с текущими статусами, отдельно от оплаты. Нет локального суммирования цен в выручку, кошелька, списания, возврата, ручной отметки оплаты или расчёта признанной прибыли.
- GET ops/margin/{offer} — серверная оценка тарифа, не фактическая прибыль. Wire data: supplier, components {code,cost,retail,margin}, markupPercent, markup, calculated, priceAdjustment, componentMargin, estimatedMargin. Rust не возвращает updatedAt и echo offer/org; обязательны аутентифицированный путь, точный offer из scoped snapshot, role, равная revision, близкое время, согласованные публичные компоненты и числовая целостность. Не пересчитываем тариф, проверяем wire representation. Отображаем USD cents.
- Actual receipts, balances, expenses, refunds, liabilities, recognized revenue, gross profit/margin, financial close — «Нет данных», не ноль и не оценка. Требуются tenant-aware projections и отдельный контракт Payments/Kepler. Не выдуманы новые API.

## Безопасность
agency_management_enabled зависит от group/sales/access gates; все шесть release flags false. Календарь и margin только transient memory; очищение при уходе, обновлении, истечении свежести, выходе. Поздний async response отсекается generation fence, ревизия не откатывается после очистки снимка. При 403/401 закрывается workspace. Вход агентства изолирован от legacy staff/superadmin Root. Сервер окончательно проверяет доступ, цену и операции.

## Проверки
- Linux source-only, design hash check, безопасный overlay replay. 275 оригинальных защищённых файлов без изменений; 1 ранее документированный LoginView delta. На этапе 08 новых protected changes нет.
- Native fixtures: 50 участников, 2 группы, CAS completion до/после end, role denial, архив, exact calendar (foreign ID, duplicate, mixed rev/clock/updatedAt), manager-only quote, invalid margin. Включено в scripts/verify_business_foundation.sh --require-swift; Swift/Xcode отсутствуют здесь.
- scripts/verify_business_apple_release.sh [--simulator-id UDID]: отдельный unsigned Apple QA скрипт. Offline Swift checks, временный XcodeGen project, iOS Simulator build, Mac Catalyst build и opt-in XCTest. Ничего не подписывает, не отправляет в TestFlight, не резервирует build number, не обращается в Production. Здесь Apple build не запускался.
- ZIP не меняет .github/workflows. Существующий Apply ZIP распознаёт имя iumrah-business-*.zip и накладывает файлы без удаления. После проверки исходников — isolated backend fixture и Apple QA; не открывать production gates.

08 завершён в границах подтверждённого клиентского контракта, но это не production. См. RELEASE_ACCEPTANCE_RU.md и backend-contract.json. Полноценный агентский Root с пятью постоянными вкладками из Master Context требует последующей интеграции после проверки прав и UX. Нельзя открывать staff-админку сторонним агентствам.
