import SwiftUI

struct CoursePickerView: View {
    @ObservedObject var session: RoundSession
    @Binding var selectedTab: AppTab
    @StateObject private var search = CourseSearchController()
    @State private var selected: CourseDetail?
    @State private var opening = false
    @FocusState private var searchFocused: Bool
    private let api = CourseAPI()

    var body: some View {
        NavigationStack {
            ZStack {
                FairwayBackground()
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        header
                        PBSearchBar(
                            text: Binding(
                                get: { search.query },
                                set: { search.queryChanged($0) }
                            ),
                            placeholder: "Search Overpeck, Mosholu, Van Cortlandt…",
                            isFocused: $searchFocused
                        )
                        .onSubmit { Task { await search.submit() } }

                        if search.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            quickStartCard
                            if !session.history.isEmpty {
                                recentRounds
                            }
                        }

                        resultsSection
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 12)
                    .padding(.bottom, 28)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(item: $selected) { course in
                RoundSetupView(session: session, course: course)
            }
        }
        .task { await search.bootstrap() }
    }

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 4) {
                Text("ParBuddy")
                    .font(.system(size: 13, weight: .heavy))
                    .foregroundStyle(PBTheme.emerald)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(PBTheme.emerald.opacity(0.14), in: Capsule())
                Text("Play")
                    .font(.system(size: 34, weight: .heavy))
                    .foregroundStyle(PBTheme.ivory)
                Text("Find a course and tee off.")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(PBTheme.mute)
            }
            Spacer()
            GlassesStatusPill(state: session.glassesConnectionState) {
                if session.glassesMode == .simulated {
                    session.hudPreviewVisible.toggle()
                }
                selectedTab = .glasses
            }
        }
    }

    private var quickStartCard: some View {
        let course = search.featuredCourse()
        return VStack(alignment: .leading, spacing: 14) {
            Text("QUICK START")
                .font(.system(size: 12, weight: .heavy))
                .foregroundStyle(PBTheme.emerald)
            Text(course?.name ?? "Overpeck Golf Course")
                .font(.system(size: 24, weight: .heavy))
                .foregroundStyle(PBTheme.ivory)
            Text(course?.city ?? "Teaneck, NJ")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(PBTheme.mute)
            HStack(spacing: 8) {
                MetaPill(text: "18 Holes", tint: PBTheme.ivory)
                MetaPill(text: "Par \(course?.totalPar ?? 72)", tint: PBTheme.amber)
                MetaPill(text: "Offline Ready", tint: PBTheme.emerald)
            }
            PrimaryCTA(title: "Play Now", icon: "play.fill") {
                playNow()
            }
        }
        .padding(18)
        .background(
            LinearGradient(
                colors: [PBTheme.emerald.opacity(0.18), PBTheme.card],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: 22, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(PBTheme.emerald.opacity(0.28), lineWidth: 1)
        )
    }

    private var recentRounds: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("RECENT ROUNDS")
                .font(.system(size: 12, weight: .heavy))
                .foregroundStyle(PBTheme.mute)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(Array(session.history.prefix(2))) { round in
                        recentCard(round)
                    }
                }
            }
        }
    }

    private func recentCard(_ round: GolfRound) -> some View {
        let stats = ScoreMath.summary(for: round)
        return VStack(alignment: .leading, spacing: 8) {
            Text(round.course.name)
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(PBTheme.ivory)
                .lineLimit(1)
            Text(round.startedAt.formatted(date: .abbreviated, time: .omitted))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(PBTheme.mute)
            HStack {
                Text(stats.strokes == 0 ? "—" : "\(stats.strokes)")
                    .font(.pbNumber(26, weight: .heavy))
                    .foregroundStyle(PBTheme.ivory)
                ToParBadge(text: GeoMath.formatToPar(stats.toPar), compact: true)
            }
        }
        .padding(14)
        .frame(width: 210, alignment: .leading)
        .pbCard()
        .onTapGesture { selectedTab = .history }
    }

    private var resultsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(search.query.isEmpty ? "COURSES" : "RESULTS")
                    .font(.system(size: 12, weight: .heavy))
                    .foregroundStyle(PBTheme.mute)
                Spacer()
                if search.isLoading {
                    ProgressView()
                        .tint(PBTheme.emerald)
                        .scaleEffect(0.85)
                }
            }
            if search.showEmptyState {
                EmptyStateCard(
                    icon: "magnifyingglass",
                    title: "No courses matched",
                    message: CourseSearch.emptyHint
                )
            } else {
                ForEach(search.results) { course in
                    Button {
                        PBHaptics.tap()
                        Task { await open(course) }
                    } label: {
                        CourseResultCard(info: search.cardInfo(for: course))
                    }
                    .buttonStyle(PressableButtonStyle())
                    .disabled(opening)
                }
            }
        }
    }

    private func playNow() {
        guard let course = search.featuredCourse() else { return }
        let teeId = course.tees.first(where: { $0.id == "white" })?.id ?? course.tees.first?.id ?? "white"
        session.startRound(
            course: course,
            setup: RoundSetup(teeId: teeId, settings: session.defaultRoundSettings)
        )
    }

    private func open(_ summary: CourseSummary) async {
        opening = true
        if let local = api.bundledCourse(id: summary.id) {
            selected = local
        } else if let fetched = try? await api.course(id: summary.id) {
            selected = fetched
        } else {
            selected = api.offlineStore.load(id: summary.id)
        }
        opening = false
    }
}
