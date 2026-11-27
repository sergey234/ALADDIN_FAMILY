import CoreLocation
import Foundation
import SwiftUI

/**
 * 📊 Component Reports Models
 * Модели данных для отчетов компонентов защиты
 * Все модели Codable для работы с API
 */

// MARK: - Driving Reports Models

struct DrivingRoutePoint: Codable, Equatable {
    let latitude: Double
    let longitude: Double
    /// Fix time (nil in trips saved before build 34 → legacy 30 s spacing).
    var t: Date? = nil
    /// GPS Doppler speed, m/s (nil when the fix had no valid speed).
    var v: Double? = nil

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    var isValid: Bool {
        CLLocationCoordinate2DIsValid(coordinate)
    }
}

struct DrivingReport: Identifiable, Codable {
    let id: String
    let userId: String
    let userName: String
    let startTime: Date
    let endTime: Date
    let startLocation: String
    let endLocation: String
    let distance: Double // км
    let duration: TimeInterval // секунды
    let averageSpeed: Double // км/ч
    let maxSpeed: Double // км/ч
    let safetyScore: Double // 0-10
    let events: [DrivingEvent]
    let violations: [DrivingViolation]
    let positioningSystem: String? // GPS, GLONASS, Galileo, BeiDou
    /// Densitiy A — real endpoints only (optional; never invent mid-route points).
    let startLatitude: Double?
    let startLongitude: Double?
    let endLatitude: Double?
    let endLongitude: Double?
    /// GPS track when API/local saved real samples (≥2). Never invent mid-points.
    let routePoints: [DrivingRoutePoint]

    enum CodingKeys: String, CodingKey {
        case id, userId, userName, startTime, endTime, startLocation, endLocation
        case distance, duration, averageSpeed, maxSpeed, safetyScore, events, violations, positioningSystem
        case startLatitude, startLongitude, endLatitude, endLongitude
        case routePoints, route_points
    }

    init(
        id: String,
        userId: String,
        userName: String,
        startTime: Date,
        endTime: Date,
        startLocation: String,
        endLocation: String,
        distance: Double,
        duration: TimeInterval,
        averageSpeed: Double,
        maxSpeed: Double,
        safetyScore: Double,
        events: [DrivingEvent],
        violations: [DrivingViolation],
        positioningSystem: String? = nil,
        startLatitude: Double? = nil,
        startLongitude: Double? = nil,
        endLatitude: Double? = nil,
        endLongitude: Double? = nil,
        routePoints: [DrivingRoutePoint] = []
    ) {
        self.id = id
        self.userId = userId
        self.userName = userName
        self.startTime = startTime
        self.endTime = endTime
        self.startLocation = startLocation
        self.endLocation = endLocation
        self.distance = distance
        self.duration = duration
        self.averageSpeed = averageSpeed
        self.maxSpeed = maxSpeed
        self.safetyScore = safetyScore
        self.events = events
        self.violations = violations
        self.positioningSystem = positioningSystem
        self.startLatitude = startLatitude
        self.startLongitude = startLongitude
        self.endLatitude = endLatitude
        self.endLongitude = endLongitude
        self.routePoints = routePoints
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        userId = try c.decode(String.self, forKey: .userId)
        userName = try c.decode(String.self, forKey: .userName)
        startTime = try c.decode(Date.self, forKey: .startTime)
        endTime = try c.decode(Date.self, forKey: .endTime)
        startLocation = try c.decode(String.self, forKey: .startLocation)
        endLocation = try c.decode(String.self, forKey: .endLocation)
        distance = try c.decode(Double.self, forKey: .distance)
        duration = try c.decode(Double.self, forKey: .duration)
        averageSpeed = try c.decode(Double.self, forKey: .averageSpeed)
        maxSpeed = try c.decode(Double.self, forKey: .maxSpeed)
        safetyScore = try c.decode(Double.self, forKey: .safetyScore)
        events = try c.decodeIfPresent([DrivingEvent].self, forKey: .events) ?? []
        violations = try c.decodeIfPresent([DrivingViolation].self, forKey: .violations) ?? []
        positioningSystem = try c.decodeIfPresent(String.self, forKey: .positioningSystem)
        startLatitude = try c.decodeIfPresent(Double.self, forKey: .startLatitude)
        startLongitude = try c.decodeIfPresent(Double.self, forKey: .startLongitude)
        endLatitude = try c.decodeIfPresent(Double.self, forKey: .endLatitude)
        endLongitude = try c.decodeIfPresent(Double.self, forKey: .endLongitude)
        if let pts = try c.decodeIfPresent([DrivingRoutePoint].self, forKey: .routePoints) {
            routePoints = pts.filter(\.isValid)
        } else if let pts = try c.decodeIfPresent([DrivingRoutePoint].self, forKey: .route_points) {
            routePoints = pts.filter(\.isValid)
        } else {
            routePoints = []
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(userId, forKey: .userId)
        try c.encode(userName, forKey: .userName)
        try c.encode(startTime, forKey: .startTime)
        try c.encode(endTime, forKey: .endTime)
        try c.encode(startLocation, forKey: .startLocation)
        try c.encode(endLocation, forKey: .endLocation)
        try c.encode(distance, forKey: .distance)
        try c.encode(duration, forKey: .duration)
        try c.encode(averageSpeed, forKey: .averageSpeed)
        try c.encode(maxSpeed, forKey: .maxSpeed)
        try c.encode(safetyScore, forKey: .safetyScore)
        try c.encode(events, forKey: .events)
        try c.encode(violations, forKey: .violations)
        try c.encodeIfPresent(positioningSystem, forKey: .positioningSystem)
        try c.encodeIfPresent(startLatitude, forKey: .startLatitude)
        try c.encodeIfPresent(startLongitude, forKey: .startLongitude)
        try c.encodeIfPresent(endLatitude, forKey: .endLatitude)
        try c.encodeIfPresent(endLongitude, forKey: .endLongitude)
        try c.encode(routePoints, forKey: .routePoints)
    }

    func withRoutePoints(_ points: [DrivingRoutePoint]) -> DrivingReport {
        DrivingReport(
            id: id,
            userId: userId,
            userName: userName,
            startTime: startTime,
            endTime: endTime,
            startLocation: startLocation,
            endLocation: endLocation,
            distance: distance,
            duration: duration,
            averageSpeed: averageSpeed,
            maxSpeed: maxSpeed,
            safetyScore: safetyScore,
            events: events,
            violations: violations,
            positioningSystem: positioningSystem,
            startLatitude: startLatitude,
            startLongitude: startLongitude,
            endLatitude: endLatitude,
            endLongitude: endLongitude,
            routePoints: points
        )
    }
    
    var durationMinutes: Int {
        Int(duration / 60)
    }

    /// True only when start+end coords are present and valid — densitiy A map gate.
    var hasRouteEndpoints: Bool {
        guard let slat = startLatitude, let slon = startLongitude,
              let elat = endLatitude, let elon = endLongitude else { return false }
        let s = CLLocationCoordinate2D(latitude: slat, longitude: slon)
        let e = CLLocationCoordinate2D(latitude: elat, longitude: elon)
        return CLLocationCoordinate2DIsValid(s) && CLLocationCoordinate2DIsValid(e)
    }

    var hasGPSTrack: Bool {
        routePoints.filter(\.isValid).count >= 2
    }
    
    var formattedDistance: String {
        String(format: "%.1f км", distance)
    }
    
    var formattedAverageSpeed: String {
        String(format: "%.0f км/ч", averageSpeed)
    }
    
    var formattedMaxSpeed: String {
        String(format: "%.0f км/ч", maxSpeed)
    }
    
    var formattedSafetyScore: String {
        String(format: "%.1f/10", safetyScore)
    }
}

struct DrivingEvent: Codable {
    let type: DrivingEventType
    let timestamp: Date
    let severity: Double // 0-1 (0 = мягкое, 1 = резкое)
    let location: String?
    
    var severityLevel: String {
        if severity >= 0.8 {
            return "Резкое"
        } else if severity >= 0.5 {
            return "Среднее"
        } else {
            return "Мягкое"
        }
    }
}

enum DrivingEventType: String, Codable {
    case braking = "braking"
    case acceleration = "acceleration"
    case turn = "turn"
    
    var displayName: String {
        switch self {
        case .braking: return "Торможение"
        case .acceleration: return "Ускорение"
        case .turn: return "Поворот"
        }
    }
    
    var icon: String {
        switch self {
        case .braking: return "⏹️"
        case .acceleration: return "⚡"
        case .turn: return "🔄"
        }
    }
}

struct DrivingViolation: Codable {
    let type: ViolationType
    let timestamp: Date
    let description: String
    let severity: ViolationSeverity
    
    var displayName: String {
        switch type {
        case .speedExceeded: return "Превышение скорости"
        case .harshBraking: return "Резкое торможение"
        case .harshAcceleration: return "Резкое ускорение"
        case .sharpTurn: return "Резкий поворот"
        case .phoneHandled: return "Телефон в руках"
        }
    }
}

enum ViolationType: String, Codable {
    case speedExceeded = "speed_exceeded"
    case harshBraking = "harsh_braking"
    case harshAcceleration = "harsh_acceleration"
    case sharpTurn = "sharp_turn"
    /// Phone was moved in the hand during a trip. Not which app was open.
    case phoneHandled = "phone_handled"
}

enum ViolationSeverity: String, Codable {
    case low = "low"
    case medium = "medium"
    case high = "high"
    
    var displayName: String {
        switch self {
        case .low: return "Низкая"
        case .medium: return "Средняя"
        case .high: return "Высокая"
        }
    }
    
    var color: String {
        switch self {
        case .low: return "warningOrange"
        case .medium: return "warningOrange"
        case .high: return "dangerRed"
        }
    }
}

struct DrivingStats: Codable {
    let totalTrips: Int
    let totalDistance: Double // км
    let totalDuration: TimeInterval // секунды
    let averageSafetyScore: Double // 0-10
    let violationsCount: Int
    let period: String // "week", "month", "year"
    let positioningSystem: String? // GPS, GLONASS, Galileo, BeiDou
    
    var formattedTotalDistance: String {
        String(format: "%.1f км", totalDistance)
    }
    
    var formattedTotalDuration: String {
        let hours = Int(totalDuration / 3600)
        let minutes = Int((totalDuration.truncatingRemainder(dividingBy: 3600)) / 60)
        if hours > 0 {
            return "\(hours)ч \(minutes)мин"
        } else {
            return "\(minutes)мин"
        }
    }
    
    var formattedAverageSafetyScore: String {
        String(format: "%.1f/10", averageSafetyScore)
    }
}

// MARK: - Dark Web Monitoring Models

struct DarkWebLeak: Identifiable, Codable {
    let id: String
    let dataType: LeakDataType
    let value: String // замаскированное значение (user@***.com)
    let fullValue: String? // полное значение (только для отображения)
    let leakDate: Date
    let discoveryDate: Date
    let source: String // название базы данных
    let severity: LeakSeverity
    let status: LeakStatus
    let recommendations: [String]
    
    var maskedValue: String {
        // Маскируем значение для безопасности
        if let full = fullValue {
            if dataType == .email {
                let components = full.split(separator: "@")
                if components.count == 2 {
                    let username = String(components[0])
                    let domain = String(components[1])
                    if username.count > 2 {
                        return "\(username.prefix(2))***@\(domain)"
                    }
                    return "***@\(domain)"
                }
            } else if dataType == .phone {
                if full.count > 4 {
                    return "***\(full.suffix(4))"
                }
            }
            return "***"
        }
        return value
    }
}

enum LeakDataType: String, Codable {
    case email = "email"
    case password = "password"
    case phone = "phone"
    case bank = "bank"
    case passport = "passport"
    case snils = "snils"
    
    var displayName: String {
        switch self {
        case .email: return "Email"
        case .password: return "Пароль"
        case .phone: return "Номер телефона"
        case .bank: return "Банковские данные"
        case .passport: return "Паспорт"
        case .snils: return "СНИЛС"
        }
    }
    
    var icon: String {
        switch self {
        case .email: return "✉️"
        case .password: return "🔑"
        case .phone: return "📱"
        case .bank: return "💳"
        case .passport: return "🆔"
        case .snils: return "📄"
        }
    }
}

enum LeakSeverity: String, Codable {
    case critical = "critical"
    case high = "high"
    case medium = "medium"
    case low = "low"
    
    var displayName: String {
        switch self {
        case .critical: return "Критично"
        case .high: return "Высокая"
        case .medium: return "Средняя"
        case .low: return "Низкая"
        }
    }
    
    var color: String {
        switch self {
        case .critical: return "dangerRed"
        case .high: return "dangerRed"
        case .medium: return "warningOrange"
        case .low: return "warningOrange"
        }
    }
}

enum LeakStatus: String, Codable {
    case new = "new"
    case inProgress = "in_progress"
    case resolved = "resolved"
    case ignored = "ignored"
    
    var displayName: String {
        switch self {
        case .new: return "Новая"
        case .inProgress: return "В процессе"
        case .resolved: return "Решено"
        case .ignored: return "Игнорируется"
        }
    }
}

struct DarkWebScan: Identifiable, Codable {
    let id: String
    let scanDate: Date
    let databasesScanned: Int
    let newLeaksFound: Int
    let status: ScanStatus
    
    var formattedScanDate: String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: scanDate)
    }
}

enum ScanStatus: String, Codable {
    case completed = "completed"
    case inProgress = "in_progress"
    case failed = "failed"
    
    var displayName: String {
        switch self {
        case .completed: return "Завершено"
        case .inProgress: return "В процессе"
        case .failed: return "Ошибка"
        }
    }
}

struct DarkWebStats: Codable {
    let totalLeaks: Int
    let newLeaks: Int
    let resolvedLeaks: Int
    let criticalLeaks: Int
    let lastScanDate: Date?
    
    var formattedLastScanDate: String? {
        guard let date = lastScanDate else { return nil }
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }
}

// MARK: - Identity Theft Protection Models

struct IdentityTheftAttempt: Identifiable, Codable {
    let id: String
    let dataType: IdentityDataType
    let requestSource: String // сайт/приложение
    let timestamp: Date
    let action: AttemptAction
    let severity: AttemptSeverity
    let details: String?

    enum CodingKeys: String, CodingKey {
        case id
        case dataType
        case requestSource
        case timestamp
        case action
        case severity
        case details
    }

    init(
        id: String,
        dataType: IdentityDataType,
        requestSource: String,
        timestamp: Date,
        action: AttemptAction,
        severity: AttemptSeverity,
        details: String? = nil
    ) {
        self.id = id
        self.dataType = dataType
        self.requestSource = requestSource
        self.timestamp = timestamp
        self.action = action
        self.severity = severity
        self.details = details
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        dataType = try container.decode(IdentityDataType.self, forKey: .dataType)
        requestSource = try container.decodeIfPresent(String.self, forKey: .requestSource) ?? "api"
        timestamp = try Self.decodeTimestamp(from: container)
        action = try container.decode(AttemptAction.self, forKey: .action)
        severity = try container.decode(AttemptSeverity.self, forKey: .severity)
        details = Self.decodeDetails(from: container)
    }

    private static func decodeTimestamp(from container: KeyedDecodingContainer<CodingKeys>) throws -> Date {
        if let date = try? container.decode(Date.self, forKey: .timestamp) {
            return date
        }
        let raw = try container.decode(String.self, forKey: .timestamp)
        if let date = DateFormatter.iso8601.date(from: raw) {
            return date
        }
        let fallback = DateFormatter()
        fallback.dateFormat = "yyyy-MM-dd'T'HH:mm:ssZ"
        fallback.locale = Locale(identifier: "en_US_POSIX")
        fallback.timeZone = TimeZone(secondsFromGMT: 0)
        if let date = fallback.date(from: raw) {
            return date
        }
        throw DecodingError.dataCorruptedError(
            forKey: .timestamp,
            in: container,
            debugDescription: "Cannot decode timestamp \(raw)"
        )
    }

    private static func decodeDetails(from container: KeyedDecodingContainer<CodingKeys>) -> String? {
        guard container.contains(.details), (try? container.decodeNil(forKey: .details)) != true else {
            return nil
        }
        if let text = try? container.decode(String.self, forKey: .details) {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        if let dict = try? container.decode([String: String].self, forKey: .details), !dict.isEmpty {
            return dict.map { "\($0.key): \($0.value)" }.sorted().joined(separator: " · ")
        }
        return nil
    }
    
    var formattedTimestamp: String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: timestamp)
    }
}

enum IdentityDataType: String, Codable {
    case passport = "passport"
    case snils = "snils"
    case bank = "bank"
    case other = "other"
    
    var displayName: String {
        switch self {
        case .passport: return "Паспорт"
        case .snils: return "СНИЛС"
        case .bank: return "Банковские данные"
        case .other: return "Другое"
        }
    }
    
    var icon: String {
        switch self {
        case .passport: return "🆔"
        case .snils: return "📄"
        case .bank: return "💳"
        case .other: return "📋"
        }
    }
}

enum AttemptAction: String, Codable {
    case blocked = "blocked"
    case allowed = "allowed"
    case suspicious = "suspicious"
    case requiresReview = "requires_review"
    
    var displayName: String {
        switch self {
        case .blocked: return "Заблокировано"
        case .allowed: return "Разрешено"
        case .suspicious: return "Подозрительно"
        case .requiresReview: return "Требуется проверка"
        }
    }
    
    var icon: String {
        switch self {
        case .blocked: return "🚫"
        case .allowed: return "✅"
        case .suspicious: return "⚠️"
        case .requiresReview: return "🔍"
        }
    }
}

enum AttemptSeverity: String, Codable {
    case critical = "critical"
    case high = "high"
    case medium = "medium"
    case low = "low"
    
    var displayName: String {
        switch self {
        case .critical: return "Критично"
        case .high: return "Высокая"
        case .medium: return "Средняя"
        case .low: return "Низкая"
        }
    }
}

struct IdentityTheftStats: Codable {
    let totalAttempts: Int
    let blockedAttempts: Int
    let suspiciousActivities: Int
    let byDataType: [String: Int] // "passport": 12, "snils": 8
}

/// GET `/api/identity-theft/attempts` envelope (B4-03).
struct IdentityTheftAttemptsEnvelope: Codable {
    let attempts: [IdentityTheftAttempt]
    let total: Int?
    let source: String?
    let agent: String?
}

enum IdentityTheftResponseGuard {
    private static let forbiddenSources: Set<String> = ["sfm_mock", "mock", "sfm_stub", "mock-real-protection"]

    static func rejectsMock(source: String?) -> Bool {
        guard let source else { return false }
        return forbiddenSources.contains(source.lowercased())
    }
}

// MARK: - Privacy Reports Models

// Location Bubble
struct LocationRequest: Identifiable, Codable {
    let id: String
    let appName: String
    let timestamp: Date
    let action: LocationRequestAction
    let accuracy: LocationAccuracy?
    
    var formattedTimestamp: String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: timestamp)
    }
}

/// `GET /api/location-bubble/requests` — сервер отдаёт обёртку, не голый массив.
struct LocationRequestsListResponse: Codable {
    let requests: [LocationRequest]
    let total: Int?
}

enum LocationRequestAction: String, Codable {
    case blocked = "blocked"
    case allowed = "allowed"
    case modified = "modified" // Показано приблизительное
    
    var displayName: String {
        switch self {
        case .blocked: return "Заблокировано"
        case .allowed: return "Разрешено"
        case .modified: return "Показано приблизительное"
        }
    }
    
    var icon: String {
        switch self {
        case .blocked: return "🚫"
        case .allowed: return "✅"
        case .modified: return "📍"
        }
    }
}

enum LocationAccuracy: String, Codable {
    case high = "high" // 100м
    case medium = "medium" // 300м
    case low = "low" // 500м
    
    var displayName: String {
        // Prefer app language — hardcoded RU leaked onto EN Location tab.
        localizedDisplayName(LocalizationManager.shared)
    }
    
    var meters: Int {
        switch self {
        case .high: return 100
        case .medium: return 300
        case .low: return 500
        }
    }
}

struct LocationStats: Codable {
    let blockedRequests: Int
    let allowedRequests: Int
    let modifiedRequests: Int
    let currentAccuracy: LocationAccuracy
    
    enum CodingKeys: String, CodingKey {
        case blockedRequests
        case allowedRequests
        case modifiedRequests
        case currentAccuracy
        // Compat keys from reports_compat backend
        case blocked
        case allowed
        case total
    }
    
    init(blockedRequests: Int, allowedRequests: Int, modifiedRequests: Int, currentAccuracy: LocationAccuracy) {
        self.blockedRequests = blockedRequests
        self.allowedRequests = allowedRequests
        self.modifiedRequests = modifiedRequests
        self.currentAccuracy = currentAccuracy
    }
    
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        
        let blocked = try container.decodeIfPresent(Int.self, forKey: .blockedRequests)
            ?? container.decodeIfPresent(Int.self, forKey: .blocked)
            ?? 0
        
        let allowed = try container.decodeIfPresent(Int.self, forKey: .allowedRequests)
            ?? container.decodeIfPresent(Int.self, forKey: .allowed)
            ?? 0
        
        let modified = try container.decodeIfPresent(Int.self, forKey: .modifiedRequests)
            ?? max(0, (try container.decodeIfPresent(Int.self, forKey: .total) ?? (blocked + allowed)) - blocked - allowed)
        
        let accuracy = try container.decodeIfPresent(LocationAccuracy.self, forKey: .currentAccuracy) ?? .low
        
        self.init(
            blockedRequests: blocked,
            allowedRequests: allowed,
            modifiedRequests: modified,
            currentAccuracy: accuracy
        )
    }
    
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(blockedRequests, forKey: .blockedRequests)
        try container.encode(allowedRequests, forKey: .allowedRequests)
        try container.encode(modifiedRequests, forKey: .modifiedRequests)
        try container.encode(currentAccuracy, forKey: .currentAccuracy)
    }
}

// Data Cleanup
struct DataCleanupRecord: Identifiable, Codable {
    let id: String
    let cleanupDate: Date
    let freedSpace: Int64 // байты
    let categories: [CleanupCategory]
    
    var formattedFreedSpace: String {
        formatBytes(freedSpace)
    }
    
    var formattedDate: String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: cleanupDate)
    }
    
    private func formatBytes(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useMB, .useGB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }
}

struct CleanupCategory: Codable {
    let name: String
    let size: Int64 // байты
    
    var formattedSize: String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useMB, .useGB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: size)
    }
}

struct DataCleanupStats: Codable {
    let totalFreed: Int64 // байты
    let lastCleanupDate: Date?
    let cleanupsCount: Int
    let byCategory: [String: Int64] // "cache": 1200000000
    
    enum CodingKeys: String, CodingKey {
        case totalFreed
        case lastCleanupDate
        case cleanupsCount
        case byCategory
        // Compat keys from reports_compat backend
        case total
        case blocked
        case allowed
        case last_24h
        case last_7d
        case last_30d
        case timestamp
    }
    
    init(totalFreed: Int64, lastCleanupDate: Date?, cleanupsCount: Int, byCategory: [String : Int64]) {
        self.totalFreed = totalFreed
        self.lastCleanupDate = lastCleanupDate
        self.cleanupsCount = cleanupsCount
        self.byCategory = byCategory
    }
    
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        
        // Old schema first, then reports_compat fallback.
        let totalFreedValue = try container.decodeIfPresent(Int64.self, forKey: .totalFreed)
            ?? Int64(try container.decodeIfPresent(Int.self, forKey: .total) ?? 0)
        
        let byCategoryValue = try container.decodeIfPresent([String: Int64].self, forKey: .byCategory) ?? [:]
        
        let cleanupsCountValue = try container.decodeIfPresent(Int.self, forKey: .cleanupsCount)
            ?? container.decodeIfPresent(Int.self, forKey: .last_30d)
            ?? max(0, try container.decodeIfPresent(Int.self, forKey: .total) ?? 0)
        
        let lastCleanupDateValue: Date? = {
            if let date = try? container.decodeIfPresent(Date.self, forKey: .lastCleanupDate) {
                return date
            }
            if let ts = try? container.decodeIfPresent(String.self, forKey: .timestamp) {
                let fallbackFormatter = DateFormatter()
                fallbackFormatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ssZ"
                fallbackFormatter.locale = Locale(identifier: "en_US_POSIX")
                fallbackFormatter.timeZone = TimeZone(secondsFromGMT: 0)
                return DateFormatter.iso8601.date(from: ts)
                    ?? fallbackFormatter.date(from: ts)
            }
            return nil
        }()
        
        self.init(
            totalFreed: max(0, totalFreedValue),
            lastCleanupDate: lastCleanupDateValue,
            cleanupsCount: cleanupsCountValue,
            byCategory: byCategoryValue
        )
    }
    
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(totalFreed, forKey: .totalFreed)
        try container.encodeIfPresent(lastCleanupDate, forKey: .lastCleanupDate)
        try container.encode(cleanupsCount, forKey: .cleanupsCount)
        try container.encode(byCategory, forKey: .byCategory)
    }
    
    var formattedTotalFreed: String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useMB, .useGB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: totalFreed)
    }
}

// Anti Tracker
struct TrackerBlock: Identifiable, Codable {
    let id: String
    let trackerName: String
    let blockedCount: Int
    let lastBlocked: Date?
    
    var formattedLastBlocked: String? {
        guard let date = lastBlocked else { return nil }
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }
}

struct AntiTrackerStats: Codable {
    let totalBlocked: Int
    let blockedThisWeek: Int
    let effectiveness: Double // 0-100%
    let topTrackers: [TrackerBlock]
    
    enum CodingKeys: String, CodingKey {
        case totalBlocked
        case blockedThisWeek
        case effectiveness
        case topTrackers
        // Compat keys from reports_compat backend
        case total
        case blocked
        case allowed
        case last_7d
    }
    
    init(totalBlocked: Int, blockedThisWeek: Int, effectiveness: Double, topTrackers: [TrackerBlock]) {
        self.totalBlocked = totalBlocked
        self.blockedThisWeek = blockedThisWeek
        self.effectiveness = effectiveness
        self.topTrackers = topTrackers
    }
    
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        
        let totalBlockedValue = try container.decodeIfPresent(Int.self, forKey: .totalBlocked)
            ?? container.decodeIfPresent(Int.self, forKey: .blocked)
            ?? 0
        
        let blockedThisWeekValue = try container.decodeIfPresent(Int.self, forKey: .blockedThisWeek)
            ?? container.decodeIfPresent(Int.self, forKey: .last_7d)
            ?? 0
        
        let allowedValue = try container.decodeIfPresent(Int.self, forKey: .allowed) ?? 0
        let totalValue = try container.decodeIfPresent(Int.self, forKey: .total) ?? (totalBlockedValue + allowedValue)
        
        let effectivenessValue = try container.decodeIfPresent(Double.self, forKey: .effectiveness)
            ?? (totalValue > 0 ? (Double(totalBlockedValue) / Double(totalValue) * 100.0) : 0.0)
        
        let topTrackersValue = try container.decodeIfPresent([TrackerBlock].self, forKey: .topTrackers) ?? []
        
        self.init(
            totalBlocked: max(0, totalBlockedValue),
            blockedThisWeek: max(0, blockedThisWeekValue),
            effectiveness: max(0, min(100, effectivenessValue)),
            topTrackers: topTrackersValue
        )
    }
    
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(totalBlocked, forKey: .totalBlocked)
        try container.encode(blockedThisWeek, forKey: .blockedThisWeek)
        try container.encode(effectiveness, forKey: .effectiveness)
        try container.encode(topTrackers, forKey: .topTrackers)
    }
    
    var formattedEffectiveness: String {
        String(format: "%.0f%%", effectiveness)
    }
}

// MARK: - AI Categories Models

struct AICategoryReport: Identifiable, Codable {
    let id: String
    let childId: String?
    let childName: String?
    let category: ThreatContentCategory
    let sitesCount: Int
    let blockedCount: Int
    
    var blockedPercentage: Double {
        guard sitesCount > 0 else { return 0 }
        return Double(blockedCount) / Double(sitesCount) * 100
    }
}

enum ThreatContentCategory: String, Codable, CaseIterable {
    case education = "education"
    case games = "games"
    case entertainment = "entertainment"
    case adult = "adult"
    case violence = "violence"
    case other = "other"
    
    var displayName: String {
        switch self {
        case .education: return "Образование"
        case .games: return "Игры"
        case .entertainment: return "Развлечения"
        case .adult: return "Взрослый контент"
        case .violence: return "Насилие"
        case .other: return "Другое"
        }
    }
    
    var icon: String {
        switch self {
        case .education: return "📚"
        case .games: return "🎮"
        case .entertainment: return "🎬"
        case .adult: return "🔞"
        case .violence: return "⚠️"
        case .other: return "📋"
        }
    }
}

struct AICategoriesStats: Codable {
    let totalCategorized: Int
    let totalBlocked: Int
    let accuracy: Double // 0-100%
    let byCategory: [String: Int] // "education": 145
    let blockedByCategory: [String: Int] // "adult": 12
    
    var formattedAccuracy: String {
        String(format: "%.0f%%", accuracy)
    }
}

// MARK: - Helper Extensions

extension DateFormatter {
    static let iso8601: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSSZ"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter
    }()
}

extension JSONDecoder {
    // ✅ ИСПРАВЛЕНИЕ BUILD 91+: Статический форматтер для fallback
    private static let fallbackDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ssZ"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter
    }()
    
    static let componentReportsDecoder: JSONDecoder = {
        // ✅ ИСПРАВЛЕНИЕ: Создаем локальную ссылку на форматтер вне stored property initializer
        let fallbackFormatter = JSONDecoder.fallbackDateFormatter
        
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let dateString = try container.decode(String.self)
            
            if let date = DateFormatter.iso8601.date(from: dateString) {
                return date
            }
            
            // ✅ Fallback на другие форматы с использованием статического форматтера
            if let date = fallbackFormatter.date(from: dateString) {
                return date
            }
            
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Cannot decode date string \(dateString)"
            )
        }
        return decoder
    }()
}

extension JSONEncoder {
    static let componentReportsEncoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            let dateString = DateFormatter.iso8601.string(from: date)
            try container.encode(dateString)
        }
        return encoder
    }()
}

// MARK: - Localization Extensions

extension DrivingReport {
    func localizedFormattedDistance(_ localizationManager: LocalizationManager) -> String {
        String(format: "%.1f %@", distance, localizationManager.localized("driving_reports_unit_km"))
    }
    
    func localizedFormattedAverageSpeed(_ localizationManager: LocalizationManager) -> String {
        String(format: "%.0f %@", averageSpeed, localizationManager.localized("driving_reports_unit_km"))
    }

    /// Round2 S19f — max speed only when GPS reported a positive peak (no invented numbers).
    /// QA-04: UI cap ~140 km/h so GPS spikes never show as 180.
    func localizedFormattedMaxSpeed(_ localizationManager: LocalizationManager) -> String? {
        guard maxSpeed > 0 else { return nil }
        let capped = min(maxSpeed, 140)
        let speed = String(format: "%.0f %@", capped, localizationManager.localized("driving_reports_unit_kmh"))
        return String(format: localizationManager.localized("driving_reports_max_speed"), speed)
    }

    func localizedRiskEventsLine(_ localizationManager: LocalizationManager) -> String? {
        let n = violations.count
        guard n > 0 else { return nil }
        let key = n == 1 ? "driving_reports_risk_events" : "driving_reports_risk_events_many"
        return String(format: localizationManager.localized(key), n)
    }
}

extension DrivingEvent {
    func localizedSeverityLevel(_ localizationManager: LocalizationManager) -> String {
        if severity >= 0.8 {
            return localizationManager.localized("driving_event_severity_sharp")
        } else if severity >= 0.5 {
            return localizationManager.localized("driving_event_severity_medium")
        } else {
            return localizationManager.localized("driving_event_severity_soft")
        }
    }
}

extension DrivingEventType {
    func localizedDisplayName(_ localizationManager: LocalizationManager) -> String {
        switch self {
        case .braking: return localizationManager.localized("driving_event_type_braking")
        case .acceleration: return localizationManager.localized("driving_event_type_acceleration")
        case .turn: return localizationManager.localized("driving_event_type_turn")
        }
    }
}

extension DrivingViolation {
    func localizedDisplayName(_ localizationManager: LocalizationManager) -> String {
        switch type {
        case .speedExceeded: return localizationManager.localized("driving_violation_speed_exceeded")
        case .harshBraking: return localizationManager.localized("driving_violation_harsh_braking")
        case .harshAcceleration: return localizationManager.localized("driving_violation_harsh_acceleration")
        case .sharpTurn: return localizationManager.localized("driving_violation_sharp_turn")
        case .phoneHandled: return localizationManager.localized("driving_violation_phone_handled")
        }
    }
}

extension ViolationSeverity {
    func localizedDisplayName(_ localizationManager: LocalizationManager) -> String {
        switch self {
        case .low: return localizationManager.localized("violation_severity_low")
        case .medium: return localizationManager.localized("violation_severity_medium")
        case .high: return localizationManager.localized("violation_severity_high")
        }
    }
}

extension DrivingStats {
    func localizedFormattedTotalDistance(_ localizationManager: LocalizationManager) -> String {
        String(format: "%.1f %@", totalDistance, localizationManager.localized("driving_reports_unit_km"))
    }
    
    func localizedFormattedTotalDuration(_ localizationManager: LocalizationManager) -> String {
        let hours = Int(totalDuration / 3600)
        let minutes = Int((totalDuration.truncatingRemainder(dividingBy: 3600)) / 60)
        if hours > 0 {
            return "\(hours)\(localizationManager.localized("driving_reports_unit_hour")) \(minutes)\(localizationManager.localized("driving_reports_unit_min"))"
        } else {
            return "\(minutes)\(localizationManager.localized("driving_reports_unit_min"))"
        }
    }
}

extension LeakStatus {
    func localizedDisplayName(_ localizationManager: LocalizationManager) -> String {
        switch self {
        case .new: return localizationManager.localized("dark_web_leak_status_new")
        case .inProgress: return localizationManager.localized("dark_web_scan_status_in_progress")
        case .resolved: return localizationManager.localized("dark_web_leak_status_resolved")
        case .ignored: return localizationManager.localized("dark_web_leak_status_resolved") // Используем тот же ключ
        }
    }
}

extension LeakSeverity {
    func localizedDisplayName(_ localizationManager: LocalizationManager) -> String {
        switch self {
        case .critical: return localizationManager.localized("dark_web_severity_critical")
        case .high: return localizationManager.localized("dark_web_severity_high")
        case .medium: return localizationManager.localized("dark_web_severity_high") // Используем тот же ключ
        case .low: return localizationManager.localized("dark_web_severity_high") // Используем тот же ключ
        }
    }
}

extension ScanStatus {
    func localizedDisplayName(_ localizationManager: LocalizationManager) -> String {
        switch self {
        case .completed: return localizationManager.localized("dark_web_scan_status_completed")
        case .inProgress: return localizationManager.localized("dark_web_scan_status_in_progress")
        case .failed: return localizationManager.localized("dark_web_scan_status_failed")
        }
    }
}

extension AttemptAction {
    func localizedDisplayName(_ localizationManager: LocalizationManager) -> String {
        switch self {
        case .blocked: return localizationManager.localized("identity_theft_action_blocked")
        case .allowed: return localizationManager.localized("identity_theft_action_allowed")
        case .suspicious: return localizationManager.localized("identity_theft_action_suspicious")
        case .requiresReview: return localizationManager.localized("identity_theft_action_suspicious") // Используем тот же ключ
        }
    }
}

extension AttemptSeverity {
    func localizedDisplayName(_ localizationManager: LocalizationManager) -> String {
        switch self {
        case .critical: return localizationManager.localized("dark_web_severity_critical")
        case .high: return localizationManager.localized("dark_web_severity_high")
        case .medium: return localizationManager.localized("violation_severity_medium")
        case .low: return localizationManager.localized("violation_severity_low")
        }
    }
}

extension LeakDataType {
    func localizedDisplayName(_ localizationManager: LocalizationManager) -> String {
        switch self {
        case .email: return localizationManager.localized("identity_theft_data_type_email")
        case .password: return localizationManager.localized("identity_theft_data_type_password")
        case .phone: return localizationManager.localized("identity_theft_data_type_phone")
        case .bank: return localizationManager.localized("identity_theft_data_type_card")
        case .passport: return localizationManager.localized("identity_theft_data_type_passport")
        case .snils: return localizationManager.localized("identity_theft_data_type_passport") // Используем тот же ключ
        }
    }
}

extension IdentityDataType {
    func localizedDisplayName(_ localizationManager: LocalizationManager) -> String {
        switch self {
        case .passport: return localizationManager.localized("identity_theft_data_type_passport")
        case .snils: return localizationManager.localized("identity_theft_data_type_passport") // Используем тот же ключ
        case .bank: return localizationManager.localized("identity_theft_data_type_card")
        case .other: return localizationManager.localized("identity_theft_data_type_passport") // Используем тот же ключ
        }
    }
}

extension LocationRequestAction {
    func localizedDisplayName(_ localizationManager: LocalizationManager) -> String {
        switch self {
        case .blocked: return localizationManager.localized("privacy_location_action_blocked")
        case .allowed: return localizationManager.localized("privacy_location_action_allowed")
        case .modified: return localizationManager.localized("privacy_location_action_modified_approx")
        }
    }
}

extension LocationAccuracy {
    func localizedDisplayName(_ localizationManager: LocalizationManager) -> String {
        switch self {
        case .high: return localizationManager.localized("privacy_location_accuracy_high_with_meters")
        case .medium: return localizationManager.localized("privacy_location_accuracy_medium_with_meters")
        case .low: return localizationManager.localized("privacy_location_accuracy_low_with_meters")
        }
    }
}

extension ThreatContentCategory {
    func localizedDisplayName(_ localizationManager: LocalizationManager) -> String {
        let key = "ai_categories_category_\(self.rawValue)"
        let localized = localizationManager.localized(key)
        // Если ключ не найден, используем дефолтное значение
        return localized != key ? localized : displayName
    }
}

// MARK: - Dark Web Hybrid Scan Models

/// Метод сканирования темной сети
enum DarkWebScanMethod: String, Codable, CaseIterable {
    case secure = "secure"  // Хеширование
    case fast = "fast"      // Без хеширования
    
    func displayName(_ localizationManager: LocalizationManager) -> String {
        switch self {
        case .secure:
            return localizationManager.localized("dark_web_scan_method_secure")
        case .fast:
            return localizationManager.localized("dark_web_scan_method_fast")
        }
    }
    
    var icon: String {
        switch self {
        case .secure: return "lock.shield.fill"
        case .fast: return "bolt.fill"
        }
    }
}

/// Запрос на сканирование темной сети
struct DarkWebScanRequest: Codable {
    // Для безопасного сканирования (хеши)
    let emailHash: String?
    let passwordHash: String?
    
    // Для быстрого сканирования (plaintext)
    let email: String?
    let phone: String?
    let passport: String?
    let snils: String?
    
    let method: String  // "secure" или "fast"
}

/// Результат сканирования темной сети
struct DarkWebScanResult: Codable, Identifiable {
    let id: String
    let dataType: String  // "email", "password", "phone", "passport", "snils"
    let found: Bool
    let leakDate: Date?
    let source: String?
    let severity: String?
    let recommendations: [String]?

    enum CodingKeys: String, CodingKey {
        case id, dataType, found, leakDate, source, severity, recommendations
    }

    init(
        id: String,
        dataType: String,
        found: Bool,
        leakDate: Date? = nil,
        source: String? = nil,
        severity: String? = nil,
        recommendations: [String]? = nil
    ) {
        self.id = id
        self.dataType = dataType
        self.found = found
        self.leakDate = leakDate
        self.source = source
        self.severity = severity
        self.recommendations = recommendations
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        dataType = try container.decode(String.self, forKey: .dataType)
        found = try container.decode(Bool.self, forKey: .found)
        source = try container.decodeIfPresent(String.self, forKey: .source)
        severity = try container.decodeIfPresent(String.self, forKey: .severity)
        recommendations = try container.decodeIfPresent([String].self, forKey: .recommendations)
        if let raw = try container.decodeIfPresent(String.self, forKey: .leakDate) {
            let fractional = ISO8601DateFormatter()
            fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            leakDate = fractional.date(from: raw)
                ?? ISO8601DateFormatter().date(from: raw)
                ?? DateFormatter.iso8601.date(from: raw)
        } else {
            leakDate = nil
        }
    }
}

/// Хеш для безопасного сканирования
struct DarkWebHash: Codable {
    let type: String  // "email", "phone", "password", "snils", "passport"
    let hash: String
}

/// Результат сканирования (утечка)
struct DarkWebLeakResult: Identifiable, Codable {
    let id: String
    let dataType: LeakDataType
    let value: String? // Original value if plaintext scan, or masked if secure
    let leakDate: Date
    let discoveryDate: Date?
    let source: String
    let severity: LeakSeverity
    let status: LeakStatus
    let recommendations: [String]
}

