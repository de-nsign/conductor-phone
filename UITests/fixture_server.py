import json
import os
import struct
import subprocess
import sys
import threading
import time
import zlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

DONE = 'b0000000-0000-4000-8000-000000000001'
LIVE = 'b0000000-0000-4000-8000-000000000002'
ASK = 'a5c0ffee-0000-4000-8000-000000000001'
TEXT = 'b0000000-0000-4000-8000-000000000006'
TABLES = 'b0000000-0000-4000-8000-000000000008'
LONGASK = 'b0000000-0000-4000-8000-000000000009'
PICS = 'b0000000-0000-4000-8000-000000000007'
GALLERY = 'b0000000-0000-4000-8000-000000000010'
LINKS = 'b0000000-0000-4000-8000-000000000011'
SIZES = 'b0000000-0000-4000-8000-000000000014'
THINK = 'b0000000-0000-4000-8000-000000000015'
FAIL = 'b0000000-0000-4000-8000-000000000016'
BACKED = 'b0000000-0000-4000-8000-000000000017'
OLD = 'b0000000-0000-4000-8000-000000000012'
NOW = time.strftime('%Y-%m-%dT%H:%M:%S.000Z', time.gmtime())

def tab(sid, title, repo, ws, status='idle', **kw):
    return {'id': sid, 'title': title, 'status': status, 'model': 'opus-5-5-1m', 'effort': kw.get('effort', 'high'),
            'unread': int(kw.get('unread', False)), 'created_at': '2026-01-02T00:00:00.000Z', 'last_at': NOW, 'end_at': NOW, 'workspace_id': ws, 'branch': 'feature/' + ws[:6], 'repo': repo,
            'agent': 'claude', 'phone': {'running': False, 'queued': 0}, 'fast': False, **kw.get('extra', {})}

QUESTION = [{'id': 'q1', 'header': 'Формат', 'multi': False, 'other': True,
             'question': 'В каком виде выгружать отчёт? Таблица удобнее для расчётов, а страница сразу открывается на '
                         'телефоне и её проще переслать. От ответа зависит, что делаю дальше.',
             'options': [{'label': 'Таблица', 'description': 'Одна строка на день, столбцы с итогами. Открывается в любой '
                                                            'программе для таблиц, формулы сохраняются.'},
                         {'label': 'Страница', 'description': 'Графики и короткий вывод сверху.'},
                         {'label': 'Оба вида', 'description': 'Сначала таблица, потом страница из неё.'}]}]

def turn(n, steps, end=True):
    out = [{'k': 'user', 'text': f'Задача {n}: проверь раздел {n} и поправь, что найдёшь', 'ts': NOW, 'id': f'u{n}'}]
    for i in range(steps):
        t = f't{n}-{i}'
        out.append({'k': 'thinking', 'text': f'Reading part {i + 1}: first how it works now, then the change.', 'ts': NOW})
        out.append({'k': 'tool', 'id': t, 'name': ('Bash', 'Read', 'Edit')[i % 3], 'label': f'Проверка части {i + 1}',
                    'detail': f'cat docs/part-{i + 1}.md', 'ts': NOW})
        out.append({'k': 'result', 'id': t, 'text': f'часть {i + 1}\nстрок: {40 + i}\nошибок нет', 'err': i == 4, 'ts': NOW})
        if i % 4 == 3:
            out.append({'k': 'text', 'text': f'Части до {i + 1} проверены, иду дальше.', 'ts': NOW})
    if end:
        out.append({'k': 'text', 'ts': NOW, 'text': f"""Раздел {n} проверен, всё сходится.

- **Заголовки** стали короче, повторы убраны.
- Ссылка на описание: [README](phone/README.md).
- Проверка: `python3 check.py {n}`

| Что | Было | Стало |
|---|---|---|
| Строк | {n * 40} | {n * 31} |
| Ошибок | {n} | 0 |

Дальше можно брать следующий раздел: он зависит только от этого, и ничего ждать не нужно."""})
        out.append({'k': 'end', 'err': False, 'ts': NOW})
    return out

CHATS = {DONE: [x for n in range(1, 12) for x in turn(n, 6)], LIVE: turn(1, 30, end=False)}

TABS = [
    tab(LIVE, 'Проверка разделов: ход идёт', 'app', 'ws-live-0001', 'working', effort='xhigh'),
    tab(DONE, 'Проверка разделов: всё готово', 'app', 'ws-done-0001', effort='medium'),
    tab(ASK, 'Выгрузка отчёта', 'site', 'ws-ask-00001', 'working', extra={'question': QUESTION}),
    tab('b0000000-0000-4000-8000-000000000003', 'Список задач на неделю', 'site', 'ws-orch-0001', unread=True),
    tab(FAIL, 'Перенос архива', 'site', 'ws-fail-0001', 'error'),
    tab('b0000000-0000-4000-8000-000000000004', 'Статьи для блога', 'site', 'ws-blog-0001', 'waiting', effort='low', extra={'tasks': [
        {'type': 'local_bash', 'text': 'Сборка сайта и проверка ссылок', 'since': NOW},
        {'type': 'subagent', 'text': 'Вычитка статей', 'since': NOW}]}),
    tab('b0000000-0000-4000-8000-000000000005', 'Письмо поставщику', 'app', 'ws-acc-00001', effort='max'),
    tab(TEXT, 'Выделение текста', 'app', 'ws-text-0001'),
    tab(PICS, 'Картинки агента', 'app', 'ws-pics-0001'),
    tab(GALLERY, 'Много картинок', 'app', 'ws-many-0001', 'working'),
    tab(TABLES, 'Широкие таблицы', 'app', 'ws-table-001', unread=True),
    tab(LONGASK, 'Выбор плана', 'app', 'ws-plan-0001', 'working', extra={'question': [
        {'id': 'q1', 'header': 'План', 'multi': False, 'other': True, 'question': 'Какой план берём?', 'options': [
            {'label': 'Сначала таблицы', 'description': 'Пояснение подлиннее, чтобы заняло больше трёх строк: сначала '
             'таблицы, потом списки и цитаты, затем код и картинки, а в самом конце общая проверка на маленьком экране, на '
             'крупном шрифте и в тёмной теме, и только после неё выкладка. Конец пояснения.'},
            {'label': 'Сначала списки', 'description': 'Короткое пояснение.'}]}]}),
]
TABS += [tab(SIZES, 'Размеры картинок', 'app', 'ws-size-0001'), tab(THINK, 'Мысли агента', 'app', 'ws-think-001', 'working')]
TABS.append(tab(LINKS, 'Файлы по ссылкам', 'site', 'ws-files-001'))
TABS[0]['phone']['running'] = True
LIMITS = {'name': 'phone', 'group': '', 'five': {'used': 34, 'reset': time.time() + 7200},
          'week': {'used': 61, 'reset': time.time() + 86400 * 3}, 'accounts': []}
ASK_ITEMS = [{'k': 'user', 'text': 'Сделай выгрузку отчёта за месяц', 'ts': NOW, 'id': 'u1'},
             {'k': 'thinking', 'text': 'I need to find out which format the report should have.', 'ts': NOW},
             {'k': 'tool', 'id': 't1', 'name': 'AskUserQuestion', 'label': 'Формат', 'detail': '', 'ts': NOW}]
TEXT_ITEMS = [{'k': 'user', 'text': 'Покажи сообщение целиком', 'ts': NOW, 'id': 'u1'},
              {'k': 'text', 'ts': NOW, 'text': '''Вот сообщение. Старт отдельно и **не зависит** от результата:

---

Первый абзац: порядок понятен, берём его в работу уже на этой неделе.

По первому разделу предлагаю так:

- старт: читаем раздел, собираем вопросы, правим текст, запускаем проверку
- дальше по одному разделу
  - вложенный пункт с `кодом`

1. первый шаг
10. десятый шаг подлиннее, чтобы строка перенеслась на следующую

> Цитата в две строки: она тоже выделяется вместе со всем остальным текстом.

```
bash phone/ios/typecheck.sh
```

| Модель | Ошибки |
|---|---|
| Мак | 5,2 % |
| iPhone | то же |

## Заголовок

Последний абзац: до него должен дотянуться ползунок.'''},
              {'k': 'end', 'ts': NOW}]
SITES = [('north-harbor-crew.example', 'Русский и английский, остальные языки ещё не выложены', '**Выложить** ещё 6 языков и проверить каждую страницу'),
         ('event-organizer-northtown.example', 'Старая биография автора и старые снимки команды', '**Выложить** новую: 7 лет опыта, три города, отзывы'),
         ('cheap-boat-rental-northtown.example', 'Старые фото с чужим знаком', '**Выложить** новые: лодка с воды, каюта, палуба на закате'),
         ('island-villa-rental.example', 'В слайдере мелькает серый кадр при первом открытии', '**Выложить** исправление'),
         ('wedding-proposal-ideas-northtown.example', 'Готов', 'Твой ответ про страницу в соцсети и подпись под ней'),
         ('long-boat-rental.example', 'Готов', 'Ничего'), ('birthday-in-northtown.example', 'Готов', 'Ничего'),
         ('harbor-jetski.example', 'Готов', 'Ничего'), ('party-decoration-northtown.example', 'Готов', 'Ничего'),
         ('buy-boat-northtown.example', 'Готов', 'Ничего'),
         ('clusterboatingnorthtownharbor.example', 'Готов', 'По последней сводке осталась одна проверка, конец таблицы')]
WIDE = lambda n: '\n'.join(['| ' + ' | '.join(f'Столбец {i + 1}' for i in range(n)) + ' |', '|---' * n + '|'] + [
    '| ' + ' | '.join(f'Строка {r + 1}, значение {i + 1} с длинным пояснением' if (r + i) % 2 else str(r * n + i) for i in range(n)) + ' |'
    for r in range(3)])
LONG = 'длинная строка, которая переносится несколько раз и должна быть видна вся, от первого слова до последнего'
TABLE_ITEMS = [{'k': 'user', 'text': 'Покажи таблицу', 'ts': NOW, 'id': 'u1'},
               {'k': 'text', 'ts': NOW, 'text': 'Сводка:\n\n| Сайт | Сейчас на домене | Что осталось |\n|---|---|---|\n' + '\n'.join('| ' + ' | '.join(r) + ' |' for r in SITES)},
               {'k': 'end', 'ts': NOW},
               {'k': 'user', 'text': 'А пять столбцов?', 'ts': NOW, 'id': 'u2'},
               {'k': 'text', 'ts': NOW, 'text': WIDE(5) + '\n\nПосле таблицы.'}, {'k': 'end', 'ts': NOW},
               {'k': 'user', 'text': 'А девять?', 'ts': NOW, 'id': 'u3'},
               {'k': 'text', 'ts': NOW, 'text': WIDE(9)}, {'k': 'end', 'ts': NOW},
               {'k': 'user', 'text': 'Остальные виды', 'ts': NOW, 'id': 'u4'},
               {'k': 'text', 'ts': NOW, 'text': f'- Список: {LONG}\n  - Вложенный: {LONG}\n\n> Цитата: {LONG}\n>\n> | А | Б |\n> |---|---|\n> | {LONG} | да |\n\n```\necho "Код: {LONG}"\n```\n\nКонец.'},
               {'k': 'end', 'ts': NOW}]
SHOT = '/api/shot?sid=' + PICS + '&pos='
PIC_ITEMS = [{'k': 'user', 'text': 'Посмотри картинки', 'ts': NOW, 'id': 'u1'},
             {'k': 'tool', 'id': 'p1', 'name': 'Read', 'label': 'chart.png', 'detail': '/work/shots/chart.png', 'ts': NOW},
             {'k': 'result', 'id': 'p1', 'text': '', 'err': False, 'ts': NOW, 'images': [SHOT + '3&n=0']},
             {'k': 'tool', 'id': 'p2', 'name': 'Read', 'label': 'closed.png', 'detail': '/work/closed.png', 'ts': NOW},
             {'k': 'result', 'id': 'p2', 'text': '', 'err': False, 'ts': NOW, 'images': [SHOT + '404&n=0']},
             {'k': 'text', 'text': 'Обе картинки посмотрел.', 'ts': NOW}, {'k': 'end', 'err': False, 'ts': NOW}]

GALLERY_ITEMS = [{'k': 'user', 'text': 'Посмотри все фото', 'ts': NOW, 'id': 'u1'}]
for i in range(1, 61):
    GALLERY_ITEMS += [
        {'k': 'tool', 'id': f'b{i}', 'name': 'Bash', 'label': f'Список папки {i}', 'detail': 'ls photos', 'ts': NOW},
        {'k': 'result', 'id': f'b{i}', 'text': 'ok', 'err': False, 'ts': NOW},
        {'k': 'tool', 'id': f'g{i}', 'name': 'Read', 'label': f'photo-{i}.jpg', 'detail': f'/work/photo-{i}.jpg', 'ts': NOW},
        {'k': 'result', 'id': f'g{i}', 'text': '', 'err': False, 'ts': NOW,
         'images': [f'/api/shot?sid={GALLERY}&pos=3&n={i * 10 + n}' for n in range(5 if i == 58 else 1)]}]

def picture(w, h):
    row = lambda y: b'\0' + b''.join(b'\x45\x92\xe5' if (x * 8 // w) % 2 and y > h - (x * 8 // w + 1) * h // 9 else b'\xf5\xe9\xc8' for x in range(w))
    part = lambda k, d: struct.pack('>I', len(d)) + k + d + struct.pack('>I', zlib.crc32(k + d))
    return (b'\x89PNG\r\n\x1a\n' + part(b'IHDR', struct.pack('>IIBBBBB', w, h, 8, 2, 0, 0, 0))
            + part(b'IDAT', zlib.compress(b''.join(row(y) for y in range(h)))) + part(b'IEND', b''))

PHOTOS = {'tall': (590, 1280), 'long': (600, 4000), 'wide': (2400, 500), 'small': (40, 40), 'huge': (5000, 7000)}
FRAMED = {}

def framed(name, w=None):
    if (name, w) not in FRAMED:
        W, H = PHOTOS[name]
        W, H = (w, max(1, H * w // W)) if w and w < W else (W, H)
        b = max(2, min(W, H) // 16)
        edge = b'\0' + b'\xff\0\xff' * W
        mid = b'\0' + b'\xff\0\xff' * b + b'\xf5\xe9\xc8' * (W - 2 * b) + b'\xff\0\xff' * b
        part = lambda k, d: struct.pack('>I', len(d)) + k + d + struct.pack('>I', zlib.crc32(k + d))
        z = zlib.compressobj(1)
        data = b''.join(z.compress(edge if y < b or y >= H - b else mid) for y in range(H)) + z.flush()
        FRAMED[name, w] = (b'\x89PNG\r\n\x1a\n' + part(b'IHDR', struct.pack('>IIBBBBB', W, H, 8, 2, 0, 0, 0))
                           + part(b'IDAT', data) + part(b'IEND', b''))
    return FRAMED[name, w]

SIZE_ITEMS = [{'k': 'user', 'text': 'Покажи все размеры', 'ts': NOW, 'id': 'u1'}]
for n in PHOTOS:
    SIZE_ITEMS += [{'k': 'tool', 'id': 's' + n, 'name': 'Read', 'label': f'{n}.png', 'detail': f'/work/{n}.png', 'ts': NOW},
                   {'k': 'result', 'id': 's' + n, 'text': '', 'err': False, 'ts': NOW, 'images': [f'/api/shot?sid={SIZES}&pos={n}&n=0']},
                   {'k': 'end', 'ts': NOW}]
SIZE_ITEMS += [{'k': 'text', 'ts': NOW, 'text': '\n\n'.join(f'[Файл {n}](/work/files/{n}.png)' for n in PHOTOS)}, {'k': 'end', 'ts': NOW}]
RU, EN = 'Сначала смотрю, как это устроено сейчас, потом меняю.', 'First I check how it works now, then I change it.'
MIX = 'Проверяю `server.py` и git status: файл conductor_db.py ещё не в master, поэтому сборку не запускаю.'
think = lambda text, ru=False: {'k': 'thinking', 'text': text, 'ts': NOW, **({'ru': True} if ru else {})}
THINK_ITEMS = [{'k': 'user', 'text': 'Первая задача', 'ts': NOW, 'id': 'u1'}, think('Готовая мысль по-русски: проверка закончена.', True),
               {'k': 'text', 'text': 'Первая задача готова.', 'ts': NOW}, {'k': 'end', 'ts': NOW},
               {'k': 'user', 'text': 'Вторая задача', 'ts': NOW, 'id': 'u2'}, *turn(3, 5, end=False)[1:],
               think(RU, True), think(EN), think(MIX, True)]
LINK_ITEMS = [{'k': 'user', 'text': 'Собери документы', 'ts': NOW, 'id': 'u1'},
              {'k': 'text', 'ts': NOW, 'text': 'Документы собраны.\n\n' + '\n\n'.join(f'[{t}](/work/files/{f})' for t, f in (
                  ('Договор PDF', 'contract.pdf'), ('Договор Word', 'contract.docx'), ('Снимок', 'photo.png'),
                  ('Пропавший PDF', 'later.pdf'), ('Неизвестный вид', 'dump.bin'), ('Заметки', 'notes.txt')))},
              {'k': 'end', 'ts': NOW}]

def pdf():
    lines = ['Contract', 'Section 1. Services', 'Section 2. Payment', 'Section 3. Terms']
    text = 'BT /F1 28 Tf 72 760 Td 40 TL ' + ' '.join(f'({s}) Tj T*' for s in lines) + ' ET'
    objs = ['<< /Type /Catalog /Pages 2 0 R >>', '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
            '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Contents 4 0 R /Resources << /Font << /F1 5 0 R >> >> >>',
            f'<< /Length {len(text)} >>\nstream\n{text}\nendstream', '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>']
    out, at = '%PDF-1.4\n', []
    for n, o in enumerate(objs, 1):
        at.append(len(out))
        out += f'{n} 0 obj\n{o}\nendobj\n'
    ref = len(out)
    out += f'xref\n0 {len(objs) + 1}\n0000000000 65535 f \n' + ''.join(f'{a:010d} 00000 n \n' for a in at)
    return (out + f'trailer\n<< /Size {len(objs) + 1} /Root 1 0 R >>\nstartxref\n{ref}\n%%EOF\n').encode()

def docx():
    text = '<meta charset="utf-8"><h1>Договор</h1><p>1. Услуги</p><p>2. Оплата</p><p>3. Сроки</p>'
    return subprocess.run(['textutil', '-stdin', '-format', 'html', '-convert', 'docx', '-stdout'], input=text.encode(), capture_output=True).stdout

RAW = {'contract.pdf': pdf(), 'contract.docx': docx(), 'later.pdf': pdf(), 'dump.bin': b'\0\1\2' * 500}
LATER = {'n': 0}
SHELF = 'b0000000-0000-4000-8000-000000000013'
BACK_TAB = tab(BACKED, 'Место на полке', 'app', 'ws-back-0001')
SHELF_TAB = tab(SHELF, 'Место на полке', 'app', 'ws-shelf-001')
OLD_TAB = tab(OLD, 'Старая задача', 'app', 'ws-old-0001')
BACK = {'on': False, 'place': 0, 'said': []}
SHELF_ITEMS = turn(1, 2)
FILES = {'phone/README.md': '# Кондуктор с телефона\n\nВкладки Кондуктора на iPhone: список, переписка, отправка текстом, '
         'голосом и с фото.\n\n- **Ссылки** нажимаются все.\n- Файл открывается экраном чтения.\n\n```\nbash phone/ios/build.sh\n```\n'}
LOG = []
NEW = {'at': 0, 'asked': 0}
VOICE = {'slow': False}
APP = {'build': 0}

NET = {'mode': 'ok', 'held': [], 'got': [], 'keys': set()}

def net_flush():
    NET['got'] += [{'k': 'user', 'text': m['text'], 'ts': NOW, 'id': m['id']} for m in NET['held']]
    NET['held'] = []

def net_accept(sid, b):
    if b.get('key') not in NET['keys']:
        NET['keys'].add(b.get('key'))
        NET['held'].append({'id': f"m-{len(NET['keys'])}", 'key': b.get('key'), 'text': b.get('text') or 'ответ', 'failed': False, 'wait': True, 'tries': 4})
        if NET['mode'] == 'ok':
            net_flush()

PHOTO = '@⟦camera.jpg⟧(.context%2Fcamera.jpg)'

def net_drop(b):
    NET['keys'].add(b.get('of'))
    NET['held'] = [m for m in NET['held'] if not (m['id'] == b.get('id') or m['key'] == b.get('of'))]

def items_of(sid):
    if sid == PICS and NET['got']:
        return PIC_ITEMS + NET['got']
    if sid in (SHELF, BACKED):
        return SHELF_ITEMS + (BACK['said'] if sid == BACKED else [])
    return SIZE_ITEMS if sid == SIZES else THINK_ITEMS if sid == THINK else LINK_ITEMS if sid == LINKS else ASK_ITEMS if sid == ASK else TEXT_ITEMS if sid == TEXT else PIC_ITEMS if sid == PICS else GALLERY_ITEMS if sid == GALLERY else TABLE_ITEMS if sid == TABLES else CHATS.get(sid, CHATS[DONE])

def page(items, turns, before=None):
    hi = (before - 1) if before else len(items)
    users = [i for i in range(hi) if items[i]['k'] == 'user']
    start = users[-turns] if len(users) >= turns else 0
    return start, hi

PCS = {'on': False, 'linked': False, 'port': 0}
FAR_OLD = 'c0000000-0000-4000-8000-000000000001'
FAR_NEW = 'c0000000-0000-4000-8000-000000000002'

def computers():
    row = lambda i, label, kind, me, urls: {'id': i, 'label': label, 'kind': kind, 'self': me, 'urls': urls}
    return [row('mini-a', 'Mac mini Анна', 'claude', False, [f"http://127.0.0.1:{PCS['port']}"] if PCS['linked'] else []),
            row('air-o', 'MacBook Air Олег', 'conductor', True, [])]

SHELL = 'for i in $(seq 1 100); do echo $i; sleep 1; done'
FAR_FIRST = [(0.5, {'k': 'thinking', 'text': "I'm checking that `wc -l` counts newlines, which is fine, and I'll answer in one sentence."}),
             (2, {'k': 'tool', 'id': 'f1', 'name': 'Bash', 'label': 'Show the file and sum its numbers', 'detail': "cat sklad.txt; grep -oE '[0-9]+' sklad.txt | paste -sd+ - | bc"}),
             (3, {'k': 'result', 'id': 'f1', 'text': 'яблоки 3\nгруши 5\nсливы 7\n\n15', 'err': False}),
             (3, {'k': 'tool', 'id': 'f2', 'name': 'Read', 'label': 'icon.png', 'detail': 'img/icon.png'}),
             (3, {'k': 'result', 'id': 'f2', 'text': '', 'err': False, 'images': [f'/api/shot?sid={FAR_NEW}&pos=3&n=0']}),
             (4, {'k': 'text', 'text': 'Сумма чисел в файле — 15 (яблоки 3, груши 5, сливы 7), команда в терминале это подтвердила.'}),
             (4, {'k': 'end', 'err': False})]
FAR_LONG = [(0.5, {'k': 'tool', 'id': 'f3', 'name': 'Bash', 'label': 'Count to 100, one number per second', 'detail': SHELL})]

class Far(BaseHTTPRequestHandler):
    turns, log, off = [], [], False
    log_message = lambda *a: None

    def _json(self, obj):
        body = json.dumps(obj, ensure_ascii=False).encode()
        self.send_response(200)
        self.send_header('Content-Type', 'application/json; charset=utf-8')
        self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    @classmethod
    def items(cls):
        out = []
        for n, (at, text, steps, stopped) in enumerate(cls.turns):
            out.append({'k': 'user', 'text': text, 'ts': NOW, 'id': f'fu{n}'})
            out += [{**x, 'ts': NOW} for after, x in steps if (stopped or time.time()) - at >= after]
            if stopped:
                out += [{'k': 'result', 'id': 'f3', 'text': 'остановлено', 'err': True, 'ts': NOW}, {'k': 'end', 'err': True, 'ts': NOW}]
        return out

    @classmethod
    def busy(cls):
        return bool(cls.turns) and cls.items()[-1]['k'] != 'end'

    def do_GET(self):
        if Far.off:
            return self.connection.close()
        u = urlparse(self.path)
        Far.log.append('GET ' + self.path)
        if u.path == '/api/tabs':
            tabs = [{**tab(FAR_OLD, 'Счёт строк', 'app', 'far-1'), 'model': 'sonnet-5-5-1m', 'created_at': '2026-01-01T00:00:00.000Z'}]
            if Far.turns:
                tabs.insert(0, {**tab(FAR_NEW, 'Сумма в файле', 'app', 'far-2', 'working' if Far.busy() else 'idle', effort='low'),
                                'model': 'sonnet-5-5-1m', 'created_at': NOW, 'phone': {'running': Far.busy(), 'queued': 0}})
            return self._json({'tabs': tabs, 'ui': ''})
        if u.path == '/api/repos':
            return self._json({'repos': [{'id': 'far', 'name': 'app'}]})
        if u.path == '/api/models':
            return self._json({'models': [{'id': 'm1', 'agent': 'claude', 'model': 'sonnet-5-5-1m', 'thinkingLevel': 'low'}], 'efforts': {'sonnet-5-5-1m': ['low', 'medium', 'high']}, 'all': []})
        if u.path == '/api/new':
            return self._json({'ok': True, 'state': 'sent', 'id': FAR_NEW})
        if u.path == '/api/shot':
            body = picture(800, 500)
            self.send_response(200)
            self.send_header('Content-Type', 'image/png')
            self.send_header('Content-Length', str(len(body)))
            self.end_headers()
            return self.wfile.write(body)
        if u.path == '/api/archive':
            return self._json({'chats': [{**tab('c0000000-0000-4000-8000-000000000003', 'Прошлый счёт', 'app', 'far-0'), 'archived': True}], 'more': False})
        if u.path.endswith('/messages'):
            items = Far.items() if FAR_NEW in u.path else turn(1, 1)
            q = parse_qs(u.query)
            at = int(q['db'][0]) if 'db' in q else 0
            return self._json({'items': items[at:], 'first': {'db': 1, 'ts': NOW}, 'more': False, 'queue': [], 'cursor': {'db': len(items), 'ph': 0}})
        return self._json({'chats': [], 'more': False})

    def do_POST(self):
        body = self.rfile.read(int(self.headers.get('Content-Length') or 0)).decode(errors='replace')
        if Far.off:
            return self.connection.close()
        Far.log.append('POST ' + self.path + ' ' + body[:200])
        if self.path == '/api/new' or self.path.endswith('/send'):
            Far.turns.append([time.time(), json.loads(body).get('text', ''), FAR_LONG if Far.turns else FAR_FIRST, 0])
        if self.path.endswith('/stop') and Far.turns:
            Far.turns[-1][3] = time.time()
        return self._json({'ok': True, 'state': 'creating' if self.path == '/api/new' else 'sent', 'id': '', 'key': 'k'})

class H(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def _json(self, obj, code=200):
        body = json.dumps(obj, ensure_ascii=False).encode()
        self.send_response(code)
        self.send_header('Content-Type', 'application/json; charset=utf-8')
        self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        u = urlparse(self.path)
        q = {k: v[0] for k, v in parse_qs(u.query).items()}
        parts = [p for p in u.path.split('/') if p]
        if len(parts) == 2 and parts[0] == 'net':
            if parts[1] != 'got':
                NET['mode'] = parts[1]
                if parts[1] == 'ok':
                    net_flush()
            return self._json({'got': [m['text'] for m in NET['got']], 'held': [m['text'] for m in NET['held']]})
        if NET['mode'] == 'off':
            return self.connection.close()
        LOG.append('GET ' + self.path + ' build=' + (self.headers.get('X-App-Build') or ''))
        if parts == ['api', 'tabs']:
            return self._json({'tabs': TABS, 'ui': '', 'v': 'fixture', 'limits': LIMITS, **({'computers': computers()} if PCS['on'] else {}),
                               'app': {'build': APP['build'], 'url': 'http://127.0.0.1/none'}})
        if parts == ['api', 'models']:
            efforts = ['low', 'medium', 'high', 'xhigh', 'max', 'ultracode']
            return self._json({'models': [{'id': 'f1', 'agent': 'claude', 'model': 'opus-5-5-1m', 'thinkingLevel': 'high'},
                                          {'id': 'f2', 'agent': 'claude', 'model': 'fable-5-2', 'thinkingLevel': 'high'},
                                          {'id': 'f3', 'agent': 'claude', 'model': 'sonnet-5-5-1m', 'thinkingLevel': 'medium'}],
                               'efforts': {'opus-5-5-1m': efforts},
                               'all': [{'agent': 'claude', 'model': 'opus-5-5-1m', 'label': 'Opus 5.5', 'efforts': efforts, 'fast': True},
                                       {'agent': 'claude', 'model': 'fable-5-2', 'label': 'Fable 5.2', 'efforts': efforts, 'fast': True},
                                       {'agent': 'claude', 'model': 'sonnet-5-5-1m', 'label': 'Sonnet 5.5', 'efforts': efforts[:5], 'fast': False}]})
        if len(parts) == 2 and parts[0] == 'pcs':
            if parts[1] != 'log':
                PCS['on'], PCS['linked'], Far.off = True, parts[1] != 'new', parts[1] == 'off'
            return self._json({'log': Far.log})
        if parts == ['api', 'repos']:
            return self._json({'repos': [{'id': 'r-site', 'name': 'site'}, {'id': 'r-app', 'name': 'app'}]})
        if parts == ['api', 'new']:
            NEW['asked'] += 1
            if 3 <= NEW['asked'] <= 7:
                self.send_response(502)
                self.send_header('Content-Length', '0')
                self.end_headers()
                return None
            done = time.time() - NEW['at'] > 9
            return self._json({'ok': True, 'state': 'sent' if done else 'creating', 'id': LIVE if done else ''})
        if parts == ['api', 'workspaces']:
            return self._json({'workspaces': [{'id': t['workspace_id'], 'name': t['title'], 'branch': t['branch'],
                                               'repo': t['repo'], 'model': t['model'], 'effort': t['effort']} for t in TABS]})
        if parts == ['api', 'archive']:
            return self._json({'chats': [{**t, 'archived': True} for t in ([SHELF_TAB] if BACK['on'] else [OLD_TAB, SHELF_TAB])], 'more': False})
        if parts in (['look', 'light'], ['look', 'dark']):
            r = subprocess.run(['xcrun', 'simctl', 'ui', 'booted', 'appearance', parts[1]], capture_output=True, text=True)
            return self._json({'ok': r.returncode == 0, 'err': r.stderr[-200:]})
        if parts in (['voice', 'slow'], ['voice', 'fast'], ['voice', 'fail']):
            VOICE.update(slow=parts[1] == 'slow', fast=parts[1] == 'fast')
            return self._json({'ok': True})
        if len(parts) == 2 and parts[0] == 'push':
            t = next(x for x in TABS if x['id'] == parts[1])
            note = {'aps': {'alert': {'title': t['title'], 'body': 'Раздел 11 проверен, всё сходится. Заголовки стали короче, повторы убраны.'},
                            'sound': 'default', 'thread-id': t['id']}, 'sid': t['id'], 'ws': t['workspace_id']}

            def send():
                r = subprocess.run(['xcrun', 'simctl', 'push', 'booted', 'com.personal.ConductorPhone', '-'], input=json.dumps(note),
                                   capture_output=True, text=True)
                print('push', r.returncode, r.stdout[-200:], r.stderr[-300:], flush=True)
            threading.Thread(target=send, daemon=True).start()
            return self._json({'ok': True})
        if len(parts) == 2 and parts[0] == 'think':
            more = [think(f'Новая мысль по-русски номер {len(THINK_ITEMS) + i}: проверяю ещё одну часть и записываю, что нашёл.', True) for i in range(3)]
            THINK_ITEMS.extend(more if parts[1] == 'ru' else [{'k': 'text', 'text': 'Вторая задача готова.', 'ts': NOW}, {'k': 'end', 'ts': NOW}])
            if parts[1] == 'end':
                next(t for t in TABS if t['id'] == THINK)['status'] = 'idle'
            return self._json({'ok': True})
        if len(parts) == 2 and parts[0] == 'build':
            APP['build'] = int(parts[1])
            return self._json({'ok': True})
        if parts == ['api', 'shot'] and (q.get('pos') == '3' or q.get('pos') in PHOTOS):
            w = int(q.get('w') or 1600)
            body = framed(q['pos'], int(q.get('w') or 0) or None) if q['pos'] in PHOTOS else picture(w, w * 5 // 8)
            self.send_response(200)
            self.send_header('Content-Type', 'image/png')
            self.send_header('Content-Length', str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return None
        if parts == ['api', 'log']:
            return self._json({'log': LOG[-3000:]})
        if parts == ['api', 'raw']:
            name = q.get('path', '').split('/')[-1]
            body = picture(1200, 750) if name == 'photo.png' else framed(name[:-4]) if name[:-4] in PHOTOS else RAW[name]
            self.send_response(200)
            self.send_header('Content-Type', 'application/octet-stream')
            self.send_header('Content-Length', str(len(body)))
            self.end_headers()
            step = max(1, len(body) // 20)
            for i in range(0, len(body), step):
                self.wfile.write(body[i:i + step])
                time.sleep(0.8 if name == 'contract.docx' else 0)
            return None
        if parts == ['api', 'file']:
            path = q.get('path', '')
            name = path.split('/')[-1]
            if name == 'later.pdf':
                LATER['n'] += 1
            if name == 'photo.png' or name[:-4] in PHOTOS:
                return self._json({'image': path})
            if name in RAW and not (name == 'later.pdf' and LATER['n'] % 2):
                return self._json({'raw': True, 'path': path, 'name': name, 'dir': 'files'})
            for k, v in FILES.items():
                if path.endswith(k) or k.endswith(path):
                    return self._json({'path': k, 'name': k.split('/')[-1], 'dir': os.path.dirname(k), 'text': v, 'md': True})
            if path.endswith('.txt'):
                return self._json({'path': path, 'name': path.split('/')[-1], 'dir': os.path.dirname(path), 'text': 'код: 123456\n'})
            return self._json({'error': 'файла нет ни в папке чата, ни в master'}, 404)
        if len(parts) == 4 and parts[1] == 'tabs' and parts[3] == 'messages':
            items = items_of(parts[2])
            held = {'queue': NET['held']} if parts[2] == PICS else {} if parts[2] != OLD else {'queue': [{'id': 'q1', 'text': 'Продолжи с того же места', 'failed': False}],
                                               **({'paused': True} if BACK['on'] else {'archived': 'chat', 'can_restore': True})}
            if parts[2] == SHELF:
                held = {'archived': 'place', 'can_restore': True, **({'moved': BACKED} if BACK['place'] > 1 else {}), 'queue': [{'id': 'q2', 'text': 'Продолжи с того же места', 'failed': False}]}
            turns = int(q.get('turns') or 0) or len(items)
            if 'db' in q:
                db = int(q['db'])
                return self._json({'items': items[db:], 'queue': [], 'cursor': {'db': len(items), 'ph': 0}, 'more': False, **held})
            before = int(q['before']) if 'before' in q else None
            start, hi = page(items, turns, before)
            out = {'items': items[start:hi], 'first': {'db': start + 1, 'ts': items[start]['ts'] if items else ''},
                   'more': start > 0}
            if before is None:
                out.update({'queue': [], 'cursor': {'db': len(items), 'ph': 0}, **held})
            return self._json(out)
        return self._json({'error': 'not found'}, 404)

    def do_POST(self):
        n = int(self.headers.get('Content-Length') or 0)
        body = self.rfile.read(n).decode(errors='replace')
        if NET['mode'] == 'off':
            return self.connection.close()
        if self.path.startswith('/api/attach'):
            LOG.append('POST /api/attach')
            return self._json({'name': 'camera.jpg', 'mention': PHOTO})
        if self.path == '/api/transcribe':
            n = sum(x.startswith('POST /api/transcribe') for x in LOG)
            LOG.append('POST /api/transcribe')
            if VOICE['slow'] or VOICE.get('fast'):
                time.sleep(9 if VOICE['slow'] else 0)
                return self._json({'text': 'Проверка голоса'})
            return self._json({'error': 'расшифровка не вышла'}, 500) if n == 0 else self._json({'text': 'Проверка голоса'})
        LOG.append('POST ' + self.path + ' ' + body[:300])
        parts = [p for p in self.path.split('/') if p]
        if len(parts) == 4 and parts[2] == PICS and parts[3] == 'send':
            if NET['mode'] == 'fail':
                return self._json({'ok': False, 'error': 'Remote control: HTTP 500'}, 502)
            net_accept(PICS, json.loads(body))
        if parts == ['api', 'outbox']:
            for it in json.loads(body)['items']:
                if it['path'] == '/api/unsend':
                    net_drop(it['body'])
                    continue
                text = [it['typed'], 'Проверка голоса' if it.get('voice') else ''] + [p.get('mention') or PHOTO for p in it.get('up') or []] if 'typed' in it else [it['body'].get('text') or '']
                net_accept(PICS, {**it['body'], 'text': ' '.join(x for x in text if x)})
        if parts == ['api', 'unsend']:
            net_drop(json.loads(body))
        if len(parts) == 4 and parts[1] == 'tabs' and parts[3] in ('notify', 'title'):
            for t in TABS:
                if t['id'] == parts[2]:
                    v = json.loads(body)
                    t.update({'notify': v['on']} if parts[3] == 'notify' else {'title': v['title']})
        if len(parts) == 4 and parts[3] == 'unarchive' and parts[2] == SHELF:
            time.sleep(2)
            BACK['place'] += 1
            if BACK['place'] == 1:
                return self._json({'ok': False, 'error': 'Кондуктор не успел создать рабочее место'}, 502)
            if BACK['place'] == 2:
                TABS.append(BACK_TAB)
            return self._json({'ok': True, 'id': BACKED, 'draft': 'Продолжи с того же места'})
        if len(parts) == 4 and parts[3] == 'unarchive':
            time.sleep(2)
            if not json.loads(body).get('new'):
                return self._json({'ok': False, 'ask': 'Ветки feature/old больше нет: её удалили или переименовали.'})
            BACK['on'] = True
            TABS.append(OLD_TAB)
        if len(parts) == 4 and parts[2] == BACKED and parts[3] == 'send':
            BACK['said'] += [{'k': 'user', 'text': json.loads(body)['text'], 'ts': NOW, 'id': 'u-back'},
                             {'k': 'text', 'text': 'Помню раздел 1, продолжаю.', 'ts': NOW}, {'k': 'end', 'ts': NOW}]
        if self.path == '/api/new':
            NEW.update(at=time.time(), asked=0)
            return self._json({'ok': True, 'state': 'creating', 'id': '', 'key': 'k'})
        return self._json({'ok': True})

if __name__ == '__main__':
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 8790
    PCS['port'] = port + 1
    threading.Thread(target=ThreadingHTTPServer(('127.0.0.1', port + 1), Far).serve_forever, daemon=True).start()
    ThreadingHTTPServer(('127.0.0.1', port), H).serve_forever()
