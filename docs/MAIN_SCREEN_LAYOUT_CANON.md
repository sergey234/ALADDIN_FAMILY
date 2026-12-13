# Main (Aladdin Start) — layout canon

**Дата фиксации:** 2026-12-13 · **сборка, с которой канон в коде:** 52  
**Эталон картинки (широкий симулятор, «как должно быть по воздуху»):**  
`assets/simulator_screenshot_560FE690-A054-4EC5-80BC-AABA5DB6A244-250afc24-3f17-4b39-9526-8d1e75c07fb9.jpg`  
На SE поля должны **читаться так же**, не «в край рамки».

Связанный релизный канон: `docs/RELEASE_BUILD_PROMPT.md`.  
Static verify: `scripts/verify_main_orbit_plan_static.py`.

---

## Не ломать (после сборок 45–50)

Не повторять качели:

| Что пробовали | Почему нельзя |
|---|---|
| `≤390 → Spacing.m (16)` | На SE + тень = визуальный ноль |
| Только поднять padding 20/24/28 при орбите `fallback 390` | Орбита раздувает `ScrollView`, padding уезжает за край |
| Убрать `.frame(width:)` у орбиты | Padding живой, карусель уезжает **вправо** |
| Вернуть `frame(width:)` + self-measure | Снова вид 48/50: центр ок, поля как в край |

---

## Канон сейчас

| Правило | Значение |
|---|---|
| Ширина орбиты | Считает **Main**: `экран − 2×gutter` → `mainOrbitLayoutWidth` → параметр `MainOrbitBlock.layoutWidth` |
| Орбита **не** меряет себя | Нет `GeometryReader` на ширину, нет `MainOrbitWidthKey` |
| Запрещён fallback | **390** (раздувает SE) |
| Кадр орбиты | `.frame(width: widthForLayout, height:)` где `widthForLayout = max(280, layoutWidth)` — чтобы `.position(cx)` совпал с кадром |
| Оптический масштаб дверей | `orbitOpticalScale = **1.22**` (metrics от `layoutWidth × 1.22`, кадр без изменения; подписи масштабируются с `doorSize`) |
| Контент L+R (Start, «Семья», орбита) | `max(Spacing.screenPadding, **32**)` |
| Шапка L+R (лого / профиль) | `max(Spacing.screenPadding + 8, **36**)` |

Код:

- `Screens/01_MainScreen.swift` — `mainHomeContentHorizontalPadding`, `mainHeaderHorizontalPadding`, `mainOrbitLayoutWidth`
- `Shared/Components/MainOrbitBlock.swift` — `layoutWidth`

На SE 375 pt: 32 pt ≈ 8.5% с каждой стороны (24 pt ≈ 6% на фото выглядел как край).

---

## Проверка

```bash
python3 scripts/verify_main_orbit_plan_static.py
```

Ожидаемо: header ≥36, content ≥32, `layoutWidth` с Main, нет fallback 390.
