# Установка и настройка панели LucX-UI

🔗 https://github.com/AlexeyLCP/lucx-ui

Необходимо:
- чистый [VPS/VDS](https://share.google/aimode/wpvT94QNigjjULFAF) c IP адресом, который доступен из сетей РФ
- свой [домен](https://share.google/aimode/qMrFHa1IPD6CfJkui)
- A-запись в настройках вашего домена, которая прикрепляет его к IP вашего сервера

## Покупка зарубежом

<details>
     <summary>[открыть]</summary>
<br>

⬇️⬇️⬇️

Помимо покупки доменов и хостингов не в рублях, всё чаще возникает необходимость оплачивать подписки на нейросети и другие сервисы, не поддерживающие оплату рублями.

Автор статьи использует для этого «Кошелёк Алтын». Нашёл случайно, попробовал — работает. Из личного опыта: оплата ChatGPT, Google One, Boosty, а также различных хостингов и доменов. 3D Secure поддерживается, одноразовый код приходит в Telegram.

Не сочтите за рекламу, просто данный сервис работает. Сборы, комиссии и прочие финансовые премудрости смотрите сами: такой сервис не один, и вы всегда можете выбрать альтернативный.

В качестве благодарности за инструкцию можете зарегистрироваться по моим реферальным ссылкам — через [сайт](https://altyn.one?altyn=DuLBUTQ) или [Telegram-бота](https://telegram.me/Altyn_Wallet_bot?start=DuLBUTQ).

⬆️⬆️⬆️

<br>
</details>

## Про субдомены

<details>
     <summary>[открыть]</summary>
<br>

⬇️⬇️⬇️
     
ℹ️ При настройке несколькоких серверов, да и в целом для удоства можно использовать поддомены (subdomain). Напримеры вы купили домен `pupupu.cc`. Заходите в настроки DNS записей этого домена и добавляете три A-записи:

- `one` - `111.222.333.444`
- `two` - `555.666.777.888`
- `three` - `999.888.777.666`

В итоге вы получаете, что

- `one.pupupu.cc` ведёт на `111.222.333.444`
- `two.pupupu.cc` ведёт на `555.666.777.888`
- `three.pupupu.cc` ведёт на `999.888.777.666`

⬆️⬆️⬆️

<br>
</details>

Далее в инструкции настройка по шагам:
- подготовка сервера
- установка панели LucX-UI
- протокол VLESS + Reality (TCP 443 порт)
- маскировка за 443 портом
- сайта-заглушки (TCP 443 порт) Cover Site
- перевод протокола VLESS + Reality на маскировку под своим доменом (Self SNI)
- перевод панели за 443 порт
- прокси Telegram WEB Proxy (TCP 443 порт)
- протокол AmneziaWG 3.1 (UDP случайный порт)
- протокол Hysteria2 (UDP случайный порт)
- вывод трафика через WARP

ℹ️ Вся инструкция протестирована на Debian 13 

---

## 0. Подготовка сервера:

### 🔃 Обновляем и оптимизируем сервер, [зайти через SSH](https://share.google/aimode/k1zWQsw9KoxTISMBn) и ввести команды:

### **1. Ставим Firewall**

```bash
apt update && apt install -y ufw
```

### **2. Включаем автообнвление безопасности**

ℹ️ От блокировки на спасёт, но в целом полезно. Автоматическое обновление критические уязвимости в Linux, в OpenSSL, SSH и других системных библиотеках.

Установка unattended-upgrades:
```bash
# Устанавливаем пакет
apt install unattended-upgrades -y

# Проверяем установку
dpkg -l | grep unattended-upgrades
```

Включение автоматических обновлений
```bash
# Включаем автоматические обновления
dpkg-reconfigure -plow unattended-upgrades
```

На вопрос отвечайте "Yes" (просто нажмите `Enter`)


### **3. Запускаем обновление и оптимизацию сервера**

Про что скрипт: [readme.md](lucx-node-optimizer/README.md)

```bash
curl -fL 'https://raw.githubusercontent.com/mrzaic/scripts/refs/heads/main/lucx-node-optimizer/lucx-node-optimizer.sh' | sudo bash -s
```

### **4. Ставим анти сканер**

Про что скрипт: [RKN-Guard](https://github.com/Flecksis/rkn-guard)

<details>
     <summary> ⚠️ ИЛИ альтернативный вариант ⚠️ </summary>
<br>

⬇️⬇️⬇️

Если по какимто причинам вас не устраивает утилита RKN-Guard, то можно использовать встроенный функционал панели.



Установите утилиту ipset сейчас:
```bash
sudo apt update && sudo apt install -y ipset
```

Пункт 4 целиком пропустите. А после установки панели и входа в неё в меню панели пункт "Защита от сканеров", добавьте весь список:

```text
https://raw.githubusercontent.com/shadow-netlab/traffic-guard-lists/refs/heads/main/public/government_networks.list
https://raw.githubusercontent.com/shadow-netlab/traffic-guard-lists/refs/heads/main/public/antiscanner.list
https://raw.githubusercontent.com/shadow-netlab/traffic-guard-lists/refs/heads/main/public/skipa.list
https://raw.githubusercontent.com/C24Be/AS_Network_List/main/blacklists/blacklist.txt
https://raw.githubusercontent.com/tread-lightly/CyberOK_Skipa_ips/main/lists/skipa_cidr.txt
https://raw.githubusercontent.com/Loorrr293/blocklist/main/blocklist.txt
```

И включите защиту от сканеров, переключив переключатель `Включить защиту от сканеров`

⬆️⬆️⬆️

<br>
</details>

```bash
curl -fsSL https://raw.githubusercontent.com/Flecksis/rkn-guard/master/install.sh | sudo bash -s -- install
```

Добавьте дополнительный список после установки. Команда `rkn` в терминале, затем выбрать пункт меню 6, потом 1.

Список для добавления:

```bash
https://raw.githubusercontent.com/Loorrr293/blocklist/main/blocklist.txt
```

После добавления включите этот список, выберите пункт меню 2, потом 1. 

Перезагрузка

```bash
reboot
```

---

## 1. Установка панели:

🛠️ Установить LucX-UI на чистый сервер, запустить скрипт:

```bash
bash <(curl -fL https://raw.githubusercontent.com/AlexeyLCP/lucx-ui/main/install.sh)
```

### Ответы на вопросы при установке:

- выбор базы данных для работы панели:
```text
═══════════════════════════════════════════
     Database Selection
═══════════════════════════════════════════
  1) SQLite     (default — recommended for < 500 clients)
  2) PostgreSQL (recommended for high client counts / many nodes)
Choose [1]:
```
- просто нажмите `Enter`

---

- Хотите ли вы указать порт на котором будет работать панель или пусть будет случайный:
```text
Would you like to customize the Panel Port settings? (If not, a random port will be applied) [y/N]:
```
- просто нажмите `Enter`

---

- настройка SSL сертификата для вашего домена, работы панели и работы VPN протоколов на этом домене:
```text
═══════════════════════════════════════════
     SSL Certificate Setup (RECOMMENDED)
═══════════════════════════════════════════
SSL is strongly recommended. Skip only if a reverse proxy
or SSH tunnel handles TLS for you.
Let's Encrypt now supports both domains and IP addresses!

Choose SSL certificate setup method:
1. Let's Encrypt for Domain (90-day validity, auto-renews)
2. Let's Encrypt for IP Address (6-day validity, auto-renews)
3. Custom SSL Certificate (Path to existing files)
4. Skip SSL (advanced — behind reverse proxy / SSH tunnel only)
Note: Options 1 & 2 require port 80 open. Option 3 requires manual paths.
Note: Option 4 serves the panel over plain HTTP — only safe behind nginx/Caddy or an SSH tunnel.
Choose an option (default 2 for IP):
```
- нажмите `1` и нажите `Enter`

---

- введите ваш домен или поддомен:
```text
Please enter your domain name:
```
- напишите `ваш домен или поддомен` и нажите `Enter`

---

- Какой внутренний локальный порт, на котором будет слушать ACME-клиент acme.sh во время проверки домена Let's Encrypt:
```text
Loopback port for acme.sh (default 29380, not 80):
```
- просто нажмите `Enter`

---

- хотите ли вы изменить команду, которая запускается при каждом обнолении сертификата?
```text
This command will run on every certificate issue and renew.
Would you like to modify --reloadcmd for ACME? (y/n):
```
- нажмите `n` и нажите `Enter`

---

- хотите использовать выпущенный сертификат для панели?
```text
Would you like to set this certificate for the panel? (y/n):
```
- нажмите `y` и нажите `Enter`

---

- установка панели выполнена:
```text
═══════════════════════════════════════════
     Panel Installation Complete!
═══════════════════════════════════════════
```

---

- установка утилиты Fail2ban:
```text
Install Fail2ban and enable IP Limit? [Default n]:
```
- нажмите `y` и нажите `Enter`

---

✅ Дождитесь полного окончания установки (когда строчечки перестанут бежать по экрану и страшный компьютер перестанет печатать всё за вас), отмотайте строчки на сообщение `Panel Installation Complete!` и скопируйте его целиком.

---

⚠️❗⚠️❗ На данном этапе вы уже получили URL для входа в панель. ОБЯЗАТЕЛЬНО проверьте, что он открывается в чистом интернете без VPN! Если панель не грузится, значит IP адрес уже заблокирован. Дальнейшая настройка сервера без смены IP адреса у хостера бесполезна! ❗⚠️❗⚠️

Если всё в порядке и без VPN вы видите окно ввода логина и пароля в панель, то контрольная перезагрузка и можно приступать к настройке протоколов.

```bash
reboot
```

---

## 1.5 Настройки панели (опционально):


:rainbow_flag: Флаг страны или любой другой эмодзи в качестве favicon панели:
<details>
     <summary>[открыть]</summary>
<br>

⬇️⬇️⬇️

1. Перейдите по адресу: https://ru.piliapp.com/emoji/list/
2. Найдите [флаг](https://ru.piliapp.com/emoji/list/flags/#emoji-list) нужной вам страны или любой другой эмодзи
3. При нажатии на эмодзи он автоматически копируется в буфер обмена
4. Перейдите по адресу: https://www.ilovesvg.com/emoji-to-svg-converter
5. Вставьте эмодзи в поле ввода и нажмите "Convert emoji text"
6. Далее нажмите кнопку "Copy SVG" под картинкой
7. Перейдите по адресу: https://www.base64encode.org или https://encodeall.github.io/base64_encode.html
8. Вставьте содержимое буфера обмена в верхнее поле и нажмите кнопку "ENCODE"
9. Далее под нижнем полем ввода нажмите кнопку "Copy to clipboard"
10. Перейдите в панель LucX-UI в раздел меню `Настройки панели` -> `Панель`, в поле `Иконка вкладки` вставьте содержимое буфера обмена
11. Нажмите кнопку `Сохранить`, а затем `Перезапустить панель`

Итогом будет иконка во вкладке браузера, которая позволит вам легче находить и понимать где какая панель.

⬆️⬆️⬆️

<br>
</details>

---

## 2. Создание VLESS + Reality подключения:

1️⃣ Открыть в панели раздел меню `Входящие`.

2️⃣ Нажать кнопку `+ Создать подключение`.

3️⃣ На вкладке `Основное`:
   -  написать в поле `Примечание`: `VLESS`
   -  выбрать в списке `Протокол`: `vless`
   -  написать в поле `Порт`: `443`

4️⃣ На вкладке `Безопасность`:
   -  переключить `Бозопасность` на `Reality`
   -  выбрать в списке `uTLS`: `firefox`
   -  нажать кнопку `Найти цель`, выбрать `nvidia.com`
   -  удалить из поля `SNI` азиатские домены (`.cn, .jp, .asia`) и другие подозрительные, длинные адреса

❗при создании ссылки для подключения VLESS протокола (см. последний пункт "Проверка связи") из поля SNI берётся случайный домен, если попадётся домен, который не открывается из вашей сети, то VPN не заработает❗

5️⃣ На вкладке `Сниффинг`:
   -  переключить `Включить`

6️⃣ Нажать `Создать`

✅ На этом этапе VLESS должен работать самостоятельно на порту 443 (см. последний пункт "Проверка связи").

---

## 3. Включение Masking

❗В режиме маскировки IP сервера прописывается внутри панели. При смене IP адреса у хостера панель упадёт. Отключите маскировку перед сменой IP.❗

1️⃣ Открыть в панели раздел меню `Настройки панели` → `Masking`
   -  нажать кнопку `Включить маскировку 443`
   -  написать в поле `Публичный хост`: `ваш домен или поддомен`
   -  нажать кнопку `Применить`
   -  нажать кнопку `Применить` во всплывшем окне

✅ На этом этапе можно ещё раз проверить VLESS подключения с клиента (см. последний пункт "Проверка связи").

---

## 4. Создание Cover Site (сайт-заглушка)

1️⃣ Открыть в панели раздел меню `Входящие`.

2️⃣ Нажать кнопку `+ Создать подключение`.

3️⃣ На вкладке `Основное`:
   -  написать в поле `Примечание`: `Cover site`
   -  выбрать в списке `Протокол`: `сover site`
   -  написать в поле `Адрес`: `127.0.0.1`
   -  оставить в поле `Порт`: `443`

4️⃣ На вкладке `Протокол`:
   -  написать в поле `Hostname`: `ваш домен или поддомен`
   -  скопировать промпт:
```text
Create a distinctive, self-contained static website with three to five HTML pages, shared external CSS, an SVG favicon, a custom 404 page, and no remote resources. Use plain HTML/CSS and optional same-origin external JavaScript. Do not use inline script, inline CSS, forms, analytics, service workers, frames, or a client-side router. Output only deployable files, with index.html at the root and ordinary .html files for clean extensionless links. Do not mention Telegram or a proxy. Choose a modern, popular, and informative topic for the website. Provide a ZIP archive containing the entire website, ready for download.
```
   -  открыть [Gemini](https://gemini.google.com), дать ему этот промпт, подождать, скачать ZIP архив с сайтом
   -  нажимать кнопку `ZIP` пока не нужно
   -  нажать кнопку `Создать`
   -  нажать ✏️ (редактировать) в строке `Cover site`
   -  открыть вкладку `Протокол`
   -  нажать кнопку `ZIP`, выбрать и загрузить ZIP архив с сайтом (❗архив сайта подгружается нормально только после сохранения Inbound❗)
   -  нажать кнопку `Сохранить изменения`

5️⃣ Открыть раздел `Настройки панели` → `Masking`
   -  нажать кнопку `Вернуть`
   -  нажать кнопку `Применить`
   -  нажать кнопку `Применить` во всплывшем окне

✅ На этом этапе можно ещё раз проверить VLESS подключения с клиента (см. последний пункт "Проверка связи") и проветь что по адресу `ваш домен или поддомен` открывается сайт-заглушка.

---

## 5. Перевод VLESS на Self SNI

ℹ️ Эта операция опциональная. VLESS протокол у вас уже работает. Считается, что маскировка под собственным доменом более надёжная, нежели маскировка под доменом крупных компаний. Считается, что операция позволит прожить вашему серверу дольше без блокировки IP.

1️⃣ Открыть раздел `Настройки панели` → `Masking`
   -  нажать кнопку `Вернуть`

2️⃣ Открыть в панели раздел меню `Входящие`.

3️⃣ Нажать ✏️ (редактировать) в строке `VLESS`

4️⃣ На вкладке `Основное`:
   -  написать в поле `Адрес`: `127.0.0.1`
   -  написать в поле `Порт`: `1443`

5️⃣ На вкладке `Безопасность`:
   -  в строке `Цель`, напишите `ваш домен или поддомен:443`
   -  в строке `SNI` удалите всё и впишите только `ваш домен или поддомен`

6️⃣ Нажать кнопку `Сохранить изменения`

7️⃣ Открыть раздел `Настройки панели` → `Masking`
   -  поставить галку `Панель на 443` (❗После включения "Панель на 443", ранее выданные подписки через панель (пока она работала на своём порту) не будут работать❗)
   -  нажать кнопку `Применить`
   -  нажать кнопку `Применить` во всплывшем окне

---

## 6. Создание Telegram WEB Proxy

1️⃣ Открыть в панели раздел меню `Входящие`.

2️⃣ Нажать кнопку `+ Создать подключение`.

3️⃣ На вкладке `Основное`:
   -  написать в поле `Примечание`: `TWP`
   -  выбрать в списке `Протокол`: `Telegra WEB proxy Legacy`
   -  оставить в поле `Порт`: `443`

4️⃣ На вкладке `Протокол`:
   -  написать в поле `Hostname`: `ваш домен или поддомен`
   -  влючить `Behind cover`
   -  (▶️ через SSH) на сервере проверить где лежит сайт, обычно он уже расположен в каталоге `cover-3-site`
```bash
ls -lah /usr/local/x-ui/bin/tunnel/
```
   -  переключить в строке `Сайт-камуфляж` в `Каталог`
   -  вставить в поле `Каталог` адрес, где уже лежит сайт `/usr/local/x-ui/bin/tunnel/cover-3-site`
   -  нажать кнопку `Создать`
   -  нажать ✏️ (редактировать) в строке `TWP`
   -  открыть вкладку `Протокол`
   -  (▶️ в Telegram) открыть `Избранное` (сообщения самому себе) у себя в телеграм, вставить туда ссылку:
```json
tg://webproxy?server=ВАШ_ДОМЕН&secret=СЕКРЕТ
```
   -  (▶️ в Telegram)заменить `ВАШ_ДОМЕН` на `ваш домен или поддомен` из поля `Hostname` во вкладке `Протокол`
   -  (▶️ в Telegram)заменить `СЕКРЕТ` на `Секрет` из поля `Секрет` во вкладке `Протокол`
   -  (▶️ в Telegram)отправить сообщение, открыть ссылку из чата, подключить прокси 
   -  нажать кнопку `Сохранить изменения`

---

## 7. Создание AmneziaWG версии 3.1

1️⃣ Открыть в панели раздел меню `Входящие`.

2️⃣ Нажать кнопку `+ Создать подключение`.

3️⃣ На вкладке `Основное`:
   -  написать в поле `Примечание`: `AWG 3.1`
   -  выбрать в списке `Протокол`: `AmneziaWG (LucX)`
   -  оставить случайный порт в поле `Порт`

4️⃣ На вкладке `Протокол`:
   -  выбрать в списке `Версия AWG`: `3.1 - AWG3 + случайные хвосты`
   -  написать в поле `DNS`: `9.9.9.10, 9.9.9.9`
   -  нажать в строке `Обфурскация` кнопку `Сгенерировать`
   -  написать в поле `Сканировать хост`: `google.com`
   -  нажать кнопку `Захват`
   -  нажать кнопку `Создать`

---

## 8. Создание Hysteria2 (опционально)

ℹ️ Эта операция опциональная. Протокол Hysteria2 описан здесь исключительно в качестве примера. Предполагается его использование в клиенте [Karing](https://karing.app/ru/download).

1️⃣ Открыть в панели раздел меню `Входящие`.

2️⃣ Нажать кнопку `+ Создать подключение`.

3️⃣ На вкладке `Основное`:
   -  написать в поле `Примечание`: `Hysteria2`
   -  выбрать в списке `Протокол`: `hysteria`
   -  оставить случайный порт в поле `Порт`

4️⃣ На вкладке `Поток`:
   -  удалить `UDP Mask 1` - 🗑️

5️⃣ На вкладке `Безопасность`:
   -  в строке `SNI`, напишите `ваш домен или поддомен`
   -  в списке `uTLS` выберите `firefox`
   -  нажать кнопку `Установить сертификат панели`

6️⃣ На вкладке `Сниффинг`:
   -  переключить `Включить`

7️⃣ Нажать `Создать`

---

## 9. Выход через WARP

ℹ️ Эта операция позволяет разделить IP адреса для входа и выхода трафика. По идее сервер с таким разделением вызывает меньше подозрения. После выполнения инструции ниже интернет будет видеть вас с IP адресов компании Claudflare, которая бесплатно предоставляет функцию WARP.

⚠️ Некоторые сервисы, программы, сайты и ИИ чувствительны к пользователям из-за WARP'а и могут перестать работать или пускать вас. Их не много, но если у вас что-то не работает, то не торопитесь чинить свой сервер. Проверьте сначала доступ без WARP. 

1️⃣ Открыть в панели раздел `Конфигация Xray` → `Xray outbounds`

2️⃣ Нажать кнопку `⋮ Ещё` и выбрать `WARP`

3️⃣ Нажать кнопку `Создать аккаунт WARP`, затем нажать кнопку `+ Добавить исходящий` и ❗ОБЯЗАТЕЛЬНО❗ нажать кнопку `Сохранить`

4️⃣ Открыть в панели раздел `Конфигация Xray` → `Маршрутизация`

5️⃣ Выбрать в списке `Исходящий по умолчанию`: `warp` и ❗ОБЯЗАТЕЛЬНО❗ нажать кнопку `Сохранить`

✅ После этого ВЕСЬ трафик выходящий с VPN сервера будет выходить с IP адресов компании Claudflare, которая бесплатно предоставляет функцию WARP. Если не настроено каких-либо отдельных правил в самой маршрутизации.

---

⚖️ Дополнительно можно немного усложнить схему и использовать два WARP выхода через балансировщик. На случай если один из них упадёт:
   -  в панели раздел `Конфигация Xray` → `Xray outbounds`
   -  нажать кнопку `⋮ Ещё` и выбрать `WARP`
   -  нажать кнопку `+ Добавить аутбаунд WARP через MASQUE` и ❗ОБЯЗАТЕЛЬНО❗ нажать кнопку `Сохранить`
   -  в панели раздел `Конфигация Xray` → `Балансировщик` нажать кнопку `+ Балансировщик`
   -  написать в поле `Тег`: `balance2warp`, выбрать в списке `Стратегия`: `Least ping`, выбрать в списке `Селектор`: `warp` и `warp-masque`, выбрать в списке `Fallback`: `blocked` и нажать кнопку `Создать`
   -  открыть в панели раздел `Конфигация Xray` → `Маршрутизация`, выбрать в списке `Исходящий по умолчанию`: `blocked` и ❗ОБЯЗАТЕЛЬНО❗ нажать кнопку `Сохранить`
   -  открыть в панели раздел `Конфигация Xray` → `Маршрутизация`, открыть вкладку `Маршрутизация`, нажать кнопку `+ Маршрутизация`
   -  выбрать в списке `Теги входящих` все свои подключения (inbounds), такие как VLESS, AmneziaWG, Telegram WEB Proxy и другие, которые вы создали
   -  выбрать в списке `Тег балансировщика`: `balance2warp` и нажать кнопку создать и ❗ОБЯЗАТЕЛЬНО❗ нажать кнопку `Сохранить`

⚠️ ПОМНИТЕ, что после данной настройки трафик с сервера выходит или через WARP или не выходит совсем. Но шансы падения сразу двух аккаунтов WARP крайне малы.

---

## 10. Проверка связи

1️⃣ Открыть в панели раздел меню `Клиенты`.

2️⃣ Нажать кнопку `+ Добавить клиентов`.

3️⃣ На вкладке `Основное`:
   -  написать в поле `Email`: `Test`
   -  выбрать в списке `Привязанные входящие`: `VLESS`

4️⃣ На вкладке `Учетные данные`:
   -  выбрать в списке `Flow`: `xtls-rprx-vision`
   -  нажать кнопку `Создать`
   -  нажать ⬜ (QR-код) в строке `Test`
   -  свернуть первый QR-код и развернуть второй QR-код (первый это подписка, второй сервер)
   -  отсканировать из приложения клиента или скопировать ссылку для подключения

❗ссылка для подключения по VLESS протоколу подходит одна на неограниченое количество устройств, можно сделать только одного клиента❗

---

5️⃣ Нажать кнопку `+ Добавить клиентов`.

6️⃣ На вкладке `Основное`:
   -  написать в поле `Email`: `TestAWG`
   -  выбрать в списке `Привязанные входящие`: `AWG 3.1`
   -  нажать кнопку `Создать`
   -  нажать ⬜ (QR-код) в строке `TestAWG`
   -  свернуть первый QR-код и развернуть второй или третий QR-код (первый это подписка, второй это ссылка `vpn://`, третий это `.conf` файл)
   -  открыть ссылку или добавить файл конфигурации в приложение клиент

❗ссылка (или файл конфигурации) для подключения по протоколу AmneziaWG СТРОГО - ОДИН КЛИЕНТ на ОДНО устройство, количество клиентов в панели не ограничено❗

---

7️⃣ Нажать кнопку `+ Добавить клиентов`.

8️⃣ На вкладке `Основное`:
   -  написать в поле `Email`: `TestHy`
   -  выбрать в списке `Привязанные входящие`: `Hysteria2`
   -  нажать кнопку `Создать`

 -  нажать ⬜ (QR-код) в строке `TestHy`
 -  свернуть первый QR-код и развернуть второй QR-код (первый это подписка, второй сервер)
 -  отсканировать из приложения клиента или скопировать ссылку для подключения

❗ссылка для подключения по Hysteria протоколу подходит одна на неограниченое количество устройств, можно сделать только одного клиента❗

---

# Автообновление (опционально)

Ниже полный блок, который создаёт скрипт обслуживания, systemd-службу и таймер. Каждый день в **03:30 по московскому времени** сервер обновляет Debian, затем LucX-UI и, если всё прошло успешно, перезагружается.

### **1. Создание скрипта обновления**

```bash
cat > /usr/local/sbin/lucx-maintenance.sh <<'EOF'
#!/bin/bash
set -Eeuo pipefail

echo "===== LucX maintenance started: $(date -Is) ====="

echo "===== APT UPDATE ====="
apt-get update

echo "===== APT UPGRADE ====="
DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a apt-get upgrade -y

echo "===== APT AUTOCLEAN ====="
apt-get autoclean -y

echo "===== LucX-UI UPDATE ====="
printf 'y\n' | x-ui update

echo "===== Maintenance completed: $(date -Is) ====="
echo "===== Rebooting server in 10 seconds ====="
sleep 10
systemctl reboot
EOF

chmod 700 /usr/local/sbin/lucx-maintenance.sh
```

### **2. Создание systemd-службы**

```bash
cat > /etc/systemd/system/lucx-maintenance.service <<'EOF'
[Unit]
Description=LucX automatic system and panel update
Wants=network-online.target
After=network-online.target

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/lucx-maintenance.sh
StandardOutput=journal
StandardError=journal
EOF
```

### **3. Создание таймера на 03:30 МСК**

```bash
cat > /etc/systemd/system/lucx-maintenance.timer <<'EOF'
[Unit]
Description=Daily LucX maintenance at 03:30 Moscow time

[Timer]
OnCalendar=*-*-* 03:30:00 Europe/Moscow
Persistent=true
Unit=lucx-maintenance.service

[Install]
WantedBy=timers.target
EOF
```

### **4. Активация таймера**

```bash
systemctl daemon-reload

systemd-analyze calendar '*-*-* 03:30:00 Europe/Moscow'

systemctl enable --now lucx-maintenance.timer
```

### **5. Проверка расписания**

```bash
systemctl status lucx-maintenance.timer --no-pager
systemctl list-timers lucx-maintenance.timer
```

В выводе `list-timers` смотри колонку `NEXT` — там должно быть следующее срабатывание в 03:30 МСК.

### **6. Просмотр журнала выполнения**

Посмотреть журнал последнего обновления:

```bash
journalctl -u lucx-maintenance.service
```

Посмотреть только последние 100 строк:

```bash
journalctl -u lucx-maintenance.service -n 100 --no-pager
```

### **7. Управление таймером**

Остановить автоматическое обслуживание:

```bash
systemctl disable --now lucx-maintenance.timer
```

Включить обратно:

```bash
systemctl enable --now lucx-maintenance.timer
```

### **8. Тестовый запуск**

```bash
systemctl start lucx-maintenance.service
```

### **Как это работает**

1. **03:30 МСК** — запускается обслуживание.
2. Выполняется `apt-get update` и `apt-get upgrade -y`.
3. Выполняется `apt-get autoclean`.
4. Запускается `x-ui update`, ему передаётся подтверждение `y`.
5. Если все предыдущие команды завершились успешно — пауза 10 секунд и перезагрузка VPS.

**Важные замечания:**

- `set -Eeuo pipefail` останавливает скрипт при ошибке. Если обновление не удалось, до перезагрузки дело не дойдёт.
- `Persistent=true` позволяет выполнить пропущенный запуск после включения выключенного сервера.
- Автоматический `reboot` означает, что после успешного обновления VPS будет недоступен на время перезагрузки.
- Первый запуск лучше проверить вручную в удобное время, учитывая, что он закончится перезагрузкой.

---

# Клиенты

INCY - https://incy.cc

Hiddify - https://hiddify.com

v2RAGE - https://v2rage.com/ru/

UxWay - [iOS](https://apps.apple.com/ru/app/uxway/id6762559624) | [Android](https://play.google.com/store/apps/details?id=com.buttone.client)

Shadowrocket - [iOS](https://apps.apple.com/ru/app/shadowrocket/id932747118)

SMProxy - https://smproxy.io

Clash Mi - https://clashmi.app/download

Prizrak-Box - https://github.com/legiz-ru/Prizrak-Box

Karing - https://karing.app/ru/download

Throne - https://throneproj.github.io/downloads/

Rawline - https://github.com/ttrroyy

YPtun - https://github.com/yanisplugg/yptun

Happ - https://happ.info/ru/

v2RayTun - https://v2raytun.com

v2rayNG / v2rayN - https://github.com/2dust

AmneziaVPN - https://amnezia.org/ru/downloads

AmneziaWG - [iOS](https://apps.apple.com/ru/app/amneziawg/id6478942365) | [Android](https://play.google.com/store/apps/details?id=org.amnezia.awg)

DefaultVPN - https://dfvpn.com

WG Tunnel - https://wgtunnel.com/download

Trust Tunnel - https://trusttunnel.org

---
ё
