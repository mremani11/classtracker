import SwiftUI
import UIKit
import ClassDomain
import ClassSync

/// "Who sees this photo?" for three Crews or more (docs/design/screens/05-camera-choose-crews.jpg): a tick
/// per Crew. Nothing ticked means every Crew, and the button at the bottom says so. Once some Crews have the
/// photo, they are fixed and only the ticks on the others count (`PhotoAudience`).
struct CrewChoiceList: View {
    var audience: PhotoAudience
    var toggle: (String) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Who sees this photo?")
                .titleFont(size: 22, relativeTo: .title3)
                .foregroundStyle(Theme.ink)
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, 22)
                .padding(.top, 26)
                .padding(.bottom, 12)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(audience.crews) { crew in row(crew) }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
            .overlay(alignment: .bottom) {
                LinearGradient(colors: [Theme.bar.opacity(0), Theme.bar], startPoint: .top, endPoint: .bottom)
                    .frame(height: 36)
                    .allowsHitTesting(false)
            }
            Button(audience.doneTitle) { dismiss() }
                .buttonStyle(PrimaryButtonStyle())
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 12)
        }
        .presentationDetents([.fraction(0.73), .large])
        .presentationDragIndicator(.hidden)
        .presentationCornerRadius(34)
        .presentationBackground(Theme.bar)
    }

    /// A Crew that has the photo is only a label: nothing to tap.
    @ViewBuilder
    private func row(_ crew: PhotoAudience.Crew) -> some View {
        if audience.isPosted(crew.id) {
            rowLabel(crew, isPosted: true)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("camera.crew.\(crew.name)")
        } else {
            Button {
                Haptics.tap()
                toggle(crew.id)
            } label: {
                rowLabel(crew, isPosted: false)
            }
            .buttonStyle(.pressable)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(audience.isTicked(crew.id) ? .isSelected : [])
            .accessibilityIdentifier("camera.crew.\(crew.name)")
        }
    }

    private func rowLabel(_ crew: PhotoAudience.Crew, isPosted: Bool) -> some View {
        let members = SocialModel.shared.crewSnapshots[crew.id]?.members ?? []
        return HStack(spacing: 12) {
            CrewFaces(memberIDs: members.map(\.id))
            VStack(alignment: .leading, spacing: 1) {
                Text(crew.name).font(.figtree(.callout, .semibold)).foregroundStyle(isPosted ? Theme.inkMute : Theme.ink)
                if let sub = isPosted ? "Posted" : Self.people(members.count) {
                    Text(sub).font(.figtree(.footnote)).foregroundStyle(Theme.inkMute)
                }
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 8)
            tick(audience.isTicked(crew.id) || isPosted).opacity(isPosted ? 0.5 : 1)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 60)
        .contentShape(Rectangle())
    }

    private func tick(_ on: Bool) -> some View {
        ZStack {
            if on {
                Circle().fill(Theme.accent)
                Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.onAccent)
            } else {
                Circle().strokeBorder(Theme.inkFaint, lineWidth: 2)
            }
        }
        .frame(width: 28, height: 28)
        .accessibilityHidden(true)
    }

    /// Nil until the Crew has loaded.
    static func people(_ count: Int) -> String? {
        count == 0 ? nil : count == 1 ? "1 person" : "\(count) people"
    }
}

/// A Crew as a round picture: its first four people in quarters. Someone without a picture gets a plain
/// colour.
private struct CrewFaces: View {
    var memberIDs: [String]

    var body: some View {
        VStack(spacing: 1) {
            HStack(spacing: 1) { quarter(0); quarter(1) }
            HStack(spacing: 1) { quarter(2); quarter(3) }
        }
        .frame(width: 40, height: 40)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }

    private func quarter(_ index: Int) -> some View {
        let id = memberIDs.indices.contains(index) ? memberIDs[index] : nil
        let picture = id.flatMap { ProfilePictureCache.shared.image(for: $0, data: SocialModel.shared.profilePicture($0)) }
        return (id.map { Color(uiColor: UIColor(hex: StandInArt.personTone($0))) } ?? Theme.raised)
            .overlay {
                if let picture { Image(uiImage: picture).resizable().scaledToFill() }
            }
            .clipped()
    }
}
