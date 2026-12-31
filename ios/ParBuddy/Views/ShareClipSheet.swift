import AuthenticationServices
import SwiftUI

struct ShareClipSheet: View {
    @ObservedObject var social = SocialStore.shared
    let fileURL: URL
    let courseName: String?
    let defaultHole: Int?
    let roundId: UUID?

    @Environment(\.dismiss) private var dismiss
    @State private var highlightTag: ClipHighlightTag = .greatShot
    @State private var hole: Int
    @State private var club: String = ""
    @State private var caption: String = ""
    @State private var uploading = false
    @State private var localError: String?

    private let commonClubs = ["Driver", "3W", "5W", "4i", "5i", "6i", "7i", "8i", "9i", "PW", "GW", "SW", "LW"]

    init(fileURL: URL, courseName: String?, defaultHole: Int?, roundId: UUID?) {
        self.fileURL = fileURL
        self.courseName = courseName
        self.defaultHole = defaultHole
        self.roundId = roundId
        _hole = State(initialValue: max(1, min(18, defaultHole ?? 1)))
    }

    var body: some View {
        NavigationStack {
            ZStack {
                PBTheme.canvas.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        if !social.isSignedIn {
                            signedOutCard
                        } else {
                            highlightSection
                            metaSection
                            captionSection
                            if let err = localError ?? social.errorMessage {
                                Text(err)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(PBTheme.coral)
                            }
                            if highlightTag == .holeInOne {
                                HStack(spacing: 8) {
                                    Image(systemName: "bell.badge.fill")
                                        .foregroundStyle(PBTheme.amber)
                                    Text("Hole-in-one clips send a push notification to your friends!")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(PBTheme.amber)
                                }
                                .padding(12)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(PBTheme.amber.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                            PrimaryCTA(
                                title: uploading ? "Uploading clip…" : "Share with Friends",
                                icon: "paperplane.fill"
                            ) {
                                Task { await upload() }
                            }
                            .disabled(uploading)
                            .opacity(uploading ? 0.65 : 1)
                        }
                    }
                    .padding(20)
                }
            }
            .navigationTitle("Share Shot Clip")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .foregroundStyle(PBTheme.mute)
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private var signedOutCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Sign in to share clips")
                .font(.system(size: 20, weight: .heavy))
                .foregroundStyle(PBTheme.ivory)
            Text("Clips are visible only to you and your accepted ParBuddy friends. Sign in with Apple to upload.")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(PBTheme.mute)
            SignInWithAppleButton(.signIn) { request in
                request.requestedScopes = [.fullName]
            } onCompletion: { result in
                Task { await social.handleAppleSignIn(result) }
            }
            .signInWithAppleButtonStyle(.white)
            .frame(height: 50)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .padding(18)
        .background(PBTheme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(PBTheme.hairline, lineWidth: 1))
    }

    private var highlightSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("HIGHLIGHT")
                .font(.system(size: 12, weight: .heavy))
                .foregroundStyle(PBTheme.mute)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                ForEach(ClipHighlightTag.allCases) { tag in
                    let selected = highlightTag == tag
                    let accent = tag == .holeInOne ? PBTheme.amber : PBTheme.emerald
                    Button {
                        PBHaptics.tap()
                        highlightTag = tag
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: tag.icon)
                                .foregroundStyle(selected ? accent : PBTheme.mute)
                            Text(tag.label)
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(PBTheme.ivory)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(selected ? accent.opacity(0.18) : PBTheme.interactive, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .stroke(selected ? accent : PBTheme.hairline, lineWidth: 1)
                        )
                    }
                    .buttonStyle(PressableButtonStyle())
                }
            }
        }
    }

    private var metaSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Hole")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(PBTheme.ivory)
                Spacer()
                Stepper("Hole \(hole)", value: $hole, in: 1...18)
                    .labelsHidden()
                Text("#\(hole)")
                    .font(.pbNumber(16, weight: .heavy))
                    .foregroundStyle(PBTheme.emerald)
                    .frame(minWidth: 34, alignment: .trailing)
            }
            .padding(14)
            .background(PBTheme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            VStack(alignment: .leading, spacing: 8) {
                Text("CLUB (OPTIONAL)")
                    .font(.system(size: 12, weight: .heavy))
                    .foregroundStyle(PBTheme.mute)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(commonClubs, id: \.self) { c in
                            let active = club == c
                            Button {
                                PBHaptics.tap()
                                club = active ? "" : c
                            } label: {
                                Text(c)
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundStyle(active ? PBTheme.canvas : PBTheme.ivory)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(active ? PBTheme.emerald : PBTheme.interactive, in: Capsule())
                            }
                        }
                    }
                }
            }
        }
    }

    private var captionSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("CAPTION")
                .font(.system(size: 12, weight: .heavy))
                .foregroundStyle(PBTheme.mute)
            TextField("Pure 8-iron from 155 yards…", text: $caption, axis: .vertical)
                .lineLimit(2...4)
                .padding(12)
                .background(PBTheme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(PBTheme.hairline, lineWidth: 1))
                .foregroundStyle(PBTheme.ivory)
        }
    }

    private func upload() async {
        uploading = true
        localError = nil
        let ok = await social.uploadClip(
            fileURL: fileURL,
            caption: caption.trimmingCharacters(in: .whitespacesAndNewlines),
            courseName: courseName,
            hole: hole,
            club: club.isEmpty ? nil : club,
            highlightTag: highlightTag,
            roundId: roundId
        )
        uploading = false
        if ok {
            PBHaptics.confirm()
            dismiss()
        } else {
            localError = social.errorMessage ?? "Upload failed."
        }
    }
}
