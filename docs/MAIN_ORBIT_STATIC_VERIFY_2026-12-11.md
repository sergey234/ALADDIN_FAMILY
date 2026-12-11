# Main Orbit — static verify (2026-12-11)

Сборка не запускалась. Проверки по коду/строкам.

## Локализация

| Ключ | RU | EN | Файл |
|------|----|----|------|
| main_orbit_door_safety | Безопасность | Safety | strings |
| main_tariffs | Тарифы | Plans | strings |
| main_analytics | Аналитика | Analytics | strings |
| main_settings | Настройки | Settings | strings |
| main_home_chat_segment_family | Семейный чат | Family chat | strings (+ LocManager) |
| main_home_chat_segment_ai | AI чат | AI chat | strings (+ LocManager) |
| main_senior_companion_title | AI Друзья | AI Friends | strings (+ LocManager) |
| main_orbit_hub_slots_fmt | Семья · %d из %d | Family · %d of %d | strings |
| main_orbit_start_cta_title | Aladdin start! | Aladdin start! | strings |
| main_orbit_start_cta_subtitle | Удобный режим · три двери | Convenient mode · three doors | strings |
| hints main_orbit_door_*_hint | да | да | strings |

UI вызывает только `localizationManager.localized(...)`.

## Хаптики

| Элемент | Haptic | Файл |
|---------|--------|------|
| OrbitGlassDoor tap | light / soft | OrbitGlassDoor.swift |
| Hub tap | light / soft | MainOrbitBlock.swift |
| Start CTA | light / soft | MainOrbitBlock.swift |
| Управлять / Добавить / badge | light / soft | 01_MainScreen.swift |
| DragGesture орбиты | **нет** | MainOrbitBlock.swift |

## Стиль

- Двери: ultraThinMaterial + white 0.10 + rim white **0.40** / 1.5; внутри — scene assets (не glyph), CapCut first
- Pulse: `decorativePulse` на дверях + хаб (scale ~1.055); off Reduce Motion / Low Power / drag
- Кольцо / хаб stroke: secondaryGold 0.28 / 1.5
- Start CTA: glass capsule + gold stroke 0.45 / 1.5
- Карточка семьи: TariffAccentPalette fill + white veil 0.06 + gold stroke **0.78 / 2**, CornerRadius.large
- Launch haptic: `HomeEntryHaptic` — ALADDINApp + SimpleHome + Main; reset на background

## Поля карточки семьи (сохранены)

ID · слоты N из M · FamilyStatusBadge · main_family_info (участники/устройства) · message защиты · угрозы · тариф · trial/over-capacity/expiration · VoiceSafety · Управлять · Добавить

## Навигация дверей Main

| Дверь | Navigate |
|-------|----------|
| Безопасность | `.networkProtection` |
| Тарифы | `.tariffs` |
| Аналитика | `.analytics` |
| Настройки | `.settings` |
| Семейный чат | `.familyChat` |
| AI чат | `.aiAssistant` |
| AI Друзья | Companion `returnTo: .main` |
| Хаб / Управлять | `.family` |
| Добавить | `openFamilyConnect(.full)` |
| Aladdin start | `navigateToSimpleHome()` |

(Отличие от Start: на Start двери Check/Child/Where — другие продуктовые двери; паттерн тап→haptic→navigate тот же.)
