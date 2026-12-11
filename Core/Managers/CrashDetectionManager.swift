import Foundation
import CoreMotion
import CoreLocation
import Combine
import UIKit

/// Абстракция для `NetworkProtectionViewModel` (вариант B: сначала локальный мониторинг, затем сервер).
@MainActor
protocol CrashDetectionControlling: AnyObject {
    func startMonitoring() async throws
    func stopMonitoring() async throws
    var isCrashDetectionSupportedOnCurrentDevice: Bool { get }
    var crashDetectionUnsupportedReason: String? { get }
}

/**
 * 🚨 CrashDetectionManager
 * Управление обнаружением аварий через акселерометр и гироскоп
 * Интеграция с CoreMotion для мониторинга G-силы
 * Автоматический вызов экстренных служб при обнаружении краша
 */

// MARK: - Crash Severity

enum CrashSeverity: String, Codable {
    case low = "low"
    case medium = "medium"
    case high = "high"
    case critical = "critical"
}

// MARK: - Crash Detection Sensitivity

enum CrashDetectionSensitivity: String, Codable, CaseIterable {
    case low = "low"       // G > 4.0, менее чувствительный
    case medium = "medium" // G > 3.0, стандартный
    case high = "high"     // G > 2.0, более чувствительный

    var gForceThreshold: Double {
        switch self {
        case .low: return 4.0
        case .medium: return 3.0
        case .high: return 2.0
        }
    }

    var displayName: String {
        switch self {
        case .low: return "Низкая (G > 4.0)"
        case .medium: return "Средняя (G > 3.0)"
        case .high: return "Высокая (G > 2.0)"
        }
    }
}

// MARK: - Crash Detection Manager

@MainActor
class CrashDetectionManager: NSObject, ObservableObject {
    
    // MARK: - Singleton
    
    static let shared = CrashDetectionManager()
    
    // MARK: - Published Properties
    
    @Published var isMonitoring: Bool = false
    @Published var crashDetected: Bool = false
    @Published var countdownSeconds: Int = 180
    @Published var lastGForce: Double = 0.0
    @Published var lastError: Error?
    
    // Данные последнего обнаруженного краша
    var lastDetectedGForce: Double? = nil
    var lastDetectedSpeed: Double? = nil
    
    // MARK: - Private Properties
    
    private let motionManager = CMMotionManager()
    private let locationManager = LocationManager.shared
    private let apiService = APIService.shared
    private var countdownTimer: Timer?
    private var monitoringTask: Task<Void, Never>?
    private var sendCounter: Int = 0 // Счетчик для оптимизации отправки данных
    
    // Конфигурация
    private static let sensitivityDefaultsKey = "aladdin_crash_detection_sensitivity_v1"
    private static let lastAutoFamilyAlertKey = "crash_auto_family_last_at_v1"
    private static let autoFamilyCooldownSeconds: TimeInterval = 30 * 60
    static let crashDetectedNotification = Notification.Name("aladdin.crash.detected")
    private var sensitivity: CrashDetectionSensitivity = {
        if let raw = UserDefaults.standard.string(forKey: CrashDetectionManager.sensitivityDefaultsKey),
           let parsed = CrashDetectionSensitivity(rawValue: raw) {
            return parsed
        }
        return .medium
    }()
    /// ~3 min silence window (Life360-style ~5 min) before auto family alert — not 112.
    private let countdownDuration: Int = 180
    private let updateInterval: TimeInterval = 0.1 // Интервал обновления (100ms)
    private let dataSendInterval: Int = 50 // Отправка данных каждые 5 секунд (50 * 0.1 сек) - оптимизация производительности
    private let speedThreshold: Double = 50.0 // Минимальная скорость для активации мониторинга (km/h)
    /// Sensor stays off until the car has already travelled this far above 50 km/h.
    private let armDistanceMeters: Double = 800
    private var armedMeters: Double = 0
    private var slowSince: Date?
    private var lastArmFix: CLLocation?
    private var isSpeedMonitoringActive = false
    private var speedMonitoringTask: Task<Void, Never>?
    
    // MARK: - Device capability flags
    
    var isCrashDetectionSupportedOnCurrentDevice: Bool {
        CMMotionManager().isAccelerometerAvailable
    }
    
    var crashDetectionUnsupportedReason: String? {
        guard !isCrashDetectionSupportedOnCurrentDevice else { return nil }
        return "Crash Detection недоступен на этом устройстве: отсутствует акселерометр."
    }

    // Конфигурация геозоны и обнаружения
    private let geofenceRadius: Double = 1000.0 // Радиус геозоны в метрах
    private var currentGForceThreshold: Double {
        return sensitivity.gForceThreshold
    }
    
    // MARK: - Diagnostics (synthetic crash pipeline)

    /// Синтетический сценарий: цепочка как при ДТП, без показаний реального акселерометра (только отладка / DEBUG-UI).
    private func runSyntheticCrashScenario(gForce: Double) async {
        guard !crashDetected else { return }

        print("🚨 CrashDetectionManager: SYNTHETIC crash scenario G-сила: \(String(format: "%.2f", gForce))")

        crashDetected = true

        // Получить текущее местоположение
        guard let location = try? await locationManager.getCurrentLocation() else {
            print("❌ CrashDetectionManager: Synthetic scenario — нет местоположения")
            return
        }

        // Определить серьезность (для теста - high)
        let severity = CrashSeverity.high

        // Отправить алерт на сервер
        do {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                // ✅ BUILD 115: Защита от двойного вызова continuation.resume()
                var hasResumed = false
                
                apiService.sendCrashAlert(
                    latitude: location.coordinate.latitude,
                    longitude: location.coordinate.longitude,
                    severity: severity.rawValue
                ) { result in
                    guard !hasResumed else {
                        print("⚠️ CRITICAL: Attempted to resume crash alert continuation twice!")
                        return
                    }
                    hasResumed = true
                    
                    switch result {
                    case .success:
                        continuation.resume()
                    case .failure(let error):
                        continuation.resume(throwing: error)
                    }
                }
            }
            print("✅ CrashDetectionManager: Synthetic scenario — алерт отправлен")
        } catch {
            print("❌ CrashDetectionManager: Synthetic scenario — ошибка алерта: \(error.localizedDescription)")
        }

        // Запустить обратный отсчет
        startCountdown()
    }

    // MARK: - Initialization
    
    nonisolated override init() {
        super.init()
        Task { @MainActor in
            self.setupMotionManager()
        }
    }
    
    private func setupMotionManager() {
        motionManager.accelerometerUpdateInterval = updateInterval
        motionManager.gyroUpdateInterval = updateInterval
        print("🚨 CrashDetectionManager: Инициализирован")
    }
    
    // MARK: - Public Methods

    // MARK: - Settings Management

    /// Установить чувствительность обнаружения аварий (persist local — Q2 / QA-07).
    /// Local UserDefaults is SSOT. Cloud/config must never call this with a remote value
    /// unless the user explicitly re-selected it (no silent server overwrite).
    func setSensitivity(_ sensitivity: CrashDetectionSensitivity) {
        self.sensitivity = sensitivity
        UserDefaults.standard.set(sensitivity.rawValue, forKey: Self.sensitivityDefaultsKey)
        // Flush early: device QA saw Signal 9 / XPC kills mid-sheet; in-memory alone is not enough.
        UserDefaults.standard.synchronize()
        print("🚨 CrashDetectionManager: Чувствительность установлена на \(sensitivity.rawValue) (G > \(sensitivity.gForceThreshold)) key=\(Self.sensitivityDefaultsKey)")
    }

    /// Apply remote/config sensitivity only if local key is still empty (first install).
    /// If user already chose Low/Med/High locally — keep local (Q2: server must not wipe).
    @discardableResult
    func mergeRemoteSensitivityIfNoLocal(_ remote: CrashDetectionSensitivity) -> Bool {
        if UserDefaults.standard.string(forKey: Self.sensitivityDefaultsKey) != nil {
            print("🚨 CrashDetectionManager: skip remote sensitivity=\(remote.rawValue) — local SSOT wins")
            return false
        }
        setSensitivity(remote)
        return true
    }

    /// Получить текущую чувствительность (UserDefaults SSOT — переживает kill/relaunch).
    func getSensitivity() -> CrashDetectionSensitivity {
        if let raw = UserDefaults.standard.string(forKey: Self.sensitivityDefaultsKey),
           let parsed = CrashDetectionSensitivity(rawValue: raw) {
            if sensitivity != parsed {
                sensitivity = parsed
                print("🚨 CrashDetectionManager: sensitivity reloaded from UD → \(parsed.rawValue)")
            }
            return parsed
        }
        return sensitivity
    }

    /// Получить порог G-силы для текущей чувствительности
    func getCurrentGForceThreshold() -> Double {
        return sensitivity.gForceThreshold
    }

    // MARK: - Battery Optimization Methods

    /// Low Power Mode or charge under 10% keeps the sensor quiet.
    private func crashArmingBlocked() -> Bool {
        if ProcessInfo.processInfo.isLowPowerModeEnabled { return true }
        UIDevice.current.isBatteryMonitoringEnabled = true
        let level = UIDevice.current.batteryLevel
        if level >= 0, level < 0.10 { return true }
        return false
    }

    /// Запустить мониторинг скорости для оптимизации батареи
    private func startSpeedMonitoring() {
        guard !isSpeedMonitoringActive else { return }

        isSpeedMonitoringActive = true
        print("🔋 CrashDetectionManager: Запущен мониторинг скорости (>50km/h)")

        speedMonitoringTask = Task {
            await self.performSpeedMonitoring()
        }
    }

    private func performSpeedMonitoring() async {
        while !Task.isCancelled && isSpeedMonitoringActive {
            do {
                // Получаем текущую скорость
                let location = try await locationManager.getCurrentLocation()
                let speedMs = location.speed
                let speedKmh = speedMs >= 0 ? speedMs * 3.6 : 0.0

                if crashArmingBlocked() {
                    armedMeters = 0
                    lastArmFix = nil
                    slowSince = nil
                    if motionManager.isAccelerometerActive {
                        await MainActor.run {
                            motionManager.stopAccelerometerUpdates()
                            motionManager.stopGyroUpdates()
                        }
                    }
                } else if speedKmh > speedThreshold {
                    slowSince = nil
                    if let last = lastArmFix {
                        armedMeters += location.distance(from: last)
                    }
                    lastArmFix = location
                    if armedMeters >= armDistanceMeters, !motionManager.isAccelerometerActive {
                        await MainActor.run {
                            startAccelerometerUpdates()
                        }
                        print("🚗 CrashDetectionManager: Датчики активированы (скорость: \(Int(speedKmh))km/h, путь: \(Int(armedMeters))м)")
                    }
                } else {
                    // Короткая пробка не сбрасывает путь. Пять минут тишины — сбрасывают.
                    if slowSince == nil {
                        slowSince = Date()
                    } else if let slowSince, Date().timeIntervalSince(slowSince) >= 300 {
                        armedMeters = 0
                        lastArmFix = nil
                    }
                    if motionManager.isAccelerometerActive {
                        await MainActor.run {
                            motionManager.stopAccelerometerUpdates()
                            motionManager.stopGyroUpdates()
                        }
                        print("🔋 CrashDetectionManager: Датчики отключены для экономии батареи (скорость: \(Int(speedKmh))km/h)")
                    }
                }

                // Проверяем скорость каждые 5 секунд
                try await Task.sleep(nanoseconds: 5_000_000_000) // 5 секунд

            } catch {
                print("⚠️ CrashDetectionManager: Ошибка мониторинга скорости: \(error.localizedDescription)")
                do {
                    try await Task.sleep(nanoseconds: 10_000_000_000) // Ждем 10 секунд при ошибке
                } catch {
                    // Игнорируем ошибку sleep
                }
            }
        }
    }

    /// Остановить мониторинг скорости
    private func stopSpeedMonitoring() {
        isSpeedMonitoringActive = false
        speedMonitoringTask?.cancel()
        speedMonitoringTask = nil
        print("🔋 CrashDetectionManager: Мониторинг скорости остановлен")
    }

    /// Получить текущую скорость в km/h
    private func getCurrentSpeedKmh() async throws -> Double {
        // Получаем текущую скорость через LocationManager
        let location = try await locationManager.getCurrentLocation()

        // Конвертируем m/s в km/h
        let speedMs = location.speed // m/s
        let speedKmh = speedMs >= 0 ? speedMs * 3.6 : 0.0

        return speedKmh
    }

    /// Запустить мониторинг крашей
    func startMonitoring() async throws {
        guard !isMonitoring else {
            print("⚠️ CrashDetectionManager: Мониторинг уже запущен")
            return
        }

        guard motionManager.isAccelerometerAvailable else {
            throw CrashDetectionError.accelerometerUnavailable
        }

        // Запросить разрешение на геолокацию
        await locationManager.requestAuthorization(always: true)

        // Получить текущее местоположение для настройки геозоны
        let location = try await locationManager.getCurrentLocation()

        // Настроить Crash Detection геозону
        do {
            // Используем CLCircularRegion напрямую для геозоны crash detection
            let region = CLCircularRegion(
                center: location.coordinate,
                radius: geofenceRadius,
                identifier: "crash_detection_zone"
            )
            region.notifyOnEntry = true
            region.notifyOnExit = false
            
            // Начать мониторинг геозоны через LocationManager
            let geofenceItem = GeofenceItem(
                name: "Crash Detection Zone",
                address: "Current Location",
                radius: geofenceRadius
            )
            try locationManager.startMonitoring(geofence: geofenceItem, center: location.coordinate)
            print("✅ CrashDetectionManager: Геозона настроена (радиус: \(geofenceRadius)м)")
        } catch {
            print("⚠️ CrashDetectionManager: Ошибка настройки геозоны: \(error.localizedDescription)")
            // Продолжаем без геозоны - мониторинг все равно работает
        }

        // 🚀 Запустить оптимизированный мониторинг скорости (экономит батарею)
        startSpeedMonitoring()

        isMonitoring = true
        print("✅ CrashDetectionManager: Оптимизированный мониторинг запущен (работает только при скорости >50km/h)")
    }

    
    /// Остановить мониторинг крашей
    func stopMonitoring() async throws {
        guard isMonitoring else {
            print("⚠️ CrashDetectionManager: Мониторинг не запущен")
            return
        }
        
        // Остановить мониторинг на сервере
        try await apiService.stopCrashDetectionMonitoring()
        
        // 🔋 Остановить оптимизированный мониторинг скорости
        stopSpeedMonitoring()

        // Остановить акселерометр (если был активен)
        motionManager.stopAccelerometerUpdates()
        motionManager.stopGyroUpdates()

        // Остановить геозону
        locationManager.stopMonitoring(identifier: "crash_detection_zone")

        // Отменить задачи
        monitoringTask?.cancel()
        monitoringTask = nil
        countdownTimer?.invalidate()
        countdownTimer = nil
        
        isMonitoring = false
        crashDetected = false
        countdownSeconds = countdownDuration
        
        print("✅ CrashDetectionManager: Мониторинг остановлен")
    }
    
    /// «Всё в порядке» / отмена — семье не пишем.
    func cancelEmergencyCall() {
        guard crashDetected else { return }
        
        countdownTimer?.invalidate()
        countdownTimer = nil
        crashDetected = false
        countdownSeconds = countdownDuration
        
        print("✅ CrashDetectionManager: crash cancelled — no family alert")
    }
    
    // MARK: - Private Methods
    
    /// Запустить обновления акселерометра
    private func startAccelerometerUpdates() {
        guard motionManager.isAccelerometerAvailable else {
            print("❌ CrashDetectionManager: Акселерометр недоступен")
            return
        }
        
        let queue = OperationQueue()
        queue.name = "CrashDetectionQueue"
        queue.maxConcurrentOperationCount = 1
        
        motionManager.startAccelerometerUpdates(to: queue) { [weak self] (data, error) in
            guard let self = self, let data = data else { return }
            
            Task { @MainActor in
                await self.processAccelerometerData(data)
            }
        }
        
        // Также запускаем гироскоп для более точного определения
        if motionManager.isGyroAvailable {
            motionManager.startGyroUpdates(to: queue) { [weak self] (data, error) in
                // Гироскоп используется для дополнительной информации
                // Основной анализ - через акселерометр
            }
        }
    }
    
    /// Обработать данные акселерометра
    private func processAccelerometerData(_ data: CMAccelerometerData) async {
        let x = data.acceleration.x
        let y = data.acceleration.y
        let z = data.acceleration.z
        
        // Вычислить G-силу
        let gForce = sqrt(x * x + y * y + z * z) / 9.8
        lastGForce = gForce
        
        // Проверить порог
        if gForce >= currentGForceThreshold {
            await detectCrash(gForce: gForce, accelerometer: data)
        }
        
        // Отправить данные на сервер (оптимизировано: каждые 5 секунд вместо каждой секунды)
        // Это снижает нагрузку на сервер и улучшает производительность
        sendCounter += 1
        if sendCounter >= dataSendInterval { // Каждые ~5 секунд (50 обновлений * 0.1 сек)
            sendCounter = 0
            await sendSensorData(accelerometer: data, gForce: gForce)
        }
    }
    
    /// Обнаружить краш
    private func detectCrash(gForce: Double, accelerometer: CMAccelerometerData) async {
        guard !crashDetected else { return }
        
        print("🚨 CrashDetectionManager: Обнаружен краш! G-сила: \(String(format: "%.2f", gForce))")
        
        crashDetected = true
        
        // Получить текущее местоположение
        guard let location = try? await locationManager.getCurrentLocation() else {
            print("❌ CrashDetectionManager: Не удалось получить местоположение")
            return
        }
        
        // Определить серьезность
        let severity: CrashSeverity
        if gForce >= 5.0 {
            severity = .critical
        } else if gForce >= 4.0 {
            severity = .high
        } else if gForce >= 3.5 {
            severity = .medium
        } else {
            severity = .low
        }
        
        // Отправить алерт на сервер
        do {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                // ✅ BUILD 115: Защита от двойного вызова continuation.resume()
                var hasResumed = false
                
                apiService.sendCrashAlert(
                    latitude: location.coordinate.latitude,
                    longitude: location.coordinate.longitude,
                    severity: severity.rawValue
                ) { result in
                    guard !hasResumed else {
                        print("⚠️ CRITICAL: Attempted to resume crash alert continuation twice!")
                        return
                    }
                    hasResumed = true
                    
                    switch result {
                    case .success:
                        continuation.resume()
                    case .failure(let error):
                        continuation.resume(throwing: error)
                    }
                }
            }
            print("✅ CrashDetectionManager: Алерт отправлен на сервер")
        } catch {
            print("❌ CrashDetectionManager: Ошибка отправки алерта: \(error.localizedDescription)")
        }
        
        // Запустить обратный отсчет
        startCountdown()
    }
    
    /// Обратный отсчёт ~3 мин; тишина → семье (не 112).
    private func startCountdown() {
        countdownSeconds = countdownDuration
        countdownTimer?.invalidate()
        NotificationCenter.default.post(name: Self.crashDetectedNotification, object: nil)
        
        countdownTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] timer in
            guard let self = self else {
                timer.invalidate()
                return
            }
            
            Task { @MainActor in
                if self.countdownSeconds > 0 {
                    self.countdownSeconds -= 1
                } else {
                    timer.invalidate()
                    await self.notifyFamilyAfterSilence()
                }
            }
        }
    }
    
    /// Канон П.5: молчит до 0 → `FamilyMapFamilyAlert.sendNeedHelp`. Не авто-112.
    func notifyFamilyAfterSilence() async {
        guard crashDetected else { return }
        let now = Date().timeIntervalSince1970
        let last = UserDefaults.standard.double(forKey: Self.lastAutoFamilyAlertKey)
        if last > 0, now - last < Self.autoFamilyCooldownSeconds {
            print("⚠️ CrashDetectionManager: auto family alert blocked (30 min cooldown)")
            crashDetected = false
            countdownSeconds = countdownDuration
            return
        }
        print("🚨 CrashDetectionManager: silence expired → notify family")
        UserDefaults.standard.set(now, forKey: Self.lastAutoFamilyAlertKey)
        await FamilyMapFamilyAlert.sendNeedHelp(localization: LocalizationManager.shared)
        crashDetected = false
        countdownSeconds = countdownDuration
    }
    
    /// Ручной вызов 112 (только с кнопки пользователя).
    func callEmergencyServices() async {
        print("📞 CrashDetectionManager: user requested 112 (manual)")
        if let location = try? await locationManager.getCurrentLocation() {
            print("📍 \(location.coordinate.latitude), \(location.coordinate.longitude)")
        }
        if let url = URL(string: "tel://112"), UIApplication.shared.canOpenURL(url) {
            await UIApplication.shared.open(url)
        }
        cancelEmergencyCall()
    }
    
    /// Отправить данные сенсоров на сервер
    private func sendSensorData(accelerometer: CMAccelerometerData, gForce: Double) async {
        guard let location = try? await locationManager.getCurrentLocation() else { return }
        
        let accelerometerData: [String: Double] = [
            "x": accelerometer.acceleration.x,
            "y": accelerometer.acceleration.y,
            "z": accelerometer.acceleration.z
        ]
        
        let gyroscopeData: [String: Double] = [
            "x": 0.0, // Будет обновлено, если гироскоп доступен
            "y": 0.0,
            "z": 0.0
        ]
        
        // Вычислить скорость (приблизительно)
        let speed = calculateSpeedFromAccelerometer(accelerometer.acceleration)
        
        Task {
            do {
                try await apiService.sendCrashDetectionData(
                    accelerometer: accelerometerData,
                    gyroscope: gyroscopeData,
                    speed: speed,
                    location: location
                )
            } catch {
                print("⚠️ CrashDetectionManager: Ошибка отправки данных: \(error.localizedDescription)")
            }
        }
    }
    
    /// Вычислить скорость из данных акселерометра (приблизительно)
    private func calculateSpeedFromAccelerometer(_ acceleration: CMAcceleration) -> Double {
        // Простое приближение: интегрируем ускорение
        // В реальном приложении нужно использовать более сложные алгоритмы
        let magnitude = sqrt(acceleration.x * acceleration.x + acceleration.y * acceleration.y + acceleration.z * acceleration.z)
        return magnitude * 3.6 // Конвертация в км/ч (приблизительно)
    }
    
    // MARK: - Emergency Actions Support
    
    /// Получить текущее местоположение
    func getCurrentLocation() async throws -> CLLocation {
        return try await locationManager.getCurrentLocation()
    }
    
    /// Отправить данные аварии на сервер
    func sendCrashDataToServer(_ crashData: CrashData) async throws {
        do {
            // Сохранить данные последнего краша
            lastDetectedGForce = crashData.gForce
            lastDetectedSpeed = crashData.speed
            
            // Отправить через API
            let accelerometerData: [String: Double] = [
                "x": 0.0,
                "y": 0.0,
                "z": crashData.gForce
            ]

            let gyroscopeData: [String: Double] = [
                "x": 0.0,
                "y": 0.0,
                "z": 0.0
            ]

            let location: CLLocation?
            if let crashLocation = crashData.location {
                location = crashLocation
            } else {
                location = try? await getCurrentLocation()
            }
            
            try await apiService.sendCrashDetectionData(
                accelerometer: accelerometerData,
                gyroscope: gyroscopeData,
                speed: crashData.speed,
                location: location
            )
            
            // Отправить алерт на сервер
            if let location = location {
                try await apiService.sendCrashAlert(
                    latitude: location.coordinate.latitude,
                    longitude: location.coordinate.longitude,
                    severity: determineSeverity(gForce: crashData.gForce)
                )
            }
            
            print("✅ CrashDetectionManager: Данные аварии отправлены на сервер")
            
        } catch {
            print("❌ CrashDetectionManager: Ошибка отправки данных на сервер: \(error.localizedDescription)")
            throw error
        }
    }
    
    /// Определить серьезность аварии по G-force
    private func determineSeverity(gForce: Double) -> String {
        if gForce >= 8.0 {
            return "critical"
        } else if gForce >= 5.0 {
            return "high"
        } else if gForce >= 3.0 {
            return "medium"
        } else {
            return "low"
        }
    }
}

#if DEBUG
@MainActor
extension CrashDetectionManager {
    /// Кнопка/инструменты отладки: воспроизвести цепочку алерта без реального датчика.
    func simulateCrashForDiagnostics(gForce: Double = 5.0) async {
        await runSyntheticCrashScenario(gForce: gForce)
    }
}
#endif

extension CrashDetectionManager: CrashDetectionControlling {}

// MARK: - Crash Data Model

struct CrashData {
    let gForce: Double
    let speed: Double
    let timestamp: Date
    let location: CLLocation?
}

// MARK: - Crash Detection Error

enum CrashDetectionError: LocalizedError {
    case accelerometerUnavailable
    case locationUnavailable
    case serverSetupFailed
    case monitoringFailed
    
    var errorDescription: String? {
        let L = LocalizationManager.shared
        switch self {
        case .accelerometerUnavailable:
            return L.localized("crash_detection_error_accelerometer")
        case .locationUnavailable:
            return L.localized("crash_detection_error_location")
        case .serverSetupFailed:
            return L.localized("crash_detection_error_server")
        case .monitoringFailed:
            return L.localized("crash_detection_error_monitoring")
        }
    }

    /// W4: user-facing copy + whether Settings deep-link is useful.
    var reliabilityPresentation: (message: String, offerOpenSettings: Bool) {
        let L = LocalizationManager.shared
        switch self {
        case .accelerometerUnavailable:
            return (L.localized("crash_detection_error_accelerometer"), false)
        case .locationUnavailable:
            return (L.localized("crash_detection_error_location_settings"), true)
        case .serverSetupFailed, .monitoringFailed:
            return (L.localized("crash_detection_error_retry"), false)
        }
    }
}
