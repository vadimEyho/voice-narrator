# Как писать сценарий для Voice Narrator

Сценарий — UTF‑8 TXT или Markdown. Пишите произносимый текст обычными абзацами. Заголовки с `#`, заметки с `>`, блоки кода и служебные строки в квадратных скобках не звучат. Метки ставьте **на отдельной строке перед фрагментом**, не внутри фразы.

## Разметка

| Метка | Что делает |
| --- | --- |
| `[delivery: calm]` | Меняет темп, паузы и динамику следующих фрагментов. Также доступны `conversational`, `energetic`, `emphasis` и простые сочетания: `calm, softer`. |
| `[delivery: default]` | Возвращает общую подачу из настроек. |
| `[vox: Warm, quietly amused, with a dry punchline]` | Нативное указание VoxCPM2 для следующих реплик. Описывайте одну манеру конкретно: настроение, темп, дикцию; не вписывайте в метку саму реплику. |
| `[vox: default]` | Снимает локальную режиссуру Vox. Снова действует общий промпт из «Обработки» или встроенная подача. |
| `[pause: 650]` | Тишина в миллисекундах перед следующим блоком. |
| `[at: 00:13]` | Начало следующего блока на таймкоде итоговой дорожки. Если предыдущая речь не умещается, надо сократить её или сдвинуть метку. |
| `[end: 00:31]` | Итоговая длительность WAV. Последняя реплика должна закончиться до этого времени. |

Для не-Vox движков используйте `[delivery: …]` без `[vox: …]`. Точные таймкоды проверяются при полном экспорте, а не при превью первой фразы. По умолчанию ничего не публикуется. Живой референс помогает сохранить ваш тембр и акцент; текстовая режиссура не заменяет образец голоса.

## Готовый фрагмент для англоязычного девлога

```markdown
# Hook — follow first shot

[at: 00:01]
[delivery: energetic]
[vox: Brisk, conversational, with a hint of disbelief]

I built a flight game. And somehow, the ocean had a corner.

[pause: 450]
[vox: Very dry, let the punchline land without exaggerating]

I checked. It wasn't a feature.

# What changed — show the shoreline

[at: 00:13]
[delivery: calm, softer]
[vox: Measured and curious, explain it like you're talking to one friend]

The real problem was the line between what the game draws close to the plane and what it draws out at the horizon.

[vox: default]
[delivery: default]
[at: 00:25]

Here's what changed when those two systems finally agreed.

[end: 00:33]
```

Сначала проверяйте 1–2 коротких абзаца. Слишком много разных указаний в одной метке даёт менее предсказуемый результат. Держите имена и произношение в тексте или словаре, постановку голоса — в указании Vox, а привязку к кадрам — в таймкодах.
