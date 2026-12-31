import SwiftUI

struct HistoryView: View {
    @ObservedObject var session: RoundSession
    @Binding var selectedTab: AppTab
    @State private var selected: GolfRound?
    @State private var isEditing = false
    @State private var selection = Set<UUID>()
    @State private var pendingIDs = Set<UUID>()
    @State private var confirmDeletion = false
    @State private var errorMessage: String?

    var body: some View {
        ZStack {
            FairwayBackground()
            VStack(spacing: 0) {
                header
                    .padding(.horizontal, 18)
                    .padding(.top, 18)
                    .padding(.bottom, 12)

                if session.history.isEmpty {
                    Spacer()
                    EmptyStateCard(
                        icon: "flag.checkered",
                        title: "No rounds yet",
                        message: "Finished rounds stay on this iPhone, even in airplane mode.",
                        buttonTitle: "Start Your First Round"
                    ) {
                        selectedTab = .play
                    }
                    .padding(18)
                    Spacer()
                } else {
                    List {
                        ForEach(session.history) { round in
                            HStack(alignment: .center, spacing: 12) {
                                if isEditing {
                                    Button {
                                        toggle(round.id)
                                    } label: {
                                        Image(systemName: selection.contains(round.id) ? "checkmark.circle.fill" : "circle")
                                            .font(.system(size: 24))
                                            .foregroundStyle(PBTheme.sage)
                                            .frame(width: 32, height: 44)
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel(selection.contains(round.id) ? "Deselect \(round.course.name)" : "Select \(round.course.name)")
                                }
                                historyCard(round)
                                    .allowsHitTesting(!isEditing)
                                    .overlay {
                                        if isEditing {
                                            Color.clear
                                                .contentShape(Rectangle())
                                                .onTapGesture { toggle(round.id) }
                                        }
                                    }
                            }
                            .listRowInsets(EdgeInsets(top: 7, leading: 18, bottom: 7, trailing: 18))
                            .listRowSeparator(.hidden)
                            .listRowBackground(Color.clear)
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                if !isEditing {
                                    Button {
                                        requestDeletion([round.id])
                                    } label: {
                                        Label("Delete", systemImage: "trash")
                                    }
                                    .tint(PBTheme.destructive)
                                }
                            }
                            .contextMenu {
                                if !isEditing {
                                    Button(role: .destructive) {
                                        requestDeletion([round.id])
                                    } label: {
                                        Label("Delete round", systemImage: "trash")
                                    }
                                }
                            }
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }

                if isEditing && !session.history.isEmpty {
                    editBar
                }
            }
        }
        .navigationBarHidden(true)
        .sheet(item: $selected) { round in
            ScorecardView(session: session, round: round)
        }
        .alert(
            pendingIDs.count == 1 ? "Delete this round?" : "Delete \(pendingIDs.count) rounds?",
            isPresented: $confirmDeletion
        ) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) {
                if session.deleteHistory(ids: pendingIDs) {
                    selection.subtract(pendingIDs)
                } else {
                    errorMessage = session.deletionError
                }
                pendingIDs = []
            }
        } message: {
            Text("The selected round history and its saved clips will be permanently deleted from this iPhone. Copies saved to Photos will remain there.")
        }
        .historyDeletionErrorAlert(message: $errorMessage)
        .onChange(of: session.history.map(\.id)) { _, ids in
            selection.formIntersection(Set(ids))
            if ids.isEmpty {
                isEditing = false
                selection = []
            }
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Text("History")
                .font(.system(size: 34, weight: .heavy))
                .foregroundStyle(PBTheme.ivory)
            Spacer()
            if !session.history.isEmpty {
                Button(isEditing ? "Done" : "Edit") {
                    PBHaptics.tap()
                    isEditing.toggle()
                    selection = []
                }
                .font(.body.weight(.semibold))
                .foregroundStyle(PBTheme.sage)
                .frame(minWidth: 44, minHeight: 44)
            }
            AppSettingsButton(session: session)
        }
    }

    private var editBar: some View {
        HStack(spacing: 12) {
            Button(selection.count == session.history.count ? "Deselect all" : "Select all") {
                if selection.count == session.history.count {
                    selection = []
                } else {
                    selection = Set(session.history.map(\.id))
                }
            }
            .font(.body.weight(.semibold))
            .foregroundStyle(PBTheme.sage)
            .frame(minHeight: 46)

            Spacer()

            Button(role: .destructive) {
                requestDeletion(selection)
            } label: {
                Label("Delete (\(selection.count))", systemImage: "trash")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(PBTheme.ivory)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 46)
                    .background(PBTheme.destructive, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(selection.isEmpty)
            .opacity(selection.isEmpty ? 0.45 : 1)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(PBTheme.card)
    }

    private func toggle(_ id: UUID) {
        PBHaptics.tap()
        if selection.contains(id) {
            selection.remove(id)
        } else {
            selection.insert(id)
        }
    }

    private func requestDeletion(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        pendingIDs = ids
        confirmDeletion = true
    }

    private func historyCard(_ round: GolfRound) -> some View {
        let stats = ScoreMath.summary(for: round)
        let tee = round.course.tees.first(where: { $0.id == round.teeId })
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(round.course.name)
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(PBTheme.ivory)
                    Text(round.startedAt.formatted(date: .abbreviated, time: .shortened))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(PBTheme.mute)
                    HStack(spacing: 6) {
                        if let tee {
                            TeeDot(tee: tee)
                        }
                        Text(round.teeName)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(PBTheme.mute)
                    }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 6) {
                    Text(stats.strokes == 0 ? "—" : "\(stats.strokes)")
                        .font(.pbNumber(32, weight: .heavy))
                        .foregroundStyle(PBTheme.ivory)
                    ToParBadge(text: GeoMath.formatToPar(stats.toPar), compact: true)
                }
            }
            HStack(spacing: 0) {
                stat("Score", stats.strokes == 0 ? "—" : "\(stats.strokes)")
                stat("Putts", "\(stats.putts)")
                stat("GIR %", stats.girPercent.map { "\($0)%" } ?? "—")
                stat("FIR %", stats.firPercent.map { "\($0)%" } ?? "—")
            }
            Button {
                PBHaptics.tap()
                selected = round
            } label: {
                Text("Scorecard")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(PBTheme.onPrimary)
                    .frame(maxWidth: .infinity, minHeight: 40)
                }
            .buttonStyle(PBSecondaryButtonStyle())
        }
        .padding(16)
        .pbCard()
    }

    private func stat(_ title: String, _ value: String) -> some View {
        VStack(spacing: 3) {
            Text(title)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(PBTheme.mute)
            Text(value)
                .font(.pbNumber(16, weight: .heavy))
                .foregroundStyle(PBTheme.ivory)
        }
        .frame(maxWidth: .infinity)
    }
}
