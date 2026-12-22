import SwiftUI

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

    /// The name of its row in iOS Settings.
    var settingsName: String {
        switch self {
        case .google: return "Google"
        case .outlook: return "Outlook.com, or Microsoft Exchange for a school account"
        }
    }

    /// Settings moved in iOS 18.
    var steps: [String] {
        let open: String
        if #available(iOS 18, *) {
            open = "Open the Settings app, then Apps, Calendar and Calendar Accounts."
        } else {
            open = "Open the Settings app, then Calendar and Accounts."
        }
        return [open, "Tap Add Account and choose \(settingsName).", "Sign in and leave Calendars switched on.",
                "Come back here and choose your calendars."]
    }
}

/// How to get a Google or Outlook calendar onto this iPhone.
struct CalendarAccountHelpView: View {
    var account: CalendarAccount
    /// Closes the whole import, once it's saved.
    var onDone: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(account.title)
                    .titleFont(size: 38, relativeTo: .largeTitle)
                    .accessibilityAddTraits(.isHeader)
                Text("Is this account already on your iPhone? Then go straight to your calendars. If not, add it once:")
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
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 20)
        }
        .background(Theme.background)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            NavigationLink("Choose your calendars") { CalendarImportView(onDone: onDone) }
                .buttonStyle(PrimaryButtonStyle())
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .background(Theme.background)
        }
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
    }
}
