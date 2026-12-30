# iOS releases

For «Собери билд», «Запусти TestFlight», «Отправь в TestFlight», «Выпусти новую сборку», run `./scripts/ios/testflight.sh` from this checkout on the release Mac. Diagnose local failures and resume the verified IPA when possible. Use the GitHub Actions release workflows only on explicit request. Keep their manual dispatch and the ZIP update workflow.

Publish from current clean main. Preserve sequential remote build tags, the shared publisher lock, Release signing, production push, universal device support, symbols and release identity checks. Confirm internal testing with App Store Connect. Credentials live outside this repository. See [Local TestFlight](Docs/LOCAL_TESTFLIGHT.md).
