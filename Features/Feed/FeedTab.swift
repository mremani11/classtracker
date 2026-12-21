import SwiftUI
import ClassDomain
import ClassSync

/// Where the feed can navigate.
enum SocialRoute: Hashable {
    case profile(String)
    case agreement
}

/// Identifies a sheet by a plain string id.
struct SheetTarget: Identifiable, Hashable {
    var id: String
    var focusComposer = false
}

/// The circle feed: this week only (it clears every Monday), newest first. Photos big, then
/// misses, lost streaks, cancellations with their votes, and agreed changes. Every item has
/// emoji reactions and a 10-word comment thread.
struct FeedTab: View {
    @State private var path: [SocialRoute] = []
    @State private var comments: SheetTarget?
    @State private var postingCancellation = false
    @State private var gate: CheckInGate.Result = .refused(.noClassNow)
    @State private var showCamera = false
    private let tick = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    private var social: SocialModel { SocialModel.shared }

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if social.inGroup {
                    TimelineView(.periodic(from: .now, by: 60)) { context in
                        feed(now: context.date)
                    }
                } else if social.isFake && social.snapshot == nil {
                    ProgressView()
                } else {
                    NoCircleView()
                }
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(social.circleName ?? "Feed")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                if social.isFake {
                    ToolbarItem(placement: .topBarLeading) { FakeDataTag() }
                }
                if social.inGroup {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            Button { postingCancellation = true } label: {
                                Label("My class was cancelled", systemImage: "calendar.badge.minus")
                            }
                            Button { path.append(.agreement) } label: {
                                Label("The Agreement", systemImage: "signature")
                            }
                            if let me = social.me {
                                Button { path.append(.profile(me.id)) } label: {
                                    Label("My profile", systemImage: "person.crop.circle")
                                }
                            }
                        } label: {
                            Image(systemName: "plus.circle.fill").font(.title3)
                        }
                        .accessibilityLabel("More")
                    }
                }
            }
            .navigationDestination(for: SocialRoute.self) { route in
                switch route {
                case .profile(let id): ProfileView(memberID: id)
                case .agreement: AgreementView()
                }
            }
            .sheet(item: $comments) { target in
                CommentsSheet(itemID: target.id, focusComposer: target.focusComposer)
            }
            .sheet(isPresented: $postingCancellation) {
                PostCancellationView()
            }
        }
        .fullScreenCover(isPresented: $showCamera, onDismiss: refreshGate) {
            CameraCheckInView(occurrenceID: gate.occurrence?.id)
        }
        .onAppear {
            social.refresh()
            refreshGate()
        }
        .onReceive(tick) { _ in refreshGate() }
    }

    private func refreshGate() { gate = CheckInStatus.current() }

    @ViewBuilder
    private func feed(now: Date) -> some View {
        let entries = social.feed(at: now)
        ScrollView {
            LazyVStack(spacing: 16) {
                FeedWeekHeader(now: now)
                AgreementBanner(now: now)
                if let occ = gate.occurrence {
                    CheckInPrompt(className: occ.meeting.className) { showCamera = true }
                }
                if entries.isEmpty {
                    QuietWeekCard()
                }
                ForEach(entries) { entry in
                    FeedCard(entry: entry, now: now) { focus in
                        comments = SheetTarget(id: entry.id, focusComposer: focus)
                    }
                }
                Text("The feed clears every Monday at 00:00. Photos stay in each person's private archive.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.vertical, 12)
            }
            .padding(.horizontal)
            .padding(.top, 4)
        }
        .refreshable {
            AppDataModel.shared.reload()
            try? await Task.sleep(for: .milliseconds(400))
        }
    }
}

// MARK: - Header pieces

private struct FeedWeekHeader: View {
    var now: Date

    var body: some View {
        let week = Feed.visibleWeek(at: now, calendar: .current)
        HStack {
            Text("This week").font(.title3.bold())
            Spacer()
            Text(FeedCopy.weekTitle(week)).font(.subheadline).foregroundStyle(.secondary)
        }
        .padding(.top, 4)
    }
}

/// The group's stakes, always one tap away at the top of the feed.
private struct AgreementBanner: View {
    var now: Date

    var body: some View {
        let social = SocialModel.shared
        if let settings = social.settings(at: now) {
            let waiting = settings.open.filter { p in social.me.map { !p.acceptedBy.contains($0.id) } ?? false }
            NavigationLink(value: SocialRoute.agreement) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label("The Agreement", systemImage: "signature")
                            .font(.caption.weight(.heavy))
                            .textCase(.uppercase)
                            .foregroundStyle(.teal)
                        Spacer()
                        if !waiting.isEmpty {
                            Text(waiting.count == 1 ? "1 proposal needs you" : "\(waiting.count) proposals need you")
                                .font(.caption.weight(.bold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Color.orange, in: Capsule())
                                .foregroundStyle(.white)
                        }
                        Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
                    }
                    Text(settings.agreement.text)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                        .lineLimit(3)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.teal.opacity(0.12), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.teal.opacity(0.35)))
            }
            .buttonStyle(.plain)
        }
    }
}

private struct CheckInPrompt: View {
    var className: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: "camera.fill").font(.title2)
                VStack(alignment: .leading, spacing: 2) {
                    Text("You're in \(className)").font(.headline)
                    Text("Prove it. Snap a photo for the circle.").font(.subheadline).opacity(0.85)
                }
                Spacer()
                Image(systemName: "chevron.right")
            }
            .foregroundStyle(.white)
            .padding()
            .background(Color.accentColor.gradient, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

private struct QuietWeekCard: View {
    var body: some View {
        VStack(spacing: 8) {
            Text("🦗").font(.system(size: 44))
            Text("Quiet week so far").font(.headline)
            Text("Photos, misses and cancellations show up here as the week goes on.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}
