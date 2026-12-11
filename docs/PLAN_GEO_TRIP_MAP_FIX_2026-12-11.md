# Геозона · Trip push · Карта 3D — план/факт (2026-12-11)

**Статус:** код D+T+M внесён · Device QA — владелец после сборки  
**Сборка:** только по GO владельца

## До → После (код)

| ID | Было | Стало |
|----|------|-------|
| G1 | hysteresis 90 с только opposite | **240 с** + **same-direction dedupe** |
| G2 | commit сразу на didEnter/Exit | **dwell confirm 75 с** + проверка still in/out |
| G3 | local banner 10 мин/направление | без изменений (уже ок) |
| G4 | «Геозона» / soft «Моё место»; min radius 50 | generic «Геозона» → soft/адрес; **min 80 м** |
| G5 | Slider белый blob на тёмном | chevron scrub вместо Slider |
| T1 | dwell in-transit **300 с** | **180 с** (~3 мин) |
| T2 | stale 10 мин + только на GPS note | stale **210 с** + `closeStaleTripsOnWake` + finalize on place arrival |
| T3 | разрозненные TRIP_AUTO логи | `TRIP_TIMING stop_at → finalize_at → push_at` |
| T4 | fallback title «Вы» | fallback **«Поездка»** + больше name keys |
| M1–M3 | rotate/pitch off, compass off | **rotate + pitch + compass on** |

## Device QA (владелец)

### D — геозона
1. Час дома у границы → не чаще 1–2 осмысленных событий.  
2. В ленте имя «Дом» / адрес / «Моё место», не «Геозона».  
3. Нет белого blob в журнале.  
4. Пуш места не чаще ~10 мин на то же направление.

### T — поездка
1. Поездка домой: от остановки → пуш ≈ **3–4 мин** (не 20–60).  
2. Title = имя профиля или «Поездка», **не** «Вам и Вы».  
3. В Console: строки `TRIP_TIMING`.

### M — карта
1. Два пальца: поворот.  
2. Два пальца вверх/вниз: 3D наклон.  
3. Компас виден; pinch zoom как раньше.

### A — Main Orbit (ранее)
Сцены / pulse / rim / haptic — отдельно после вашей сборки.

## Файлы

- `Core/Family/GeofenceEventStore.swift`
- `Core/Family/FamilyMapAutoTripTracker.swift`
- `Core/Family/FamilyDrivingTripLedger.swift`
- `Core/Family/GeofenceFamilyBridge.swift` (cooldown уже был)
- `Core/Managers/LocationManager.swift`
- `Screens/FamilySafetyRemainderHub.swift`
- `Screens/WhereIsPhoneScreen.swift`
- `Screens/02_FamilyScreen.swift`
- `ALADDINApp.swift`
- `Resources/Localization/{ru,en}.lproj/Localizable.strings`
