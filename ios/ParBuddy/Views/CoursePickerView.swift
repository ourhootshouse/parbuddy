import SwiftUI

struct CoursePickerView: View {
    @ObservedObject var session: RoundSession
    @State private var query = ""
    @State private var results: [CourseSummary] = []
    @State private var selected: CourseDetail?
    @State private var teeId = "white"
    @State private var loading = false
    private let api = CourseAPI()

    var body: some View {
        ZStack {
            FairwayBackground()
            VStack(alignment: .leading, spacing: 16) {
                Text("Start a round")
                    .font(.system(size: 32, weight: .heavy))
                    .foregroundStyle(PBTheme.ivory)
                Text("Pick a course and tee. Yardages stay on this iPhone.")
                    .foregroundStyle(PBTheme.mute)
                TextField("Search Pebble, Bethpage, Dyker…", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { Task { await search() } }
                if loading { ProgressView().tint(PBTheme.emerald) }
                ScrollView {
                    VStack(spacing: 10) {
                        ForEach(results) { course in
                            Button {
                                Task { await open(course) }
                            } label: {
                                HStack {
                                    VStack(alignment: .leading) {
                                        Text(course.name).font(.system(size: 18, weight: .bold))
                                        Text(course.city ?? course.source.uppercased())
                                            .font(.system(size: 13))
                                            .foregroundStyle(PBTheme.mute)
                                    }
                                    Spacer()
                                    Text("\(course.holeCount)")
                                        .font(.pbNumber(18))
                                }
                                .foregroundStyle(PBTheme.ivory)
                                .padding(14)
                                .background(PBTheme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                if let selected {
                    Picker("Tee", selection: $teeId) {
                        ForEach(selected.tees) { tee in
                            Text(tee.name).tag(tee.id)
                        }
                    }
                    .pickerStyle(.segmented)
                    Button {
                        session.startRound(course: selected, teeId: teeId)
                    } label: {
                        Text("Tee off")
                            .font(.system(size: 18, weight: .heavy))
                            .frame(maxWidth: .infinity, minHeight: 54)
                            .background(PBTheme.emerald, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .foregroundStyle(PBTheme.slate)
                    }
                }
            }
            .padding(18)
        }
        .task { await search() }
    }

    private func search() async {
        loading = true
        results = await api.search(query: query)
        loading = false
    }

    private func open(_ summary: CourseSummary) async {
        loading = true
        selected = try? await api.course(id: summary.id)
        teeId = selected?.tees.first(where: { $0.id == "white" })?.id ?? selected?.tees.first?.id ?? "white"
        loading = false
    }
}
