import Foundation
#if os(iOS) && canImport(ActivityKit)
import ActivityKit

public struct ParBuddyRoundAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable, Sendable {
        public var hole: Int
        public var par: Int
        public var frontYardage: Int?
        public var centerYardage: Int?
        public var backYardage: Int?
        public var unitAbbreviation: String
        public var toPar: Int
        public var holesPlayed: Int
        public var totalHoles: Int
        public var updatedAt: Date

        public init(
            hole: Int,
            par: Int,
            frontYardage: Int?,
            centerYardage: Int?,
            backYardage: Int?,
            unitAbbreviation: String = "yd",
            toPar: Int,
            holesPlayed: Int,
            totalHoles: Int,
            updatedAt: Date = Date()
        ) {
            self.hole = hole
            self.par = par
            self.frontYardage = frontYardage
            self.centerYardage = centerYardage
            self.backYardage = backYardage
            self.unitAbbreviation = unitAbbreviation
            self.toPar = toPar
            self.holesPlayed = holesPlayed
            self.totalHoles = totalHoles
            self.updatedAt = updatedAt
        }

        public var toParText: String {
            if toPar == 0 { return "E" }
            return toPar > 0 ? "+\(toPar)" : "\(toPar)"
        }

        public var centerText: String {
            guard let centerYardage else { return "—" }
            return "\(centerYardage)"
        }
    }

    public var roundId: String
    public var courseName: String

    public init(roundId: String, courseName: String) {
        self.roundId = roundId
        self.courseName = courseName
    }
}
#endif
