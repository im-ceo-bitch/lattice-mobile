# iumrah Business

Клиент для iPhone, iPad и Mac Catalyst. Проект генерируется через XcodeGen из project.yml.
Исходники основного приложения находятся в Sources, конфигуратора в ClientConfigurator.
Серверная разработка ведётся в kepler-backend, платежи в kepler-payments.
Публичные адреса задаются в Resources/EndpointConfig.json и Sources/Core/AppConfig.swift.
Исторические заметки о релизах не определяют текущую конфигурацию.

## Локальные проверки

```sh
python3 -B scripts/verify_root_identity.py
python3 -B -m unittest discover -s Tests/Architecture
```

Релиз в TestFlight запускается на Mac командой `./scripts/ios/testflight.sh`. Ручной выпуск через Organizer, повторная отправка IPA и восстановление после ошибок описаны в [инструкции локального выпуска](Docs/LOCAL_TESTFLIGHT.md).
