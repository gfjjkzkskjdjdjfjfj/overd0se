# overd0se

Cydia-подобный каталог/менеджер собственных твиков для iPhone 15,x на iOS 27.2 (24B119) через `lara-f2` KRW + RemoteCall на SpringBoard.

## Возможности

- Строгая проверка устройства: `hw.machine` начинается с `iPhone15,` и `kern.osversion == 24B119`; иначе приложение показывает экран «Неподдерживаемое устройство» и не запускает KRW/RemoteCall.
- Одна кнопка **Prepare**: последовательно выполняет `Init KRW` + `Init RemoteCall on SpringBoard`; `Stop & Unprepare` останавливает модули и полностью очищает KRW/RemoteCall (socket carrier + exception-сессия).
- Вкладка **Tweaks**: JSON-каталог с GitHub (`overd0se-repo`), установка пакета `.zip` в `Documents/overd0se/packages/<id>` с проверкой SHA256 и распаковкой.
- Вкладка **Installed**: установленные твики, справа галочка вкл/выкл, тап по твику открывает его настройки.
- Вкладка **Sources**: список источников `repo.json`, добавление/удаление, обновление каталога.
- Вкладка **Log**: лог приложения.
- Состояние (источники, установленные твики, вкл/выкл, настройки AniTime) сохраняется в `Documents/overd0se/state.json`.
- Модуль **AniTime**: движок встроен в overd0se, а GIF-ассеты и манифест скачиваются пакетом `anitime.zip` из GitHub-репозитория `overd0se-repo`; после Prepare включённый AniTime автоматически запускается.

## Сборка

GitHub Actions `.github/workflows/build-overd0se.yml` (macos-26) → артефакт `Overd0se-IPA` (`Overd0se.ipa`).

Bundle ID: `com.romashkatea.overd0se`.
