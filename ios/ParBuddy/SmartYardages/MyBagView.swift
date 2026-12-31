import SwiftUI

struct MyBagView: View {
    @ObservedObject var bag = BagStore.shared
    var unit: DistanceUnit = .yards
    @State private var showAddClub = false
    @State private var newName = ""
    @State private var newShort = ""
    @State private var newCarry = 160
    @State private var showResetConfirm = false

    var body: some View {
        List {
            Section {
                Text("Toggle the clubs you carry and set your baseline carries. Once you track 3+ shots with a club, ParBuddy automatically uses your real average for recommendations.")
                    .font(.footnote)
                    .foregroundStyle(PBTheme.mute)
                    .listRowBackground(PBTheme.card)
            }

            Section("Clubs (\(bag.inBagClubs.count) in bag)") {
                ForEach(bag.clubStats) { stat in
                    clubRow(stat)
                        .listRowBackground(PBTheme.card)
                }
            }

            Section {
                Button {
                    showAddClub = true
                } label: {
                    Label("Add custom club", systemImage: "plus.circle.fill")
                        .foregroundStyle(PBTheme.sage)
                }
                .listRowBackground(PBTheme.card)

                Button(role: .destructive) {
                    showResetConfirm = true
                } label: {
                    Label("Reset to standard 14-club bag", systemImage: "arrow.counterclockwise")
                }
                .listRowBackground(PBTheme.card)
            }
        }
        .scrollContentBackground(.hidden)
        .background(PBTheme.canvas)
        .navigationTitle("My Bag")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showAddClub) {
            NavigationStack {
                Form {
                    TextField("Club name (e.g. 7 Wood)", text: $newName)
                    TextField("Short label (e.g. 7W)", text: $newShort)
                    Stepper("Carry: \(newCarry) yd", value: $newCarry, in: 30...330, step: 5)
                }
                .navigationTitle("Add Club")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { showAddClub = false }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") {
                            bag.addCustomClub(name: newName, shortName: newShort, carryYards: newCarry)
                            newName = ""
                            newShort = ""
                            newCarry = 160
                            showAddClub = false
                        }
                        .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
            .presentationDetents([.medium])
        }
        .confirmationDialog("Reset My Bag?", isPresented: $showResetConfirm, titleVisibility: .visible) {
            Button("Reset to Defaults", role: .destructive) { bag.resetBagToDefaults() }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func clubRow(_ stat: ClubDistanceStat) -> some View {
        HStack(spacing: 12) {
            Button {
                PBHaptics.tap()
                bag.toggleClub(stat.club.id)
            } label: {
                Image(systemName: stat.club.isInBag ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 22))
                    .foregroundStyle(stat.club.isInBag ? PBTheme.sage : PBTheme.mute)
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(stat.club.name)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(stat.club.isInBag ? PBTheme.ivory : PBTheme.mute)
                    if stat.isLearned {
                        Text("LEARNED")
                            .font(.system(size: 9, weight: .heavy))
                            .foregroundStyle(PBTheme.onPrimary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(PBTheme.primaryFill, in: Capsule())
                    }
                }
                if let avg = stat.averageYards {
                    Text("Tracked avg \(avg) yd (\(stat.sampleCount) shots) · Base \(stat.club.defaultCarryYards) yd")
                        .font(.caption)
                        .foregroundStyle(PBTheme.mute)
                } else {
                    Text("Baseline carry")
                        .font(.caption)
                        .foregroundStyle(PBTheme.mute)
                }
            }

            Spacer()

            Stepper(
                value: Binding(
                    get: { stat.club.defaultCarryYards },
                    set: { bag.setCarryYards($0, for: stat.club.id) }
                ),
                in: 25...340,
                step: 5
            ) {
                Text("\(stat.displayCarry(unit: unit)) \(unit.abbreviation)")
                    .font(.pbNumber(16, weight: .bold))
                    .foregroundStyle(PBTheme.ivory)
                    .frame(minWidth: 62, alignment: .trailing)
            }
            .fixedSize()
        }
        .padding(.vertical, 4)
    }
}
