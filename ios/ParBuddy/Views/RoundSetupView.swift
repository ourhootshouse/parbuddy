import SwiftUI

struct RoundSetupView: View {
    @ObservedObject var session: RoundSession
    let course: CourseDetail
    @Environment(\.dismiss) private var dismiss

    @State private var teeId: String
    @State private var length: RoundLength = .eighteen
    @State private var startingHole: Int = 1
    @State private var trackPutts = true
    @State private var trackFIR = true
    @State private var trackGIR = true
    @State private var trackPenalties = false
    @State private var unit: DistanceUnit = .yards
    @State private var keepScreenOn = true

    init(session: RoundSession, course: CourseDetail) {
        self.session = session
        self.course = course
        _teeId = State(initialValue: course.tees.first(where: { $0.id == "white" })?.id ?? course.tees.first?.id ?? "white")
    }

    var body: some View {
        ZStack {
            FairwayBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text(course.name)
                        .font(.system(size: 28, weight: .heavy))
                        .foregroundStyle(PBTheme.ivory)
                    Text(course.city ?? "Round setup")
                        .foregroundStyle(PBTheme.mute)

                    section("Tees") {
                        Picker("Tee", selection: $teeId) {
                            ForEach(course.tees) { tee in
                                Text(teeLabel(tee)).tag(tee.id)
                            }
                        }
                        .pickerStyle(.segmented)
                    }

                    section("Round") {
                        Picker("Length", selection: $length) {
                            ForEach(RoundLength.allCases) { option in
                                Text(option.title).tag(option)
                            }
                        }
                        .pickerStyle(.inline)
                        if length == .custom || length == .eighteen {
                            Stepper("Starting hole \(startingHole)", value: $startingHole, in: 1...max(course.holes.count, 1))
                                .foregroundStyle(PBTheme.ivory)
                        }
                    }

                    section("Tracking") {
                        Toggle("Putts", isOn: $trackPutts)
                        Toggle("Tee accuracy (FIR)", isOn: $trackFIR)
                        Toggle("Greens in regulation", isOn: $trackGIR)
                        Toggle("Penalties", isOn: $trackPenalties)
                    }
                    .tint(PBTheme.emerald)
                    .foregroundStyle(PBTheme.ivory)

                    section("Display") {
                        Picker("Units", selection: $unit) {
                            ForEach(DistanceUnit.allCases) { option in
                                Text(option.label).tag(option)
                            }
                        }
                        .pickerStyle(.segmented)
                        Toggle("Keep GPS screen on", isOn: $keepScreenOn)
                            .tint(PBTheme.emerald)
                            .foregroundStyle(PBTheme.ivory)
                    }

                    Button {
                        let setup = RoundSetup(
                            teeId: teeId,
                            length: length,
                            startingHole: startingHole,
                            settings: RoundSettings(
                                trackPutts: trackPutts,
                                trackFIR: trackFIR,
                                trackGIR: trackGIR,
                                trackPenalties: trackPenalties,
                                distanceUnit: unit,
                                keepScreenOn: keepScreenOn
                            )
                        )
                        session.startRound(course: course, setup: setup)
                    } label: {
                        Text("Start round")
                            .font(.system(size: 18, weight: .heavy))
                            .frame(maxWidth: .infinity, minHeight: 54)
                            .background(PBTheme.emerald, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .foregroundStyle(PBTheme.slate)
                    }
                }
                .padding(18)
            }
        }
        .navigationTitle("Round Setup")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: length) { _, newValue in
            switch newValue {
            case .frontNine: startingHole = 1
            case .backNine: startingHole = min(10, course.holes.count)
            case .eighteen: startingHole = 1
            case .custom: break
            }
        }
    }

    private func teeLabel(_ tee: TeeSet) -> String {
        let yards = course.holes.compactMap { $0.teeYards?[tee.id] ?? $0.yards }.reduce(0, +)
        return yards > 0 ? "\(tee.name)" : tee.name
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title.uppercased())
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(PBTheme.mute)
            content()
        }
        .padding(14)
        .background(PBTheme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}
