# Короткие тексты UX — согласованный канон (2026-11-28)

Общий план по согласованным фразам: карта / проверка на обман / онбординг / ребёнок / trial / авария / SOS / места.  
Круги друзей — только вид в `docs/business/PLAN_QUIET_SPEED_PHONE_2026-11-26.md` §4, в код не кладём.

**Канон:** только слова из таблиц ниже. **Длинное тире `—` не ставим** (короткий `-` или без тире). Сырых ключей на экране нет.  
Сборка / симулятор — только после «GO на сборку». Push — только после «GO на push».

---

## Не меняем

| Что | Текст |
|---|---|
| Полоска start | «Добавить в семью» как есть |
| Soft paywall карты `map_soft_paywall_body` | **Карта семьи уже с вами. Семейный тариф можно подключить позже.** |
| Soft paywall title | как сейчас («Одна подписка на всю семью») |
| Двери create/join, карточка «Куда ведёт ссылка или QR» | уже сделаны ранее |
| Trial `features_1/2/3/5` | не трогаем, только `features_4` |

Убрано из паузы ребёнка: «Сработает даже если ALADDIN закрыт».

---

## Доступ «Проверка на обман» (код = текст)

`AntifakeAccessPolicy` / `canUseAntifake`: **пробный 14 дней или любой платный** (Личный / Семейный / Премиум). Бесплатный — закрыт.

---

## Канон ключей (RU / EN)

### Карта

| Ключ | Где | RU | EN |
|---|---|---|---|
| `map_hub_events_next_body` | чип События | События скоро. В процессе. | Events soon. In progress. |
| `map_soon_pet_body` | чип Питомцы | Питомцы скоро на карте. В процессе. | Pets on the map soon. In progress. |
| `where_phone_pets_hero_body` | герой питомцев | Питомцы скоро на карте. В процессе. | Pets on the map soon. In progress. |
| `map_soon_tile_body` | Вещи / Метки | Вещи скоро на карте. | Items on the map soon. |
| `map_soft_paywall_body` | soft paywall | *(оставляем)* Карта семьи уже с вами. Семейный тариф можно подключить позже. | The family map is already with you. You can add the Family plan later. |

### Проверка на обман

| Ключ | RU | EN |
|---|---|---|
| `antifake_trust_banner` | Это оценка вероятности ИИ-системы, не 100% гарантия. | This is the AI system’s probability estimate, not a 100% guarantee. |
| `antifake_premium_required_title` | Нужен тариф | A plan is needed |
| `antifake_premium_required_body` | На платном тарифе | On a paid plan |
| `antifake_premium_gate_honest_body` | Живая проверка - в пробном на 14 дней или на любом платном тарифе. | Live check - on the 14-day trial or any paid plan. |
| `antifake_premium_gate_no_demo` | Показываем только живую проверку. | We only show a live check. |
| `antifake_premium_locked_tabs_title` | Пока закрыто. Откроется на платном тарифе: | Closed for now. Opens on a paid plan: |
| `antifake_premium_locked_tab_hint` | На платном тарифе | On a paid plan |

### Онбординг

| Ключ | RU | EN |
|---|---|---|
| `onboarding_recover` | У меня уже есть семья | I already have a family |
| `onboarding_data_collection_info` | Правовая информация | Legal information |

### Ребёнок / ПК / экранное время

| Ключ | Где | RU | EN |
|---|---|---|---|
| `pay_pains_child_pause_hint` | дверь Ребёнок → пауза | На телефоне ребёнка закроются приложения и сайты. | Apps and sites will lock on the child’s phone. |
| `pay_pains_child_sites_subtitle` | карточка Сайты | Что ребёнку можно открывать | What the child may open |
| `pay_pains_child_reward_subtitle` | Награда | Начислить или забрать | Add or take away |
| `pay_pains_child_minutes_subtitle` | Минуты | Сколько был в телефоне | Time on the phone |
| `pay_pains_child_screen_subtitle` | Экран ребёнка | Детский режим на его телефоне | Child mode on their phone |
| `parental_custom_sites_subtitle` | Свои сайты | Добавьте сайт - в Safari у ребёнка он не откроется. | Add a site - it will not open in the child’s Safari. |
| `parental_filter_system_gated` | системный фильтр | Фильтр во всех приложениях скоро. | Filter for all apps soon. |
| `screen_time_device_needs_auth` | Устройства | Экранное время: на телефоне ребёнка откройте ALADDIN → разрешите Экранное время. | Screen Time: on the child’s phone open ALADDIN → allow Screen Time. |
| `screen_time_stats_stale` | Устройства / минуты | Данные старше 6 часов. Откройте ALADDIN на телефоне ребёнка. | Data is older than 6 hours. Open ALADDIN on the child’s phone. |

### Тарифы / авария / SOS / места

| Ключ | RU | EN |
|---|---|---|
| `tariffs_trial_features_4` | Карта семьи, проверка на обман и ребёнок | Family map, scam check, and child tools |
| `crash_detection_crash_detected` | Похоже на аварию | This looks like a crash |
| `crash_alert_false_positive_warning` | Если всё хорошо - нажмите «Всё в порядке». | If you are fine, tap “I’m OK”. |
| `sos_hold_hint` | Удержите ~3 сек. Напишем семье. | Hold ~3 sec. We’ll message the family. |
| `geofence_always_body` | Семья видит «пришёл / ушёл» и свежую точку, даже когда ALADDIN закрыт. В тихой зоне точку не шлём. Место только для вашей семьи. | Family sees arrived/left and a fresh point even when ALADDIN is closed. In a quiet zone we don’t send the point. Place is only for your family. |

---

## Файлы реализации

1. `Resources/Localization/ru.lproj/Localizable.strings`
2. `Resources/Localization/en.lproj/Localizable.strings`
3. Точечно `Core/Localization/LocalizationManager.swift` (без полной перезаписи)
4. Fallback онбординга: `Screens/14_OnboardingScreen.swift`

Verify: `plutil -lint` на оба `.strings` · `./scripts/verify_localization_manager_integrity.sh`

---

## Связка с другими планами

| План | Роль |
|---|---|
| `docs/business/PLAN_QUIET_SPEED_PHONE_2026-11-26.md` | тихая зона / скорость / телефон; §4 круги друзей — только вид |
| `docs/FAMILY_JOIN_NAME_HYBRID_PLAN_2026-11-21.md` | имя при join |
| Этот файл | короткие UX-фразы (канон слов) |
