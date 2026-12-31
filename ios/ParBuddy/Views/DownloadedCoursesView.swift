import SwiftUI

struct DownloadedCoursesView: View {
    @ObservedObject private var manager = OfflineCourseManager.shared
    @State private var confirmingClearAll = false

    var body: some View {
        ZStack {
            PBTheme.canvas.ignoresSafeArea()
            if manager.records.isEmpty {
                VStack(spacing: 16) {
                    Image(systemName: "arrow.down.circle")
                        .font(.system(size: 40, weight: .semibold))
                        .foregroundStyle(PBTheme.sage)
                    Text("No downloaded courses")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(PBTheme.ivory)
                    Text("Tap \"Download for offline\" on any course or start a round to save hole geometry, greens, and tees on this iPhone for no-signal play.")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(PBTheme.mute)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 28)
                }
                .padding()
            } else {
                List {
                    Section {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("\(manager.records.count) \(manager.records.count == 1 ? "course" : "courses") saved")
                                    .font(.system(size: 16, weight: .bold))
                                    .foregroundStyle(PBTheme.ivory)
                                Text("Includes hole geometry, tees, and green front/center/back vectors.")
                                    .font(.footnote)
                                    .foregroundStyle(PBTheme.mute)
                            }
                            Spacer()
                            Text(manager.formattedTotalSize)
                                .font(.system(size: 14, weight: .bold, design: .rounded))
                                .foregroundStyle(PBTheme.sage)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(PBTheme.secondaryFill, in: Capsule())
                        }
                        .listRowBackground(PBTheme.card)
                    }

                    Section {
                        ForEach(manager.records) { record in
                            HStack(spacing: 12) {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 20))
                                    .foregroundStyle(PBTheme.sage)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(record.course.name)
                                        .font(.system(size: 16, weight: .bold))
                                        .foregroundStyle(PBTheme.ivory)
                                    HStack(spacing: 8) {
                                        Text("\(record.course.holes.count) holes · Par \(record.course.totalPar)")
                                        Text("·")
                                        Text(record.formattedSize)
                                    }
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(PBTheme.mute)
                                    Text("Saved \(record.downloadedAt.formatted(date: .abbreviated, time: .shortened))")
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(PBTheme.mute.opacity(0.85))
                                }
                                Spacer()
                            }
                            .listRowBackground(PBTheme.card)
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button(role: .destructive) {
                                    manager.delete(courseId: record.id)
                                } label: {
                                    Label("Remove", systemImage: "trash")
                                }
                            }
                        }
                    } header: {
                        Text("SAVED ON THIS IPHONE")
                            .font(.system(size: 12, weight: .heavy))
                            .foregroundStyle(PBTheme.mute)
                    }

                    Section {
                        Button(role: .destructive) {
                            confirmingClearAll = true
                        } label: {
                            HStack {
                                Image(systemName: "trash")
                                Text("Remove all downloaded courses")
                                    .font(.system(size: 15, weight: .semibold))
                            }
                            .foregroundStyle(PBTheme.coral)
                        }
                        .listRowBackground(PBTheme.card)
                    }
                }
                .scrollContentBackground(.hidden)
            }
        }
        .navigationTitle("Downloaded Courses")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { manager.refresh() }
        .alert("Remove all downloaded courses?", isPresented: $confirmingClearAll) {
            Button("Cancel", role: .cancel) {}
            Button("Remove all", role: .destructive) {
                manager.deleteAll()
            }
        } message: {
            Text("Saved offline course geometry will be removed from this iPhone. You can download courses again anytime.")
        }
    }
}
