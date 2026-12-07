# Voice Narrator CLI для агентов / Agent CLI

Нативный локальный интерфейс командной строки. Не требует открытого окна, MCP-сервера или ключей API. Его можно вызывать из shell, Python или инструмента агента.

## Запуск / Launch

Готовая сборка:

```bash
CLI="$HOME/Desktop/Voice Narrator.app/Contents/MacOS/voice-narrator"
"$CLI" models
```

Из исходников, из корня репозитория:

```bash
swift build --product voice-narrator
CLI="$(swift build --show-bin-path)/voice-narrator"
"$CLI" help
```

Для MLX бинарник внутри `.app` автоматически находит соседний `Resources/qwen_worker.py`. При сборке из исходников запускайте из корня репозитория либо задайте `VOICE_NARRATOR_QWEN_WORKER` абсолютным путём к **локальному скрипту этой сборки**. Используйте тот же macOS-аккаунт, что и у GUI, чтобы переиспользовать кеш и установленное окружение MLX. Веса могут загружаться из сети при `prepare` (а для Core ML также при первом `render`); текст, голосовой референс и результат не загружаются на внешние сервисы. `models` и `help` не загружают модели и не проверяют сеть.

## Команды / Commands

| Команда | Назначение |
| --- | --- |
| `help` | Синтаксис команд в поле `usage`. |
| `models` | Модели, точные ID голосов, языки, необходимость и длительность референса, доступные пресеты. |
| `prepare --voice ID` | Подготавливает локальную модель. Для Vox/Qwen требуется среда MLX; при первой установке CLI использует Homebrew `uv`, если он установлен. |
| `render --voice ID --input PATH --out PATH.wav` | Полностью озвучивает UTF-8 TXT/Markdown и атомарно публикует WAV. `--input -` читает текст из stdin. |

`render` принимает `--preset dry\|natural\|warm\|dark\|clear\|soft\|studio` (по умолчанию `studio`), `--speed 0.85…1.18`, `--direction 'conversational'`, `--preview` (только первый фрагмент), `--no-dictionary` (отключить встроенные словари), `--quiet` (не печатать прогресс самого CLI) и `--force` (заменить существующий WAV). Разметка сценария та же, что в приложении: например, `[pause: 700]`, `[delivery: calm]`, `[at: 00:25]`. Входной сценарий: не более 256 000 байт UTF-8 и 25 000 произносимых знаков. Автоматически выбирать голос по языку текста CLI не пытается: язык задаёт указанный ID.

```bash
# Короткий английский дубль без референса
printf 'The ocean looks different today.\n' |
  "$CLI" render --voice am_adam --input - --out ./preview.wav --preview

# Английская дорожка Vox, встроенный мужской голос, без обработки
"$CLI" prepare --voice voxENMale
"$CLI" render --voice voxENMale --input ./script.md --out ./voice.wav --preset dry

# Русская дорожка без референса
"$CLI" render --voice M1 --input ./script-ru.txt --out ./voice-ru.wav --preset studio

# Vox: собственный или явно разрешённый голос, с точной расшифровкой
"$CLI" render --voice voxENClone --input ./script.md --out ./my-voice.wav \
  --reference ./reference.wav --transcript-file ./reference.txt --voice-consent --preset studio
```

Для клонирования `--voice-consent` означает, что вызывающий подтвердил использование своего или явно разрешённого голоса. Флаг не заменяет фактическое разрешение. Референс, расшифровка и согласие обязательны одновременно. Для Vox нужен чистый дубль 3–12 секунд; для других движков точный диапазон есть в `models`. Если качество важнее скорости, выбирайте Vox BF16 и проверяйте короткий пример перед длинной дорожкой.

## Машинный протокол / Machine protocol

Каждый завершившийся вызов печатает **одну строку JSON** в stdout, включая обрабатываемые ошибки. Прогресс и диагностика сторонних библиотек идут в stderr (даже при `--quiet` сторонняя библиотека может написать в stderr). Не объединяйте потоки, если агент читает JSON. Фиксированная версия контракта: `schema_version: 1`. При успехе всегда есть `ok: true` и `command`.

Пример успешного рендера:

```json
{"schema_version":1,"ok":true,"command":"render","output":"/tmp/preview.wav","model":"kokoro","voice":"am_adam","duration_seconds":3.41,"sample_rate_hz":24000,"peak_dbfs":-3.0,"preview":true,"preset":"studio"}
```

Ошибка: `{"schema_version":1,"ok":false,"error":{"code":"unknown_voice","message":"Unknown voice ID. Use the models command."}}`. `message` предназначен для человека; ветвитесь по `error.code` и коду выхода. `0` — успех, `2` — неверные аргументы/референс не указан, `3` — файл входа или разметка сценария, `4` — модель или синтез, `5` — файл вывода, `130` — кооперативная остановка через Ctrl-C, `1` — внутренняя ошибка протокола. Жёстко завершившийся процесс не обязан выдавать JSON. При `engine_busy` дождитесь завершения активной задачи MLX или поставьте новую в свою очередь; при `model_not_prepared` выполните `prepare`.

### Безопасность файлов / File safety

Указывайте уже существующую родительскую папку. WAV сначала записывается в приватную временную папку рядом с выходным файлом; готовая дорожка публикуется одной атомарной операцией на той же файловой системе. Без `--force` существующий файл не заменяется, даже если появился во время синтеза. `--force` заменяет обычный файл, но не разрешает затереть сценарий, запись-референс или расшифровку. При обрабатываемой ошибке временные файлы удаляются; жёсткое завершение может оставить папку `.voice-narrator-*`, но не незаконченный WAV по итоговому пути. MLX защищён общей блокировкой между CLI и GUI: при активной подготовке или генерации вторая тяжёлая задача возвращает `engine_busy`. Для серии используйте очередь процессов агента.

### Вызов из Python / Python example

```python
import json
import subprocess
from pathlib import Path

cli = Path.home() / "Desktop/Voice Narrator.app/Contents/MacOS/voice-narrator"
job = subprocess.run(
    [str(cli), "render", "--voice", "am_adam", "--input", "-",
     "--out", "/tmp/narrator-demo.wav", "--preview", "--quiet"],
    input="The ocean looks different today.", text=True,
    stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=180,
)
if not job.stdout:
    raise RuntimeError(f"No response (exit {job.returncode})")
result = json.loads(job.stdout)
if job.returncode != 0 or not result["ok"]:
    raise RuntimeError(result["error"]["code"])
print(result["output"])
```

## Задание для монтажа / Video job

Команда `video` предназначена для локальной работы агента с видео: сценарий и параметры фиксируются в одном JSON, на диск попадает готовый WAV, а в stdout возвращается машиночитаемый манифест результата. Никаких входов по сети, фона, доступа к микрофону или публикации видео. Работает с уже подготовленными VoxCPM2 и Qwen; для остальных моделей используйте `render`.

1. Один раз подготовьте выбранный голос: `"$CLI" prepare --voice voxENMale`. Эта **отдельная** команда может скачать веса.
2. Сохраните рядом со сценарием следующий `voice-job.json`:

```json
{
  "schema_version": 1,
  "job_id": "airflow-devlog-01-intro-v1",
  "input": "Narration.md",
  "output": "AIRFLOW — Narration.wav",
  "voice": "voxENMale",
  "preset": "studio",
  "speed": 1.03,
  "direction": "conversational",
  "preview": false,
  "no_dictionary": false
}
```

3. Проверьте задание и синтезируйте дорожку:

```bash
"$CLI" video --job "/path/to/voice-job.json" --dry-run
"$CLI" video --job "/path/to/voice-job.json"
```

Обязательны `schema_version`, `job_id`, `input`, `output` и `voice`. `job_id` начинается с латинской буквы или цифры, не длиннее 96 символов (пробелы нельзя; точка, дефис и подчёркивание допустимы). Относительные пути вычисляются от папки JSON, не от текущей папки процесса. Абсолютные локальные пути также допустимы, папка вывода должна существовать. `--dry-run` проверяет поля, сценарий, пути, согласие и референс при необходимости, но не запускает модель и не создаёт выходных файлов. Готовность кеша проверяется при синтезе. Используйте `--quiet` для меньшего количества сообщений в stderr.

Для своего голоса используйте ID `voxENClone` или `voxRUClone` и добавьте в тот же JSON объект:

```json
"reference": {
  "audio": "reference.wav",
  "transcript": "reference.txt",
  "consent": true
}
```

Расшифровка должна дословно совпадать с записанной фразой. Используйте только свою запись либо запись человека, явно разрешившего такой синтез. `video` не читает микрофон и не передаёт модельному серверу текст, референс или дорожку. При подготовленных весах рендер идёт из локального кеша.

Выходной JSON включает `command: "video"`, `job_id`, `output`, `job_fingerprint` и `reused`. Готовый WAV сопровождается `sha256`, `sample_rate_hz`, `duration_seconds` и `peak_dbfs`. Чтобы сохранить манифест для монтажа, перенаправьте stdout в новый файл по своему выбору. При повторном запуске с тем же заданием и неизменившимся WAV приложение вернёт этот результат с `reused: true`, не трогая аудиофайл. Если сценарий, референс или настройки изменились, задайте новое имя WAV: найденный файл **никогда** не перезаписывается в режиме `video`. Отсутствие отметки задания возвращает `output_exists`, повреждённое аудио с отметкой возвращает `output_changed`. Для новой генерации после обновления движка измените `job_id` и выходной путь.

Отметка повтора и контрольная сумма пишутся как расширенный атрибут WAV **до** публикации файла. Используйте локальный диск с поддержкой xattr (например, APFS). Если другой инструмент скопирует WAV без атрибута, файл останется обычным WAV и будет пригоден для монтажа, но не подойдёт для повтора по тому же имени.

Voice Narrator 1.2: a Vox video job can also include `"vox_controls":{"prompt":"Warm documentary voice","steps":16,"guidance":2.0}`. All cached video models accept optional `"rnnoise_strength":0.6` for local noise reduction. Alternatively use `"deep_filter_strength":0.7` after installing the pinned model in the app. Do not select both; omit them on clean synthesis. A changed setting represents a new render, not an update to an existing WAV. Use `[vox: …]` and `[vox: default]` in the input script for passage-specific Vox performance cues. See [the scenario guide](SCENARIO.md).

For an exact saved studio sound, a video manifest may supply `mastering_override` with the full serialized `SoundSettings` object (camel-case keys as saved by the studio). Values are validated against the UI ranges. This override also enters the job fingerprint, so an earlier WAV cannot be mistaken for a render with different mastering.
