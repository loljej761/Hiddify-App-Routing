# Hiddify App Routing

VPN-клиент для Windows и Mac с выбором программ и сайтов. Например, можно направить через VPN Discord и один сайт, а остальной трафик оставить на прямом подключении.

Это независимый форк [Hiddify App 5.9.15](https://github.com/hiddify/hiddify-app/tree/v5.9.15). **Понадобится свой профиль или ссылка на подписку.** Серверов в комплекте нет.

## Скачать r12

[Тестовый выпуск для обеих систем](https://github.com/loljej761/Hiddify-App-Routing/releases/tag/v5.9.15-r12) · [Контрольные суммы SHA-256](https://github.com/loljej761/Hiddify-App-Routing/releases/download/v5.9.15-r12/SHA256SUMS.txt) · [Все версии](https://github.com/loljej761/Hiddify-App-Routing/releases)

| Система | Скачать | Когда выбирать |
| --- | --- | --- |
| Windows x64 | **[Установщик EXE](https://github.com/loljej761/Hiddify-App-Routing/releases/download/v5.9.15-r12/Hiddify-App-Routing-Setup-x64.exe)** | Для обычной установки. Можно выбрать папку и создать ярлык |
| Windows x64 | [Portable ZIP](https://github.com/loljej761/Hiddify-App-Routing/releases/download/v5.9.15-r12/Hiddify-App-Routing-Windows-x64.zip) | Для запуска из отдельной папки без установщика |
| macOS · Apple Silicon | **[Образ DMG](https://github.com/loljej761/Hiddify-App-Routing/releases/download/v5.9.15-r12/Hiddify-App-Routing-macOS-Apple-Silicon.dmg)** | Для Mac с чипом Apple M1, M2, M3, M4 и новее |

Установщик Windows без подписи издателя. Приложение macOS имеет локальную подпись ad hoc и не проходило нотариальную проверку Apple. Система может заблокировать запуск. [Как проверить загрузку](docs/guide.md#verify)

### Firefox и Zen на Windows

[Вкладки для Hiddify App Routing — Firefox Add-ons](https://addons.mozilla.org/ru/firefox/addon/hiddify-app-routing/) · [Как подключить расширение](docs/guide.md#browser)

Версия 1.0.0 отправлена на публикацию в Mozilla. Расширение показывает в панели VPN открытые сайты, связанные домены и сбои загрузки. Нужны Hiddify App Routing r12 и Firefox 142+ или совместимая версия Zen. Если кнопки установки пока нет, в инструкции есть временный вариант.

## Первое подключение

1. **Установите приложение.** В Windows запустите EXE или распакуйте ZIP целиком и откройте `Hiddify.exe`. На Mac откройте DMG и перетащите Hiddify в «Программы».
2. **Добавьте профиль.** Нажмите «Добавить профиль» и импортируйте ссылку или файл, полученный от вашего провайдера.
3. **Выберите маршрут.** Для обычного подключения оставьте правила профиля. Для отдельных программ или сайтов откройте «Панель VPN» и сохраните выбор.
4. **Нажмите «Подключить».** После изменения правил переподключитесь и заново откройте нужную страницу или программу.

## Как выбрать трафик

| Задача | Windows | macOS |
| --- | --- | --- |
| Направить через VPN только выбранные программы и сайты | Включите VPN (TUN), заполните «Программы» и «Сайты» | Выберите «Только эти» и заполните один или оба списка |
| Оставить выбранные программы на прямом подключении | Откройте «Исключения» | Выберите «Кроме них» |
| Отключить выборочные правила | «Вернуть обычные правила» | «Обычный» |
| Найти домены, от которых зависит сайт | [Подключите расширение браузера](docs/guide.md#browser) | [Включите системный прокси и проверку сайтов](docs/guide.md#mac) |

**Правило сайта распространяется на домен и его поддомены.** Вкладки одного сайта используют общий маршрут. Если выбрать сам браузер как программу, под правило попадёт весь его трафик. На Mac системный прокси охватывает только программы, которые его используют.

[Настройка Windows](docs/guide.md#windows) · [Настройка Mac](docs/guide.md#mac) · [Обновление и откат](docs/guide.md#update) · [Что делать, если сайты не открываются](docs/guide.md#help)

## Изменения в r12

- **Windows.** Компактное окно, отдельные диалоги для программ и сайтов, закрепление и сортировка программ, значки вкладок и подсказки для связанных доменов. Добавлены диагностика, резервная копия правил и проверка обновлений.
- **Mac.** Выборочные правила теперь работают и с системным прокси. Приложение умеет искать связанные домены у сайтов из списка VPN.

[История выпусков](CHANGELOG.md) · [Сообщить о проблеме](https://github.com/loljej761/Hiddify-App-Routing/issues/new)

В публичном отчёте укажите систему, версию, режим и шаги для повторения. Удалите ссылки подписок, адреса серверов, ключи и личные данные из текста, скриншотов и логов.

## Исходники и лицензия

| Сборка | Исходники | Проверки GitHub Actions |
| --- | --- | --- |
| Windows x64 | [`77ddbbd`](https://github.com/loljej761/Hiddify-App-Routing/tree/77ddbbd26bb120ad35713c69e5e07a5ee92d14df) | [Сборка, ZIP и установщик](https://github.com/loljej761/Hiddify-App-Routing/actions/runs/49043338674) |
| macOS ARM64 | [`ccaad2d`](https://github.com/loljej761/Hiddify-App-Routing/tree/ccaad2d27d475ec9e424f458828c92fe7826a25e) | [Тесты маршрутизации, сборка ARM64 и проверка DMG](https://github.com/loljej761/Hiddify-App-Routing/actions/runs/49042555735) |

Обе сборки созданы в [GitHub Actions](.github/workflows/desktop.yml). Для повторной сборки выберите соответствующий коммит. Версия ядра указана в [dependencies.properties](dependencies.properties).

Авторы исходного клиента — [Hiddify и участники проекта](https://github.com/hiddify/hiddify-app). Форк разрабатывается независимо. Изменения от 12–13 декабря 2026 года распространяются на условиях [лицензии проекта](LICENSE.md) с дополнительными условиями Hiddify. [Оригинал лицензии](https://github.com/hiddify/hiddify-app/blob/v5.9.15/LICENSE.md) · [Лицензия ядра](https://github.com/hiddify/hiddify-core/blob/b736fe9926bea6680b429e0900f040eed2aeee45/LICENSE.md) · [Документация исходного клиента](README.upstream.md)
