import SwiftUI

struct IntroView: View {
    @ObservedObject var state: OnboardingState
    @State private var page = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let pageCount = 4

    var body: some View {
        ZStack {
            FairwayBackground()
            VStack(spacing: 0) {
                HStack {
                    Text("PARBUDDY")
                        .font(.caption.weight(.semibold))
                        .tracking(1.6)
                        .foregroundStyle(PBTheme.sage)
                    Spacer()
                    Button("Skip") { state.dismiss() }
                        .font(.body.weight(.medium))
                        .foregroundStyle(PBTheme.ivory)
                        .frame(minWidth: 44, minHeight: 44)
                        .accessibilityIdentifier("intro.skip")
                }
                .padding(.horizontal, 24)
                .padding(.top, 12)

                TabView(selection: $page) {
                    card(icon: "flag.fill", title: "Welcome to ParBuddy",
                         subtitle: "Your GPS, scorecard, and swing videos, together for every round.") {
                        feature("location.fill", "GPS yardages", "See the distance to the front, center, and back of the green, and plan your next shot on the course map.")
                        feature("list.clipboard", "Keep your scorecard", "Track strokes, putts, fairways, and greens, then look back at your rounds in History.")
                        feature("video.fill", "Shot tracer clips", "Record or import a swing and add a tracer to follow your shot.")
                    }
                    .tag(0)

                    card(icon: "iphone", title: "Everything works on your iPhone",
                         subtitle: "You don't need glasses to use ParBuddy. Start playing with just your iPhone.") {
                        feature("map", "Play the whole round", "Course maps, live yardages, scoring, and shot clips all work without pairing.")
                        feature("speaker.wave.2", "Hear your distance", "The Speak yardage button reads your hole, par, distances to the green, and score aloud. Tap it again to stop.")
                        feature("eyeglasses", "Glasses are optional", "Connect Meta Ray-Ban Display whenever you want to see the HUD without looking at your phone.")
                    }
                    .tag(1)

                    card(icon: "eyeglasses", title: "Pair your glasses",
                         subtitle: "Connect Meta Ray-Ban Display through the Meta AI app.") {
                        step(1, "Install or update the Meta AI app", "Make sure your glasses are set up there and their software is up to date.")
                        step(2, "Accept the ParBuddy tester invite", "While ParBuddy is in testing, accept the invite email from Meta before pairing.")
                        step(3, "Tap Pair Meta Ray-Ban Glasses", "You'll find this button on ParBuddy's Glasses tab.")
                        step(4, "Approve in Meta AI", "Follow the prompts and allow ParBuddy to connect to your glasses.")
                        step(5, "Return to ParBuddy", "You're ready to use the HUD during your round.")
                    }
                    .tag(2)

                    card(icon: "viewfinder", title: "Your round at a glance",
                         subtitle: "Meta Ray-Ban Display puts the information you need in view.") {
                        feature("flag", "Hole and yardages", "See the current hole, par, score, and distances to the front, center, and back of the green.")
                        feature("number.circle", "Score prompts", "Enter your score when ParBuddy asks, and hear yardages through your glasses.")
                        feature("moon", "Out of the way between shots", "The HUD goes to sleep between shots so you can focus on the course.")
                        Text("You can show this intro again anytime from Settings or the Glasses tab.")
                            .font(.footnote)
                            .foregroundStyle(PBTheme.mute)
                            .padding(.top, 4)
                    }
                    .tag(3)
                }
                .tabViewStyle(.page(indexDisplayMode: .never))

                VStack(spacing: 18) {
                    HStack(spacing: 8) {
                        ForEach(0..<pageCount, id: \.self) { index in
                            Button {
                                go(to: index)
                            } label: {
                                Circle()
                                    .fill(index == page ? PBTheme.sage : PBTheme.secondaryBorder)
                                    .frame(width: 8, height: 8)
                                    .padding(4)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Page \(index + 1) of \(pageCount)")
                            .accessibilityAddTraits(index == page ? .isSelected : [])
                        }
                    }
                    HStack(spacing: 12) {
                        if page > 0 {
                            Button("Back") { go(to: page - 1) }
                                .font(.body.weight(.semibold))
                                .frame(minWidth: 84, minHeight: 54)
                                .buttonStyle(PressableButtonStyle())
                                .foregroundStyle(PBTheme.sage)
                        }
                        PrimaryCTA(title: page == pageCount - 1 ? "Get started" : "Next") {
                            if page == pageCount - 1 {
                                state.dismiss()
                            } else {
                                go(to: page + 1)
                            }
                        }
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 8)
                .padding(.bottom, 24)
                .frame(maxWidth: 600)
            }
        }
        .preferredColorScheme(.dark)
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    private func go(to index: Int) {
        if reduceMotion {
            page = index
        } else {
            withAnimation(.easeInOut(duration: 0.25)) { page = index }
        }
    }

    private func card<Content: View>(icon: String, title: String, subtitle: String,
                                     @ViewBuilder content: () -> Content) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Image(systemName: icon)
                    .font(.system(size: 32, weight: .medium))
                    .foregroundStyle(PBTheme.sage)
                    .frame(width: 72, height: 72)
                    .background(PBTheme.secondaryFill, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 10) {
                    Text(title)
                        .font(.largeTitle.weight(.bold))
                        .foregroundStyle(PBTheme.ivory)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    Text(subtitle)
                        .font(.body)
                        .foregroundStyle(PBTheme.mute)
                        .fixedSize(horizontal: false, vertical: true)
                }
                VStack(alignment: .leading, spacing: 18) {
                    content()
                }
                .padding(.top, 4)
            }
            .frame(maxWidth: 600, alignment: .leading)
            .padding(.horizontal, 24)
            .padding(.vertical, 20)
            .frame(maxWidth: .infinity)
        }
    }

    private func feature(_ icon: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(PBTheme.sage)
                .frame(width: 28, height: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(PBTheme.ivory)
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(PBTheme.mute)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func step(_ number: Int, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Text("\(number)")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(PBTheme.sage)
                .frame(width: 28, height: 28)
                .background(PBTheme.secondaryFill, in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(PBTheme.ivory)
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(PBTheme.mute)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct ShowIntroAgainButton: View {
    @StateObject private var intro = OnboardingState()

    var body: some View {
        Button {
            PBHaptics.tap()
            intro.reopen()
        } label: {
            SettingsRow(icon: "questionmark.circle", title: "Show intro again") {
                Image(systemName: "chevron.right")
                    .foregroundStyle(PBTheme.mute)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .sheet(isPresented: Binding(
            get: { intro.isPresented },
            set: { presented in
                if !presented { intro.dismiss() }
            }
        )) {
            IntroView(state: intro)
        }
    }
}
