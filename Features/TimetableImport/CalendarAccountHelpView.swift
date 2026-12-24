import SwiftUI
import UIKit
import ClassDomain

/// Calendar accounts that iOS can add in Settings. The app never signs in to them itself: once the
/// account is on the iPhone, its events are in the phone's calendars.
enum CalendarAccount: Hashable {
    case google, outlook

    var title: String {
        switch self {
        case .google: return "Google Calendar"
        case .outlook: return "Outlook"
        }
    }

    /// "We couldn’t find a Google account on this iPhone", "an Outlook account".
    var name: String {
        switch self {
        case .google: return "Google"
        case .outlook: return "Outlook"
        }
    }

    var withArticle: String {
        switch self {
        case .google: return "a Google account"
        case .outlook: return "an Outlook account"
        }
    }

    var provider: CalendarProvider {
        switch self {
        case .google: return .google
        case .outlook: return .outlook
        }
    }

    /// Its own app keeps its calendars to itself, which is what people expect to work.
    var appNote: String {
        switch self {
        case .google: return "Having the Google Calendar app isn’t enough: iPhone apps only see accounts that are added in Settings. You do it once."
        case .outlook: return "Having the Outlook app isn’t enough: iPhone apps only see accounts that are added in Settings. You do it once."
        }
    }

    /// The name of its row in iOS Settings.
    var settingsName: String {
        switch self {
        case .google: return "Google"
        case .outlook: return "Outlook.com, or Microsoft Exchange for a school account"
        }
    }

    /// From "Open Settings", which can only open Tendance's own page there. Settings moved in iOS 18.
    var steps: [String] {
        let way: String
        if #available(iOS 18, *) {
            way = "There, tap Apps, Calendar and Calendar Accounts."
        } else {
            way = "There, tap Calendar and Accounts."
        }
        return ["Tap Open Settings. It opens on Tendance’s page: go back to the first page of Settings.", way,
                "Tap Add Account and choose \(settingsName). Is it there already? Then open it.",
                "Sign in and leave Calendars switched on.", "Come back here. Your \(name) calendars show up by themselves."]
    }
}

/// No Google or Outlook account was found on this iPhone: says so, and how to add it. `CalendarImportView`
/// shows this instead of somebody's Apple calendars, and goes on as soon as the account is there.
struct CalendarAccountHelpView<Others: View>: View {
    var account: CalendarAccount
    /// The way to the other calendars on the phone, if there are any.
    @ViewBuilder var others: Others

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("We couldn’t find \(account.withArticle) on this iPhone")
                    .titleFont(size: 36, relativeTo: .largeTitle)
                    .accessibilityAddTraits(.isHeader)
                Text(account.appNote)
                    .font(.figtree(.callout))
                    .foregroundStyle(Theme.inkMute)
                    .padding(.top, 8)
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(Array(account.steps.enumerated()), id: \.offset) { index, step in
                        HStack(alignment: .firstTextBaseline, spacing: 14) {
                            Text("\(index + 1)")
                                .titleFont(size: 20, relativeTo: .title3)
                                .foregroundStyle(Theme.accentLine)
                            Text(step)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
                .cardBackground()
                .padding(.top, 22)
                Text("Can’t add it? Go back and use a screenshot of your timetable.")
                    .font(.figtree(.subheadline))
                    .foregroundStyle(Theme.inkMute)
                    .padding(.top, 18)
                others
                    .padding(.top, 6)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 20)
        }
        .background(Theme.background)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
            .buttonStyle(PrimaryButtonStyle())
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(Theme.background)
        }
    }
}
