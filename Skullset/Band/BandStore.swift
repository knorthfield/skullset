import BandProtocol
import Foundation
import GRDB
import Scoring

/// A workout that the scorer found in the band's data, and the type that the user gave it.
struct DetectedWorkout: Identifiable, Equatable {
    /// Seconds since 1970.
    var start: Int
    var end: Int
    /// The raw value of an `HKWorkoutActivityType`.
    var activityType: Int

    /// `HKWorkoutActivityType.other`.
    static let defaultActivityType = 3000

    var id: Int { start }
}

/// The database: the band's samples, and the workouts found in them.
/// The other results are not stored here. They go to Apple Health.
final class BandStore: Sendable {
    static let shared = try! BandStore(url: URL.applicationSupportDirectory.appending(path: "Band.sqlite"))

    private let database: DatabaseQueue

    /// - Parameter url: the database file. Nil makes a database in memory, for tests.
    init(url: URL?) throws {
        if let url {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            database = try DatabaseQueue(path: url.path)
        } else {
            database = try DatabaseQueue()
        }
        var migrator = DatabaseMigrator()
        migrator.registerMigration("1") { db in
            try db.execute(sql: """
                CREATE TABLE sample (
                    time INTEGER PRIMARY KEY, heartRate INTEGER NOT NULL, rrIntervals BLOB,
                    gravity BLOB, skinTemperature INTEGER, stepCounter INTEGER
                ) WITHOUT ROWID;
                CREATE TABLE detectedWorkout (start INTEGER PRIMARY KEY, end INTEGER NOT NULL, activityType INTEGER NOT NULL);
                """)
        }
        try migrator.migrate(database)
    }

    // MARK: Samples

    /// Saves samples. A sample for a second that is already stored is ignored.
    func insert(_ samples: [Sample]) throws {
        try database.write { db in
            let statement = try db.makeStatement(sql: "INSERT OR IGNORE INTO sample VALUES (?, ?, ?, ?, ?, ?)")
            for sample in samples {
                let intervals = sample.rrIntervals.flatMap { [UInt8($0 & 0xFF), UInt8(($0 >> 8) & 0xFF)] }
                try statement.execute(arguments: [
                    sample.time, sample.heartRate, intervals.isEmpty ? nil : Data(intervals),
                    sample.gravity.map(Self.pack), sample.skinTemperature.map { Int(($0 * 100).rounded()) },
                    sample.stepCounter,
                ])
            }
        }
    }

    func samples(in range: Range<Int>) throws -> [Sample] {
        try database.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM sample WHERE time >= ? AND time < ? ORDER BY time",
                             arguments: [range.lowerBound, range.upperBound]).map { row in
                let intervals = [UInt8](row["rrIntervals"] as Data? ?? Data())
                return Sample(
                    time: row["time"], heartRate: row["heartRate"],
                    rrIntervals: stride(from: 0, to: intervals.count - 1, by: 2).map {
                        Int(intervals[$0]) | Int(intervals[$0 + 1]) << 8
                    },
                    gravity: (row["gravity"] as Data?).flatMap(Self.unpack),
                    skinTemperature: (row["skinTemperature"] as Int?).map { Double($0) / 100 },
                    stepCounter: row["stepCounter"])
            }
        }
    }

    func hasSamples(in range: Range<Int>) throws -> Bool {
        try database.read { db in
            try Bool.fetchOne(db, sql: "SELECT EXISTS (SELECT 1 FROM sample WHERE time >= ? AND time < ?)",
                              arguments: [range.lowerBound, range.upperBound]) ?? false
        }
    }

    /// The band stores about one sample each second, so old samples must go.
    func deleteSamples(before time: Int) throws {
        try database.write { db in
            try db.execute(sql: "DELETE FROM sample WHERE time < ?", arguments: [time])
        }
    }

    /// Gravity is stored as three 16-bit numbers in units of 1/8192 g, to keep the database small.
    private static func pack(_ gravity: SIMD3<Float>) -> Data {
        var data = Data()
        for axis in 0..<3 {
            let value = Int16(max(-32768, min(32767, (gravity[axis] * 8192).rounded())))
            data.append(UInt8(truncatingIfNeeded: value))
            data.append(UInt8(truncatingIfNeeded: value >> 8))
        }
        return data
    }

    private static func unpack(_ data: Data) -> SIMD3<Float>? {
        let bytes = [UInt8](data)
        guard bytes.count == 6 else { return nil }
        func axis(_ index: Int) -> Float {
            Float(Int16(bitPattern: UInt16(bytes[2 * index]) | UInt16(bytes[2 * index + 1]) << 8)) / 8192
        }
        return SIMD3(axis(0), axis(1), axis(2))
    }

    // MARK: Detected workouts

    /// The workouts that start in the range, oldest first.
    func detectedWorkouts(in range: Range<Int>) throws -> [DetectedWorkout] {
        try database.read { db in try Self.detectedWorkouts(db, in: range) }
    }

    /// Replaces the workouts that start in `dayRange`. A new workout keeps the type of an old one
    /// that it overlaps, because the start and end of a workout can move when more data arrives.
    @discardableResult
    func replaceDetectedWorkouts(in dayRange: Range<Int>, with periods: [Range<Int>]) throws -> [DetectedWorkout] {
        try database.write { db in
            let old = try Self.detectedWorkouts(db, in: dayRange)
            let new = periods.map { period in
                DetectedWorkout(
                    start: period.lowerBound, end: period.upperBound,
                    activityType: old.first { ($0.start..<$0.end).overlaps(period) }?.activityType
                        ?? DetectedWorkout.defaultActivityType)
            }
            try db.execute(sql: "DELETE FROM detectedWorkout WHERE start >= ? AND start < ?",
                           arguments: [dayRange.lowerBound, dayRange.upperBound])
            for workout in new {
                try db.execute(sql: "INSERT OR REPLACE INTO detectedWorkout VALUES (?, ?, ?)",
                               arguments: [workout.start, workout.end, workout.activityType])
            }
            return new
        }
    }

    func setActivityType(_ activityType: Int, ofWorkoutStartingAt start: Int) throws {
        try database.write { db in
            try db.execute(sql: "UPDATE detectedWorkout SET activityType = ? WHERE start = ?",
                           arguments: [activityType, start])
        }
    }

    private static func detectedWorkouts(_ db: Database, in range: Range<Int>) throws -> [DetectedWorkout] {
        try Row.fetchAll(db, sql: "SELECT * FROM detectedWorkout WHERE start >= ? AND start < ? ORDER BY start",
                         arguments: [range.lowerBound, range.upperBound])
            .map { DetectedWorkout(start: $0["start"], end: $0["end"], activityType: $0["activityType"]) }
    }
}

extension Sample {
    init(_ record: HistoryRecord) {
        self.init(time: Int(record.timestamp), heartRate: Int(record.heartRate),
                  rrIntervals: record.rrIntervals.map(Int.init), gravity: record.gravity,
                  skinTemperature: record.skinTemperature, stepCounter: record.stepCounter.map(Int.init))
    }
}

/// The text key of a calendar day, for example "2026-12-13".
enum DayKey {
    static func string(for date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
    }
}
