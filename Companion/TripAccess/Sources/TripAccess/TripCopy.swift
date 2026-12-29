import Foundation

/// No bundle or account dependency. A language change never restarts an OTP.
enum TripLanguage: String, CaseIterable, Sendable {
    case ru, uz, en, ar

    static func preferred(_ names: [String] = Locale.preferredLanguages) -> Self {
        names.lazy.compactMap { Self(rawValue: String($0.prefix(2)).lowercased()) }.first ?? .ru
    }

    var locale: Locale {
        switch self {
        case .ru: Locale(identifier: "ru_RU")
        case .uz: Locale(identifier: "uz_Latn_UZ")
        case .en: Locale(identifier: "en_US")
        case .ar: Locale(identifier: "ar_SA")
        }
    }

    var name: String { select("Русский", "O‘zbekcha", "English", "العربية") }

    private func select(_ ru: String, _ uz: String, _ en: String, _ ar: String) -> String {
        switch self {
        case .ru: ru
        case .uz: uz
        case .en: en
        case .ar: ar
        }
    }

    enum Key: CaseIterable, Sendable {
        case title, language, close, inactive, scan, loading, retry, reserved
        case party, confirm, intro, first, last, passport, format, destination
        case email, contact, send, verify, smsSent, emailSent, code, time
        case newCode, open, load, refresh, updated, traveler, switchPrompt, cancel
        case end, balance, full, total, paid, family, docs, empty
        case ticket, visa, voucher, document, pages, group, bus, meeting
        case when, guide, call, program, hotel, makkah, madinah, room
        case alerts, connect, instructions, paired, disconnect, check, failed, pending
        case unavailableDoc, backToTrip, openDoc, locked, wrongCode, codeExpired, invalid, mismatch
        case channel, later, withdrawn, network
    }

    func callAsFunction(_ key: Key) -> String {
        switch key {
        case .title: select("Моя поездка", "Safarim", "My trip", "رحلتي")
        case .language: select("Язык", "Til", "Language", "اللغة")
        case .close: select("Закрыть", "Yopish", "Close", "إغلاق")
        case .inactive: select("Приглашение недоступно", "Taklif endi yaroqsiz", "Invitation unavailable", "الدعوة غير متاحة")
        case .scan: select("Попросите менеджера прислать новую ссылку или показать QR-код.", "Menejerdan yangi havola yoki QR kod so‘rang.", "Ask your agent for a new link or QR code.", "اطلب من وكيلك رابطًا جديدًا أو رمز QR.")
        case .loading: select("Проверяем приглашение", "Taklif tekshirilmoqda", "Checking invitation", "جارٍ التحقق من الدعوة")
        case .retry: select("Повторить", "Qayta urinish", "Try again", "إعادة المحاولة")
        case .reserved: select("Места забронированы", "Joylar band qilingan", "Booking confirmed", "تم تأكيد الحجز")
        case .party: select("Участников", "Yo‘lovchilar", "Travelers", "المسافرون")
        case .confirm: select("Подтвердите доступ", "Kirishni tasdiqlang", "Verify your identity", "التحقق من الهوية")
        case .intro: select("Введите данные одного участника, как в паспорте. Откроются его документы и оплата по всей брони.", "Bir yo‘lovchining pasport ma’lumotlarini kiriting. Uning hujjatlari va butun bron to‘lovlari ko‘rinadi.", "Enter one traveler’s details as shown in their passport. You’ll see their documents and payments for the whole booking.", "أدخل بيانات مسافر واحد كما في جواز السفر لعرض مستنداته ومدفوعات الحجز بالكامل.")
        case .first: select("Имя", "Ism", "Given name", "الاسم")
        case .last: select("Фамилия", "Familiya", "Surname", "اسم العائلة")
        case .passport: select("Номер паспорта", "Pasport raqami", "Passport number", "رقم جواز السفر")
        case .format: select("В имени и фамилии до 100 символов. В номере паспорта от 4 до 24 латинских букв или цифр.", "Ism va familiya 100 belgigacha. Pasport raqami 4–24 ta lotin harfi yoki raqamdan iborat.", "Use up to 100 characters per name and 4–24 Latin letters or digits for the passport number.", "أدخل حتى 100 حرف لكل اسم ومن 4 إلى 24 حرفًا لاتينيًا أو رقمًا لرقم الجواز.")
        case .destination: select("Куда отправить код", "Kodni qayerga yuboramiz", "Send code by", "طريقة استلام الرمز")
        case .email: select("Почта", "Pochta", "Email", "البريد")
        case .contact: select("Код придёт на основной контакт из брони.", "Kod brondagi asosiy aloqa manziliga yuboriladi.", "We’ll use the booking’s primary contact.", "سيصل الرمز إلى جهة الاتصال الأساسية في الحجز.")
        case .send: select("Получить код", "Kodni olish", "Send code", "إرسال الرمز")
        case .verify: select("Введите код", "Kodni kiriting", "Enter your code", "أدخل الرمز")
        case .smsSent: select("Проверьте SMS на номере из брони.", "Brondagi telefon raqamiga kelgan SMS xabarni tekshiring.", "Check the text message sent to the booking’s phone number.", "تحقق من الرسائل النصية على رقم الهاتف المسجل في الحجز.")
        case .emailSent: select("Проверьте почту, указанную в брони.", "Brondagi elektron pochtani tekshiring.", "Check the email address on the booking.", "تحقق من البريد الإلكتروني المسجل في الحجز.")
        case .code: select("Код из 6 цифр", "6 xonali kod", "6-digit code", "رمز من 6 أرقام")
        case .time: select("Код действует ещё", "Kodni kiritish vaqti", "Time left", "الوقت المتبقي")
        case .newCode: select("Другой способ или новый код", "Boshqa usul yoki yangi kod", "Change method or request a new code", "تغيير الطريقة أو طلب رمز جديد")
        case .open: select("Открыть поездку", "Safarni ochish", "Open trip", "عرض الرحلة")
        case .load: select("Загрузить поездку", "Safarni yuklash", "Load trip", "تحميل الرحلة")
        case .refresh: select("Обновить", "Yangilash", "Refresh", "تحديث")
        case .updated: select("Обновлено", "Yangilandi", "Updated", "آخر تحديث")
        case .traveler: select("Другой участник", "Boshqa yo‘lovchi", "Switch traveler", "تغيير المسافر")
        case .switchPrompt: select("Завершить текущий просмотр? Для другого участника потребуется новый код.", "Joriy seans tugatilsinmi? Boshqa yo‘lovchi uchun yangi kod kerak.", "End this session? A new code is required for the next traveler.", "إنهاء الجلسة الحالية؟ يلزم رمز جديد للمسافر الآخر.")
        case .cancel: select("Отмена", "Bekor qilish", "Cancel", "إلغاء")
        case .end: select("Завершить просмотр", "Ko‘rishni yakunlash", "End session", "إنهاء الجلسة")
        case .balance: select("Осталось оплатить", "To‘lov qoldig‘i", "Balance due", "المبلغ المتبقي")
        case .full: select("Бронь оплачена полностью", "Bron to‘liq to‘langan", "Paid in full", "تم دفع المبلغ بالكامل")
        case .total: select("Стоимость поездки", "Safar narxi", "Booking total", "إجمالي الحجز")
        case .paid: select("Оплачено", "To‘langan", "Paid", "المدفوع")
        case .family: select("Суммы указаны за всех участников брони.", "Summalar barcha yo‘lovchilar uchun.", "Amounts cover everyone on this booking.", "تشمل المبالغ جميع المسافرين في الحجز.")
        case .docs: select("Мои документы", "Hujjatlarim", "My documents", "مستنداتي")
        case .empty: select("Документы появятся здесь после выдачи.", "Hujjatlar berilgach shu yerda ko‘rinadi.", "Documents will appear here when issued.", "ستظهر المستندات هنا بعد إصدارها.")
        case .ticket: select("Авиабилет", "Aviachipta", "Flight ticket", "تذكرة الطيران")
        case .visa: select("Виза", "Viza", "Visa", "تأشيرة")
        case .voucher: select("Ваучер", "Vaucher", "Voucher", "قسيمة")
        case .document: select("Документ", "Hujjat", "Document", "مستند")
        case .pages: select("Страниц", "Sahifalar", "Pages", "الصفحات")
        case .group: select("Группа", "Guruh", "Group", "المجموعة")
        case .bus: select("Автобус", "Avtobus", "Bus", "الحافلة")
        case .meeting: select("Место сбора", "Uchrashuv joyi", "Meeting point", "نقطة التجمع")
        case .when: select("Сбор", "Yig‘ilish vaqti", "Meeting time", "موعد التجمع")
        case .guide: select("Гид", "Gid", "Guide", "المرشد")
        case .call: select("Позвонить гиду", "Gidga qo‘ng‘iroq", "Call guide", "الاتصال بالمرشد")
        case .program: select("Программа", "Dastur", "Itinerary", "برنامج الرحلة")
        case .hotel: select("Проживание", "Turar joy", "Accommodation", "الإقامة")
        case .makkah: select("Мекка", "Makka", "Makkah", "مكة")
        case .madinah: select("Медина", "Madina", "Madinah", "المدينة المنورة")
        case .room: select("Номер", "Xona", "Room", "الغرفة")
        case .alerts: select("Уведомления в Telegram", "Telegram xabarlari", "Telegram notifications", "إشعارات تيليجرام")
        case .connect: select("Подключить Telegram", "Telegramni ulash", "Connect Telegram", "ربط تيليجرام")
        case .instructions: select("Откроется Telegram. Нажмите «Старт» в боте в течение 5 минут. Не пересылайте ссылку.", "Telegram ochiladi. 5 daqiqa ichida botda «Start» tugmasini bosing. Havolani yubormang.", "Telegram will open. Press Start in the bot within 5 minutes. Keep the link private.", "سيفتح تيليجرام. اضغط على «بدء» خلال 5 دقائق. لا تشارك الرابط.")
        case .paired: select("Telegram подключён", "Telegram ulandi", "Telegram connected", "تم ربط تيليجرام")
        case .disconnect: select("Отключить Telegram", "Telegramni uzish", "Disconnect Telegram", "إلغاء ربط تيليجرام")
        case .check: select("Проверить подключение", "Ulanishni tekshirish", "Check connection", "التحقق من الربط")
        case .failed: select("Не удалось открыть Telegram. Попробуйте ещё раз.", "Telegram ochilmadi. Qayta urinib ko‘ring.", "Could not open Telegram. Try again.", "تعذر فتح تيليجرام. حاول مجددًا.")
        case .pending: select("После нажатия «Старт» вернитесь сюда и проверьте подключение.", "«Start» tugmasini bosib shu yerga qayting va ulanishni tekshiring.", "After tapping Start, return here to check your connection.", "بعد الضغط على «بدء»، ارجع إلى هنا للتحقق من الربط.")
        case .unavailableDoc: select("Документ недоступен", "Hujjat mavjud emas", "Document unavailable", "المستند غير متاح")
        case .backToTrip: select("Вернитесь к поездке и обновите список.", "Safarga qaytib ro‘yxatni yangilang.", "Return to your trip and refresh the list.", "عُد إلى الرحلة وحدّث القائمة.")
        case .openDoc: select("Открываем документ", "Hujjat ochilmoqda", "Opening document", "جارٍ فتح المستند")
        case .locked: select("Подтвердите доступ заново.", "Kirishni qayta tasdiqlang.", "Verify your identity again.", "تحقق من هويتك مجددًا.")
        case .wrongCode: select("Код неверный или истёк. Проверьте его или запросите новый.", "Kod noto‘g‘ri yoki muddati tugagan. Tekshiring yoki yangi kod so‘rang.", "Invalid or expired code. Check it or request a new one.", "الرمز غير صحيح أو منتهي الصلاحية. تحقّق منه أو اطلب رمزًا جديدًا.")
        case .codeExpired: select("Срок действия кода истёк. Запросите новый код.", "Kod muddati tugadi. Yangi kod so‘rang.", "This code has expired. Request a new one.", "انتهت صلاحية الرمز. اطلب رمزًا جديدًا.")
        case .invalid: select("Проверьте введённые данные.", "Ma’lumotlarni tekshiring.", "Check your details.", "تحقق من البيانات.")
        case .mismatch: select("Сверьте данные с паспортом. Если всё верно, обратитесь к менеджеру.", "Ma’lumotlarni pasport bilan solishtiring. To‘g‘ri bo‘lsa, menejerga murojaat qiling.", "Check the passport details. If correct, contact your agent.", "راجع بيانات الجواز. إن كانت صحيحة، تواصل مع الوكيل.")
        case .channel: select("Способ недоступен. Выберите другой или свяжитесь с менеджером.", "Bu usul mavjud emas. Boshqasini tanlang yoki menejerga murojaat qiling.", "This method is unavailable. Try another or contact your agent.", "هذه الطريقة غير متاحة. اختر طريقة أخرى أو تواصل مع الوكيل.")
        case .later: select("Слишком много запросов. Повторите позже.", "So‘rovlar juda ko‘p. Keyinroq urinib ko‘ring.", "Too many requests. Try again later.", "طلبات كثيرة. حاول لاحقًا.")
        case .withdrawn: select("Документ изменился или отозван. Обновите поездку.", "Hujjat o‘zgargan yoki bekor qilingan. Safarni yangilang.", "Document replaced or withdrawn. Refresh the trip.", "تم تغيير المستند أو سحبه. حدّث الرحلة.")
        case .network: select("Не удалось получить данные. Проверьте связь и повторите попытку.", "Ma’lumotlar olinmadi. Aloqani tekshirib qayta urining.", "Couldn’t load details. Check your connection and try again.", "تعذر تحميل البيانات. تحقق من الاتصال وحاول مجددًا.")
        }
    }
}

extension TripError {
    var copyKey: TripLanguage.Key {
        switch self {
        case .inactive: .inactive
        case .locked: .locked
        case .wrongCode: .wrongCode
        case .unavailable: .network
        case .invalid: .invalid
        case .mismatch: .mismatch
        case .later: .later
        case .channel: .channel
        case .document: .withdrawn
        case .telegram: .failed
        }
    }
}
