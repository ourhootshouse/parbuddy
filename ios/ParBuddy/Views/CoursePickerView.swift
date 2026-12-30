import SwiftUI

struct CoursePickerView: View {
    @ObservedObject var session: RoundSession
    @State private var query = ""
    @State private var results: [CourseSummary] = []
    @State private var selected: CourseDetail?
    @State private var loading = false
    private let api = CourseAPI()

    var body: some View {
        NavigationStack {
            ZStack {
                FairwayBackground()
                VStack(alignment: .leading, spacing: 16) {
                    Text("Start a round")
                        .font(.system(size: 32, weight: .heavy))
                        .foregroundStyle(PBTheme.ivory)
                    Text("Pick a course. Yardages stay on this iPhone.")
                        .foregroundStyle(PBTheme.mute)
                    TextField("Search Overpeck, Mosholu, Van Cortlandt…", text: $query)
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
                }
                .padding(18)
            }
            .navigationDestination(item: $selected) { course in
                RoundSetupView(session: session, course: course)
            }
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
        loading = false
    }
}
