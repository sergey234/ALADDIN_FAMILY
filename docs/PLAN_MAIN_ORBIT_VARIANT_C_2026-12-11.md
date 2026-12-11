# Main Orbit Variant C — SSOT (2026-12-11)

**Рабочий план Cursor:** `.cursor/plans/main_orbit_variant_c_57272bc2.plan.md`  
**Экран:** `Screens/01_MainScreen.swift`  
**Эталон:** `Screens/SimpleHomeScreen.swift` + `docs/UX_ONBOARDING_HYBRID_PLAN_2026-11-23.md` §2

## Цель

Полный Main в языке Aladdin start: золотое кольцо, матовые стеклянные двери, DragGesture крутит двери; центр — hero-хаб семьи; под орбитой — широкая «Aladdin start!» и **полная** цветная карточка семьи (все поля).

## Порядок блоков

1. Шапка ALADDIN  
2. Орбита (hero-хаб + до 7 дверей, drag)  
3. Широкая кнопка Aladdin start!  
4. Полная карточка семьи (ID, слоты, статус, участники, устройства, защита, угрозы, тариф, Управлять, Добавить)  
5. Табы как сейчас  

Сегмент «Семейный чат / AI чат» с Main убран → две двери на кольце.

## Двери

| Подпись | Navigate |
|---------|----------|
| Безопасность | `.networkProtection` |
| Тарифы | `.tariffs` |
| Аналитика | `.analytics` |
| Настройки | `.settings` |
| Семейный чат | `.familyChat` (gate) |
| AI чат | `.aiAssistant` (gate) |
| AI Друзья | Companion (gate) |

## Стекло (как Start)

- Material `.ultraThinMaterial` + white veil 0.10 + rim white 0.28 / 1.5  
- Кольцо: `secondaryGold` `#F59E0B` @ 0.28 / 1.5  
- Карточка семьи: тарифный цвет (`TariffAccentPalette`) + gold/glass rim, `CornerRadius.large` (16)

## Критично к приёмке

- Ни одно поле карточки семьи не теряется.  
- Единый стеклянно-золотой язык со Start.  
- Сборка только по «GO на сборку» владельца.

## GATES (кратко)

G1 Орбита + drag без ломания ScrollView  
G2 7 дверей (или меньше при gates) с правильными navigate  
G3 Хаб «Семья · N из M» → `.family`  
G4 Полная карточка под орбитой со всеми полями + Управлять/Добавить  
G5 Start CTA → SimpleHome  
G6 Loc RU/EN без сырых ключей; haptic light/soft  
G7 Reduce Motion / a11y XL fallback  

Evidence: код + static grep; device/sim — после GO сборки.

## Evidence исполнения (2026-12-11)

- Docs SSOT: this file + Cursor plan.
- Code: `Shared/Components/OrbitGlassDoor.swift`, `Shared/Components/MainOrbitBlock.swift`, `Screens/01_MainScreen.swift` (orbit + Start CTA + family card preserved; chat segment removed; LazyVGrid removed).
- Loc: `Resources/Localization/{ru,en}.lproj/Localizable.strings` — `main_orbit_*` keys.
- Static: brace balance 0; `MainOrbitBlock` wired; no LazyVGrid in homeContent.
- Build: **not run** — owner assembles.

---

## P0 visual + haptic (2026-12-11 вечер) — код

Цель: Main двери **как Start** по наполнению; pulse «живой»; вибрация при каждом открытии приложения.

| # | Задача | Файл | Как |
|---|--------|------|-----|
| V1 | 7 дверей = круговые **сцены**, не glyph | `01_MainScreen.swift` `mainOrbitDoorArt(capCut:scenes:glyph:)` | CapCut → scenes[] → glyph |
| V2 | Маппинг сцен | тот же | Safety=`SimpleHome_Door_Check`/`R03`; Tariffs=`H16_GoldLock`; Analytics=`H14_CalendarPencil`; Settings=`R05`/`OnboardingCircle_CheckShield`; Chat=`CheckFamily`/`H25_HugStand`; AI chat=`CheckScam`; AI Friends=`H25_HugKneel`/`Door_Where`/`Door_Child` |
| V3 | Rim двери white **0.40** | `OrbitGlassDoor.swift` | было 0.28 |
| V4 | Gold rim карточки семьи **0.78 / 2pt** | `01_MainScreen.swift` family card | было 0.45 / 1.5 — на trial не читался |
| V5 | Pulse дверей (как Start) | уже `decorativePulse` на `OrbitGlassDoor` | scale 1.055, off при drag / Reduce Motion / Low Power / heat |
| V6 | Pulse хаба (лёгкий breath) | `MainOrbitBlock` hub | **не** карусель картинок — только scale |
| V7 | Launch haptic всегда | `HomeEntryHaptic` в `HapticFeedback.swift` + `ALADDINApp` scenePhase + SimpleHome + Main | reset на background; play на active (async next runloop) |

### Pulse — ответ «будут ли двигаться?»

**Да.** Те же `decorativePulse`, что на Start (лёгкое увеличение/сжатие ~5.5%). На Main уже было в коде; со сценами вместо glyph дыхание станет заметным. Выключается: Reduce Motion, Low Power, серьёзный thermal, drag орбиты, сцена не active.

### Launch haptic — почему молчал / как 100%

- Раньше buzz **только** на `SimpleHomeScreen`; полный Main — без entry haptic.
- Armed мог сбрасываться только локально; cold-start race до `.active`.
- Сейчас SSOT `HomeEntryHaptic`: App + оба home; reset на background; play на active с `DispatchQueue.main.async`.

### P1 (дизайн, не код сейчас)

`MainOrbit_Door_*` ×7 + `MainOrbit_Hub_FamilyShield` по `docs/MAIN_ORBIT_DESIGN_SPEC_2026-12-11.md`.

### Device QA после вашей сборки

1. Main: 7 дверей = цветные сцены, glass rim виден, лёгкий pulse.  
2. Карточка семьи: золотой ободок на trial.  
3. Kill app → open → вибрация; background → foreground → вибрация снова.  
4. Start: три двери по-прежнему pulse + entry haptic.  
5. Reduce Motion: pulse off, haptic soft.
